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
fn TargetReport::text(self : TargetReport, source_path : String) -> String {
  let output = StringBuilder()
  let path = terminal_text(Json::string(self.target_path).stringify())
  output.write_string("\{path} (status \{self.status})\n")
  if self.io_error is Some(message) {
    output.write_string("  \{terminal_text(message)}\n")
  }
  for diagnostic in self.diagnostics {
    output.write_string(
      "  \{text_diagnostic(diagnostic, source_path, self.target_path)}\n",
    )
  }
  output.to_string()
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
  let mut index = if structured { -1 } else { 0 }
  let mut status = 0
  let count = targets.length()
  write_report_chunks(fn() {
    if index < 0 {
      index = 0
      let path = Json::string(source_path).stringify()
      "{\"version\":\{version},\"source_path\":\{path},\"results\":["
    } else if index < count {
      let result = check_target(source, targets[index])
      let separator = if index == 0 { "" } else { "," }
      index += 1
      if result.status > status {
        status = result.status
      }
      if structured {
        separator + result.json(located).stringify()
      } else {
        result.text(source_path)
      }
    } else if index == count {
      index += 1
      set_exit_code(status)
      if structured {
        "],\"status\":\{status}}\n"
      } else {
        "Batch status \{status} across \{count} target catalogs\n"
      }
    } else {
      ""
    }
  })
}
