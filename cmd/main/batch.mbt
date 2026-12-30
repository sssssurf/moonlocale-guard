///|
priv struct TargetReport {
  target_path : String
  status : Int32
  io_error : String?
  diagnostics : Array[@guard.LocatedDiagnostic]
}

///|
extern "js" fn write_report_chunks(next : () -> String) -> Unit =
  #| (next) => {
  #|   const output = process.stdout;
  #|   function pump() {
  #|     while (!output.destroyed) {
  #|       const chunk = next();
  #|       if (chunk === '') return;
  #|       if (!output.write(chunk)) {
  #|         output.once('drain', pump);
  #|         return;
  #|       }
  #|     }
  #|   }
  #|   pump();
  #| }

///|
fn check_target(
  source : @guard.PreparedSource,
  target_path : String,
  source_errors : () -> Array[@guard.LocatedDiagnostic],
) -> TargetReport {
  let text = read_catalog(target_path) catch {
    FileError(message) =>
      return {
        target_path,
        status: 2,
        io_error: Some(message),
        diagnostics: source_errors(),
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
fn TargetReport::json(self : TargetReport, located : Bool) -> Iter[String] {
  let target = Json::string(self.target_path).stringify()
  let error = match self.io_error {
    Some(message) => ",\"io_error\":" + Json::string(message).stringify()
    None => ""
  }
  let header = "{\"target_path\":\{target},\"status\":\{self.status}\{error},\"diagnostics\":["
  Iter::singleton(header)
  .concat(json_diagnostics(self.diagnostics, located))
  .concat(Iter::singleton("]}"))
}

///|
fn TargetReport::text(
  self : TargetReport,
  source_path : String,
) -> Iter[String] {
  let path = terminal_text(Json::string(self.target_path).stringify())
  let mut header = "\{path} (status \{self.status})\n"
  if self.io_error is Some(message) {
    header += "  \{terminal_text(message)}\n"
  }
  Iter::singleton(header).concat(
    self.diagnostics
    .iter()
    .map(item => {
      "  " + text_diagnostic(item, source_path, self.target_path) + "\n"
    }),
  )
}

///|
fn run_batch(
  source_path : String,
  targets : ArrayView[String],
  format : String,
) -> Unit {
  let structured = format is ("json" | "json-v2")
  let located = format == "json-v2"
  let version = if located { 2 } else { 1 }
  let source_text = read_catalog(source_path) catch {
    FileError(message) => {
      if structured {
        let report = Json::object({
          "version": @json.ToJson::to_json(version),
          "source_path": Json::string(source_path),
          "source_io_error": Json::string(message),
          "status": Json::number(2),
          "results": Json::array([]),
        })
        print_line(report.stringify())
      } else {
        cli_file_error(source_path, message)
      }
      set_exit_code(2)
      return
    }
  }
  let source = @guard.PreparedSource::new(source_text)
  // Compute source-only diagnostics once, and only for unreadable targets.
  let mut cached = None
  let source_errors = fn() {
    if cached is Some(rows) {
      rows
    } else {
      let rows = source.lint()
      cached = Some(rows)
      rows
    }
  }
  let mut status = 0
  let results = targets
    .iter()
    .mapi(fn(index, path) {
      let result = check_target(source, path, source_errors)
      status = status.max(result.status)
      if !structured {
        result.text(source_path)
      } else if index == 0 {
        result.json(located)
      } else {
        Iter::singleton(",").concat(result.json(located))
      }
    })
  let body = if structured {
    let path = Json::string(source_path).stringify()
    let header = "{\"version\":\{version},\"source_path\":\{path},\"results\":["
    Iter::singleton(header).concat(results.flatten())
  } else {
    results.flatten()
  }
  // Evaluate the final status only after all targets have been consumed.
  let summary = Iter::singleton(targets.length()).map(fn(count) {
    set_exit_code(status)
    if structured {
      "],\"status\":\{status}}\n"
    } else {
      "Batch status \{status} across \{count} target catalogs\n"
    }
  })
  write_report(body.concat(summary))
}
