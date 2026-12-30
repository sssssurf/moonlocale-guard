///|
/// A 1-based line and Unicode code-point column in the original JSON file.
#derive(Eq, ToJson)
pub(all) struct FileLocation {
  line : Int32
  column : Int32
}

///|
/// A legacy diagnostic with optional locations in the original files.
#derive(ToJson)
pub(all) struct LocatedDiagnostic {
  diagnostic : Diagnostic
  at : FileLocation?
  reference_at : FileLocation?
}

///|
priv struct MessageOffsets {
  start : Int32
  raw : StringView
  checkpoints : Array[(Int32, Int32)]
}

///|
// Return the number of entries <= position in an increasing array.
fn count_before_or_at(positions : Array[Int32], position : Int32) -> Int32 {
  let mut low = 0
  let mut high = positions.length()
  while low < high {
    let middle = low + (high - low) / 2
    if positions[middle] <= position {
      low = middle + 1
    } else {
      high = middle
    }
  }
  low
}

///|
let checkpoint_stride = 128

///|
// The raw token is already validated. Return its UTF-16 width and the number
// of extra raw code points consumed by one decoded scalar.
fn token_width(raw : StringView, offset : Int32) -> (Int32, Int32) {
  if raw[offset] != '\\' {
    (raw.get_char(offset).unwrap().utf16_len(), 0)
  } else if raw[offset + 1] != 'u' {
    (2, 1)
  } else if raw[offset + 2] is ('d' | 'D') &&
    raw[offset + 3] is ('8' | '9' | 'a' | 'A' | 'b' | 'B') {
    (12, 11)
  } else {
    (6, 5)
  }
}

///|
fn MessageOffsets::raw_position(
  self : MessageOffsets,
  position : Int32,
) -> Int32 {
  let index = position - 1
  if self.checkpoints.is_empty() {
    return self.start + index
  }
  let (offset, extra) = self.checkpoints[index / checkpoint_stride]
  for _ in 0..<(index % checkpoint_stride); unit = offset, delta = extra {
    let (width, added) = token_width(self.raw, unit)
    continue unit + width, delta + added
  } nobreak {
    self.start + index + delta
  }
}

///|
// Store the cursor state once per block, including the end of an exact block
// so an incomplete ICU message can still point at its closing JSON quote.
fn message_offsets(raw : StringView, start : Int32) -> MessageOffsets {
  if !raw.contains_char('\\') {
    return { start, raw: "", checkpoints: [], }
  }
  let checkpoints = [(0, 0)]
  for unit = 0, decoded = 0, extra = 0; unit < raw.length(); {
    let (width, added) = token_width(raw, unit)
    if (decoded + 1) % checkpoint_stride == 0 {
      checkpoints.push((unit + width, extra + added))
    }
    continue unit + width, decoded + 1, extra + added
  }
  { start, raw, checkpoints, }
}

///|
fn file_lines(text : String) -> Array[Int32] {
  let cursor = Cursor::new(text)
  ignore(cursor.take('\uFEFF'))
  let starts = [cursor.index + 1]
  while !cursor.done() {
    if cursor.take('\r') {
      ignore(cursor.take('\n'))
      starts.push(cursor.index + 1)
    } else if cursor.take('\n') {
      starts.push(cursor.index + 1)
    } else {
      cursor.advance()
    }
  }
  starts
}

///|
fn CatalogInput::locate(
  self : CatalogInput,
  position : Int32?,
  location : String,
  key : String?,
) -> FileLocation? {
  guard position is Some(position) else { return None }
  let raw = if location == "message" {
    guard (self.catalog, key) is (Ok(entries), Some(key)) &&
      entries.get(key) is Some(entry) else {
      return None
    }
    entry.offsets.raw_position(position)
  } else {
    position
  }
  let count = count_before_or_at(self.lines, raw)
  if count == 0 {
    Some({ line: 1, column: 1, })
  } else {
    Some({ line: count, column: raw - self.lines[count - 1] + 1, })
  }
}
