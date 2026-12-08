///|
let usage : String = "Usage: moonlocale-guard check SOURCE.json TARGET.json [--format text|json]"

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
  #| (message) => { console.log(message); }

///|
extern "js" fn set_exit_code(code : Int32) -> Unit =
  #| (code) => { process.exitCode = code; }

///|
fn read_catalog(path : String) -> String? {
  let result = read_file(path)
  let body = result[1:].to_owned()
  if result.has_prefix("=") {
    Some(body)
  } else {
    cli_error("\{Json::string(path).stringify()}: \{body}")
    None
  }
}

///|
fn text_diagnostic(diagnostic : @guard.Diagnostic) -> String {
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
  "\{diagnostic.side}\{key}\{path}\{position}: \{diagnostic.code}: \{diagnostic.message}\{reference}"
}

///|
fn run_check(
  source_path : String,
  target_path : String,
  format : String,
) -> Int32 {
  let source = read_catalog(source_path)
  let target = read_catalog(target_path)
  guard (source, target) is (Some(source), Some(target)) else { return 2 }
  let diagnostics = @guard.check(source, target)
  if format == "json" {
    let report = Json::object({
      "version": Json::number(1),
      "diagnostics": @json.ToJson::to_json(diagnostics),
    })
    print_line(report.stringify())
  } else if diagnostics.is_empty() {
    print_line("OK: no translation contract differences")
  } else {
    for diagnostic in diagnostics {
      print_line(text_diagnostic(diagnostic))
    }
  }
  if diagnostics.any(d => d.code is ("invalid_catalog" | "invalid_pattern")) {
    2
  } else if diagnostics.is_empty() {
    0
  } else {
    1
  }
}

///|
fn main {
  let args = @env.args()
  let status = match args[2:] {
    ["--help"] | ["-h"] => {
      print_line(usage)
      0
    }
    ["check", source, target] => run_check(source, target, "text")
    ["check", source, target, "--format", "text" | "json" as format] =>
      run_check(source, target, format)
    _ => {
      cli_error(usage)
      2
    }
  }
  set_exit_code(status)
}
