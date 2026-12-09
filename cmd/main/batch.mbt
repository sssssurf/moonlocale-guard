///|
#derive(ToJson)
priv struct TargetReport {
  target_path : String
  status : Int32
  io_error : String?
  diagnostics : Array[@guard.Diagnostic]
}

///|
#derive(ToJson)
priv struct BatchReport {
  version : Int32
  source_path : String
  source_io_error : String?
  status : Int32
  results : Array[TargetReport]
}

///|
fn check_target(
  source : @guard.PreparedSource,
  target_path : String,
) -> TargetReport {
  let text = read_catalog(target_path) catch {
    FileError(message) =>
      return {
        target_path,
        status: 2,
        io_error: Some(message),
        diagnostics: [],
      }
  }
  let diagnostics = source.check(text)
  {
    target_path,
    status: diagnostic_status(diagnostics),
    io_error: None,
    diagnostics,
  }
}

///|
fn check_targets(
  source_path : String,
  targets : ArrayView[String],
) -> BatchReport {
  let source_text = read_catalog(source_path) catch {
    FileError(message) =>
      return {
        version: 1,
        source_path,
        source_io_error: Some(message),
        status: 2,
        results: [],
      }
  }
  let source = @guard.PreparedSource::new(source_text)
  let results : Array[TargetReport] = []
  let mut status = 0
  for target_path in targets {
    let result = check_target(source, target_path)
    results.push(result)
    if result.status > status {
      status = result.status
    }
  }
  { version: 1, source_path, source_io_error: None, status, results, }
}

///|
fn run_batch(
  source_path : String,
  targets : ArrayView[String],
  format : String,
) -> Int32 {
  let report = check_targets(source_path, targets)
  if format == "json" {
    print_line(@json.ToJson::to_json(report).stringify())
  } else if report.source_io_error is Some(message) {
    cli_error("\{Json::string(source_path).stringify()}: \{message}")
  } else {
    for result in report.results {
      let path = Json::string(result.target_path).stringify()
      print_line("\{path} (status \{result.status})")
      if result.io_error is Some(message) {
        print_line("  \{message}")
      }
      for diagnostic in result.diagnostics {
        print_line("  \{text_diagnostic(diagnostic)}")
      }
    }
    print_line(
      "Batch status \{report.status} across \{report.results.length()} target catalogs",
    )
  }
  report.status
}
