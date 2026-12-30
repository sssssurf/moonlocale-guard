///|
priv struct FileReport {
  path : String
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
fn inspect_file(
  path : String,
  inspect_catalog : (String) -> Array[@guard.LocatedDiagnostic],
  source_errors : () -> Array[@guard.LocatedDiagnostic],
) -> FileReport {
  let text = read_catalog(path) catch {
    FileError(message) =>
      return {
        path,
        status: 2,
        io_error: Some(message),
        diagnostics: source_errors(),
      }
  }
  let diagnostics = inspect_catalog(text)
  { path, status: diagnostic_status(diagnostics), io_error: None, diagnostics, }
}

///|
fn FileReport::json(
  self : FileReport,
  located : Bool,
  standalone : Bool,
) -> Iter[String] {
  let path = Json::string(self.path).stringify()
  let path_key = if standalone { "source_path" } else { "target_path" }
  let error_key = if standalone { "source_io_error" } else { "io_error" }
  let error = match self.io_error {
    Some(message) => ",\"\{error_key}\":" + Json::string(message).stringify()
    None => ""
  }
  let header = "{\"\{path_key}\":\{path},\"status\":\{self.status}\{error},\"diagnostics\":["
  Iter::singleton(header)
  .concat(json_diagnostics(self.diagnostics, located))
  .concat(Iter::singleton("]}"))
}

///|
fn FileReport::text(self : FileReport, source_path : String) -> Iter[String] {
  let path = terminal_text(Json::string(self.path).stringify())
  let mut header = "\{path} (status \{self.status})\n"
  if self.io_error is Some(message) {
    header += "  \{terminal_text(message)}\n"
  }
  Iter::singleton(header).concat(
    self.diagnostics
    .iter()
    .map(item => "  " + text_diagnostic(item, source_path, self.path) + "\n"),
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
  write_batch(
    Some(source_path),
    targets,
    format,
    text => source.check_located(text),
    source_errors,
  )
}

///|
// Stream each independent lint or comparison before opening the next file.
fn write_batch(
  source_path : String?,
  files : ArrayView[String],
  format : String,
  inspect_catalog : (String) -> Array[@guard.LocatedDiagnostic],
  source_errors : () -> Array[@guard.LocatedDiagnostic],
) -> Unit {
  let structured = format != "text"
  let located = format == "json-v2"
  let standalone = source_path is None
  let mut status = 0
  let results = files
    .iter()
    .mapi(fn(index, path) {
      let result = inspect_file(path, inspect_catalog, source_errors)
      status = status.max(result.status)
      if !structured {
        result.text(source_path.unwrap_or(path))
      } else if index == 0 {
        result.json(located, standalone)
      } else {
        Iter::singleton(",").concat(result.json(located, standalone))
      }
    })
  let body = if structured {
    let version = if located { 2 } else { 1 }
    let source = match source_path {
      Some(path) => ",\"source_path\":" + Json::string(path).stringify()
      None => ""
    }
    let header = "{\"version\":\{version}\{source},\"results\":["
    Iter::singleton(header).concat(results.flatten())
  } else {
    results.flatten()
  }
  // Evaluate the final status only after all targets have been consumed.
  let summary = Iter::singleton(files.length()).map(fn(count) {
    set_exit_code(status)
    if structured {
      "],\"status\":\{status}}\n"
    } else if standalone {
      "Lint status \{status} across \{count} catalogs\n"
    } else {
      "Batch status \{status} across \{count} target catalogs\n"
    }
  })
  write_report(body.concat(summary))
}
