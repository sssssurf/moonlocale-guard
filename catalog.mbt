///|
priv struct CatalogEntry {
  position : Int32
  pattern : EntryPattern
  offsets : MessageOffsets
}

///|
// Only the source survives multiple comparisons. Keep target text until its
// ID is visited, then release the temporary syntax tree after comparing it.
priv enum EntryPattern {
  Compiled(Result[Scope, PatternProblem])
  Unparsed(String)
}

///|
fn EntryPattern::read(self : EntryPattern) -> Result[Scope, PatternProblem] {
  match self {
    Compiled(result) => result
    Unparsed(text) => parse_pattern(text)
  }
}

///|
let invalid_json_string : String = "Invalid JSON string escape or character"

///|
fn Cursor::json_hex_quad(self : Cursor) -> Int32 raise InputProblem {
  let mut value = 0
  for _ in 0..<4 {
    let char = self.peek()
    let digit = match char {
      '0'..<='9' => char.to_int() - '0'.to_int()
      'a'..<='f' => char.to_int() - 'a'.to_int() + 10
      'A'..<='F' => char.to_int() - 'A'.to_int() + 10
      _ => raise self.problem(invalid_json_string)
    }
    value = (value << 4) + digit
    self.advance()
  }
  value
}

///|
// Only rescan rejected or truncated tokens. An earlier invalid escape or
// control character is more actionable than the missing closing quote.
fn Cursor::locate_json_string_error(
  self : Cursor,
  start : Int32,
  start_offset : Int32,
  end : Int32,
) -> Unit raise InputProblem {
  self.index = start + 1
  self.offset = start_offset + 1
  while self.index < end {
    if self.take('\\') {
      if self.done() {
        return
      }
      let escape_position = self.index
      match self.peek() {
        '"' | '\\' | '/' | 'b' | 'f' | 'n' | 'r' | 't' => self.advance()
        'u' => {
          self.advance()
          match self.json_hex_quad() {
            0xD800..<=0xDBFF => {
              guard self.take('\\') &&
                self.take('u') &&
                self.json_hex_quad() is (0xDC00..<=0xDFFF) else {
                raise InputProblem(escape_position, invalid_json_string)
              }
            }
            0xDC00..<=0xDFFF =>
              raise InputProblem(escape_position, invalid_json_string)
            _ => ()
          }
        }
        _ => raise self.problem(invalid_json_string)
      }
    } else {
      guard self.peek() >= ' ' else { raise self.problem(invalid_json_string) }
      self.advance()
    }
  }
}

///|
fn Cursor::json_string(self : Cursor) -> String raise InputProblem {
  let start = self.index
  let start_offset = self.offset
  self.expect('"')
  while !self.done() {
    if self.take('"') {
      let value = @json.parse(self.text[start_offset:self.offset]) catch {
        _ => {
          self.locate_json_string_error(start, start_offset, self.index - 1)
          raise InputProblem(start + 1, invalid_json_string)
        }
      }
      match value {
        String(text) => return text
        _ => raise InputProblem(start + 1, "Expected a JSON string")
      }
    }
    if self.take('\\') && self.done() {
      break
    }
    self.advance()
  }
  self.locate_json_string_error(start, start_offset, self.index)
  raise self.problem("Unterminated JSON string")
}

///|
fn Cursor::catalog(
  cursor : Cursor,
  prepare~ : Bool,
) -> Map[String, CatalogEntry] raise InputProblem {
  ignore(cursor.take('\uFEFF'))
  cursor.skip_space()
  cursor.expect('{')
  cursor.skip_space()
  let entries : Map[String, CatalogEntry] = Map([])
  if !cursor.take('}') {
    while true {
      let position = cursor.index + 1
      let key = cursor.json_string()
      guard !entries.contains(key) else {
        raise InputProblem(
          position,
          "Duplicate message ID \{Json::string(key).stringify()}",
        )
      }
      guard entries.length() < 20_000 else {
        raise InputProblem(position, "Catalog exceeds 20,000 messages")
      }
      cursor.skip_space()
      cursor.expect(':')
      cursor.skip_space()
      let start = cursor.index + 2
      let content = cursor.offset + 1
      let text = cursor.json_string()
      let pattern = if prepare {
        Compiled(parse_pattern(text))
      } else {
        Unparsed(text)
      }
      let offsets = message_offsets(
        cursor.text[content:cursor.offset - 1],
        start,
      )
      entries[key] = { position, pattern, offsets, }
      cursor.skip_space()
      if cursor.take('}') {
        break
      }
      cursor.expect(',')
      cursor.skip_space()
    }
  }
  cursor.skip_space()
  guard cursor.done() else {
    raise cursor.problem("Unexpected content after the catalog")
  }
  entries
}

///|
priv struct CatalogInput {
  catalog : Result[Map[String, CatalogEntry], InputProblem]
  lines : Array[Int32]
}

///|
fn CatalogInput::parse(text : String, prepare~ : Bool = false) -> CatalogInput {
  guard text.length() <= 2_097_152 else {
    return {
      catalog: Err(
        InputProblem(1, "Catalog exceeds 2,097,152 UTF-16 code units"),
      ),
      lines: [1],
    }
  }
  let cursor = Cursor::new(text)
  let catalog = Ok(cursor.catalog(prepare~)) catch { error => Err(error) }
  { catalog, lines: file_lines(text), }
}
