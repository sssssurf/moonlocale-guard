///|
let usage : String =
  #|Usage: moonlocale-guard check SOURCE.json TARGET.json [--format text|json|json-v2]
  #|       moonlocale-guard check-many SOURCE.json TARGET.json [TARGET.json ...] [--format text|json|json-v2]
  #|       moonlocale-guard lint CATALOG.json [--format text|json|json-v2]
  #|       moonlocale-guard lint-many CATALOG.json [CATALOG.json ...] [--format text|json|json-v2]
  #|All commands also accept --format before the file paths.

///|
extern "js" fn read_file(path : String) -> String =
  #| (path) => {
  #|   const fs = require('node:fs');
  #|   const limit = 2 * 1024 * 1024;
  #|   try {
  #|     const fd = fs.openSync(path, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK);
  #|     try {
  #|       const stat = fs.fstatSync(fd);
  #|       if (!stat.isFile()) return '!Expected a regular file';
  #|       if (stat.size > limit) return '!File exceeds the 2 MiB limit';
  #|       const bytes = Buffer.allocUnsafe(stat.size + 1);
  #|       let used = 0;
  #|       while (used < bytes.length) {
  #|         const length = fs.readSync(fd, bytes, used, bytes.length - used, null);
  #|         if (length === 0) break;
  #|         used += length;
  #|       }
  #|       if (used !== stat.size) return '!File size changed while reading';
  #|       return '=' + new TextDecoder('utf-8', { fatal: true, ignoreBOM: true })
  #|         .decode(bytes.subarray(0, used));
  #|     } finally {
  #|       fs.closeSync(fd);
  #|     }
  #|   } catch (error) {
  #|     if (error.code === 'ERR_ENCODING_INVALID_ENCODED_DATA') return '!Invalid UTF-8';
  #|     return `!Cannot read file (${error.code || 'unknown error'})`;
  #|   }
  #| }

///|
extern "js" fn cli_error(message : String) -> Unit =
  #| (message) => { console.error(message); }

///|
extern "js" fn print_line(message : String) -> Unit =
  #| (message) => { process.stdout.write(message + '\n'); }

///|
extern "js" fn watch_output() -> Unit =
  #| () => {
  #|   let reported = false;
  #|   process.stdout.on('error', (error) => {
  #|     process.exitCode = 2;
  #|     if (!reported) {
  #|       reported = true;
  #|       console.error(`Cannot write report (${error.code || 'unknown error'})`);
  #|     }
  #|   });
  #| }

///|
extern "js" fn set_exit_code(code : Int32) -> Unit =
  #| (code) => { process.exitCode = process.stdout.errored ? 2 : code; }

///|
priv suberror FileError {
  FileError(String)
}

///|
fn read_catalog(path : String) -> String raise FileError {
  let result = read_file(path)
  let body = result[1:].to_owned()
  guard result.has_prefix("=") else { raise FileError(body) }
  body
}

///|
fn read_catalog_for_check(path : String) -> Result[String, String] {
  Ok(read_catalog(path)) catch {
    FileError(message) => Err(message)
  }
}

///|
fn terminal_text(text : String) -> String {
  let output = StringBuilder(capacity=text.length())
  for char in text {
    let code = char.to_int()
    match code {
      0x0000..<=0x001F
      | 0x007F..<=0x009F
      | 0x061C
      | 0x200E..<=0x200F
      | 0x2028..<=0x202E
      | 0x2066..<=0x2069 =>
        output.write_string("\\u{\{code.to_string(radix=16)}}")
      _ => output.write_char(char)
    }
  }
  output.to_string()
}

///|
fn cli_file_error(path : String, message : String) -> Unit {
  cli_error(terminal_text("\{Json::string(path).stringify()}: \{message}"))
}

///|
fn text_file_location(path : String, at : @guard.FileLocation) -> String {
  "\{Json::string(path).stringify()}:\{at.line}:\{at.column}"
}

///|
fn text_diagnostic(
  item : @guard.LocatedDiagnostic,
  source_path : String,
  target_path : String,
) -> String {
  let diagnostic = item.diagnostic
  let key = match diagnostic.key {
    Some(key) => " \{Json::string(key).stringify()}"
    None => ""
  }
  let path = if diagnostic.path.is_empty() {
    ""
  } else {
    " / " + diagnostic.path.join(" / ")
  }
  let position = match diagnostic.position {
    Some(position) => " @\{position}"
    None => ""
  }
  let reference = match diagnostic.reference_position {
    Some(position) => {
      let path = if diagnostic.reference_path.is_empty() {
        ""
      } else {
        " / " + diagnostic.reference_path.join(" / ")
      }
      " [source\{path} @\{position}]"
    }
    None => ""
  }
  let mut files = ""
  if item.at is Some(at) {
    let filename = if diagnostic.side == "source" {
      source_path
    } else {
      target_path
    }
    files += " [\{text_file_location(filename, at)}]"
  }
  if item.reference_at is Some(at) {
    files += " [reference \{text_file_location(source_path, at)}]"
  }
  terminal_text(
    "\{diagnostic.side}\{key}\{path}\{position}: \{diagnostic.code}: \{diagnostic.message}\{reference}\{files}",
  )
}

