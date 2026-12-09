///|
priv struct TargetReport {
  target_path : String
  status : Int32
  io_error : String?
  diagnostics : Array[@guard.LocatedDiagnostic]
}

///|
priv struct BatchReport {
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
  let diagnostics = source.check_located(text)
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
  { source_path, source_io_error: None, status, results, }
}

///|
fn TargetReport::json(self : TargetReport, located : Bool) -> Json {
  let object = {
    "target_path": Json::string(self.target_path),
    "status": @json.ToJson::to_json(self.status),
  }
  if self.io_error is Some(error) {
    object["io_error"] = Json::string(error)
  }
  object["diagnostics"] = json_diagnostics(self.diagnostics, located)
  Json::object(object)
}

///|
fn BatchReport::json(self : BatchReport, located : Bool) -> Json {
  let object = {
    "version": Json::number(if located { 2 } else { 1 }),
    "source_path": Json::string(self.source_path),
  }
  if self.source_io_error is Some(error) {
    object["source_io_error"] = Json::string(error)
  }
  object["status"] = @json.ToJson::to_json(self.status)
  object["results"] = Json::array(
    self.results.map(result => result.json(located)),
  )
  Json::object(object)
}

///|
fn run_batch(
  source_path : String,
  targets : ArrayView[String],
  format : String,
) -> Int32 {
  let report = check_targets(source_path, targets)
  if format is ("json" | "json-v2") {
    print_line(report.json(format == "json-v2").stringify())
  } else if report.source_io_error is Some(message) {
    cli_file_error(source_path, message)
  } else {
    for result in report.results {
      let path = terminal_text(Json::string(result.target_path).stringify())
      print_line("\{path} (status \{result.status})")
      if result.io_error is Some(message) {
        print_line("  \{terminal_text(message)}")
      }
      for diagnostic in result.diagnostics {
        print_line(
          "  \{text_diagnostic(diagnostic, source_path, result.target_path)}",
        )
      }
    }
    print_line(
      "Batch status \{report.status} across \{report.results.length()} target catalogs",
    )
  }
  report.status
}