///|
// Serialize one diagnostic at a time, without building a second JSON tree.
fn json_diagnostics(
  items : Array[@guard.LocatedDiagnostic],
  located : Bool,
) -> Iter[String] {
  items
  .iter()
  .mapi(fn(index, item) {
    let json = if located {
      @json.ToJson::to_json(item)
    } else {
      @json.ToJson::to_json(item.diagnostic)
    }
    if index == 0 {
      json.stringify()
    } else {
      "," + json.stringify()
    }
  })
}

///|
fn write_report(parts : Iter[String]) -> Unit {
  // Group small fragments so a slow pipe does not need one write per finding.
  write_report_chunks(fn() {
    let chunk = StringBuilder()
    let mut size = 0
    while size < 32_768 {
      guard parts.next() is Some(part) else { break }
      chunk.write_string(part)
      size += part.length()
    }
    chunk.to_string()
  })
}

///|
fn run_single(
  source_path : String,
  target_path : String?,
  format : String,
) -> Int32 {
  let source_input = read_catalog_for_check(source_path)
  let target_input = target_path.map(read_catalog_for_check)
  let legacy = format == "json" && target_path is Some(_)
  let mut errors = ""
  if source_input is Err(error) {
    errors += ",\"source_io_error\":" + Json::string(error).stringify()
    if format == "text" || legacy {
      cli_file_error(source_path, error)
    }
  }
  if (target_path, target_input) is (Some(path), Some(Err(error))) {
    errors += ",\"target_io_error\":" + Json::string(error).stringify()
    if format != "json-v2" {
      cli_file_error(path, error)
    }
  }
  // Keep check's original v1 I/O contract: stderr only.
  if legacy && errors != "" {
    return 2
  }
  let diagnostics = match (source_input, target_input) {
    (Ok(source), Some(Ok(target))) =>
      @guard.PreparedSource::new(source).check_located(target)
    (Ok(source), _) => @guard.lint(source)
    (Err(_), Some(Ok(target))) => @guard.lint(target, as_target=true)
    _ => []
  }
  let status = if errors == "" { diagnostic_status(diagnostics) } else { 2 }
  if format == "text" {
    if status == 0 {
      print_line(
        if target_path is None {
          "OK: valid catalog syntax"
        } else {
          "OK: no translation contract differences"
        },
      )
    } else if !diagnostics.is_empty() {
      let target = target_path.unwrap_or(source_path)
      write_report(
        diagnostics
        .iter()
        .map(item => text_diagnostic(item, source_path, target) + "\n"),
      )
    }
  } else {
    let located = format == "json-v2"
    let header = if legacy {
      "{\"version\":1,\"diagnostics\":["
    } else {
      let version = if located { 2 } else { 1 }
      let source = Json::string(source_path).stringify()
      let target = match target_path {
        Some(path) => ",\"target_path\":" + Json::string(path).stringify()
        None => ""
      }
      "{\"version\":\{version},\"source_path\":\{source}\{target},\"status\":\{status},\"diagnostics\":["
    }
    write_report(
      Iter::singleton(header)
      .concat(json_diagnostics(diagnostics, located))
      .concat(Iter::singleton("]\{errors}}\n")),
    )
  }
  status
}

///|
fn diagnostic_status(diagnostics : Array[@guard.LocatedDiagnostic]) -> Int32 {
  if diagnostics.any(d => {
      d.diagnostic.code is ("invalid_catalog" | "invalid_pattern")
    }) {
    2
  } else if diagnostics.is_empty() {
    0
  } else {
    1
  }
}

///|
fn run_command(command : String, args : ArrayView[String]) -> Unit {
  let (paths, format) = match args {
    ["--format", value, .. paths] | [.. paths, "--format", value] =>
      (paths, value)
    _ => (args, "text")
  }
  guard format is ("text" | "json" | "json-v2") && !paths.contains("--format") else {
    cli_error(usage)
    set_exit_code(2)
    return
  }
  match (command, paths) {
    ("lint", [path]) => set_exit_code(run_single(path, None, format))
    ("lint-many", files) if !files.is_empty() =>
      write_batch(None, files, format, text => @guard.lint(text), () => [])
    ("check", [source, target]) =>
      set_exit_code(run_single(source, Some(target), format))
    ("check-many", [source, .. targets]) if !targets.is_empty() =>
      run_batch(source, targets, format)
    _ => {
      cli_error(usage)
      set_exit_code(2)
    }
  }
}

///|
fn main {
  watch_output()
  let args = @env.args()
  match args[2:] {
    ["--help"] | ["-h"] => {
      print_line(usage)
      set_exit_code(0)
    }
    [command, .. rest] => run_command(command, rest)
    _ => {
      cli_error(usage)
      set_exit_code(2)
    }
  }
}
