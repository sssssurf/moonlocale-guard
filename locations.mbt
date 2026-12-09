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
  after_escape : Array[Int32]
  extra_raw : Array[Int32]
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
fn MessageOffsets::raw_position(
  self : MessageOffsets,
  position : Int32,
) -> Int32 {
  let preceding = count_before_or_at(self.after_escape, position)
  let extra = if preceding == 0 { 0 } else { self.extra_raw[preceding - 1] }
  self.start + position - 1 + extra
}

///|
// The token has already been checked by the JSON parser. Every escape consumes
// two or six raw code points, except a validated surrogate pair consumes twelve.
fn message_offsets(
  chars : Array[Char],
  start : Int32,
  end : Int32,
) -> MessageOffsets {
  let after_escape : Array[Int32] = []
  let extra_raw : Array[Int32] = []
  let mut raw = start
  let mut decoded = 1
  let mut extra = 0
  while raw < end {
    let width = if chars[raw] != '\\' {
      1
    } else if chars[raw + 1] != 'u' {
      2
    } else if chars[raw + 2] is ('d' | 'D') &&
      chars[raw + 3] is ('8' | '9' | 'a' | 'A' | 'b' | 'B') {
      12
    } else {
      6
    }
    raw += width
    decoded += 1
    if width > 1 {
      extra += width - 1
      after_escape.push(decoded)
      extra_raw.push(extra)
    }
  }
  { start: start + 1, after_escape, extra_raw, }
}

///|
fn file_lines(chars : Array[Char]) -> Array[Int32] {
  let first = if chars.get(0) is Some('\uFEFF') { 2 } else { 1 }
  let starts = [first]
  for index, char in chars {
    if char == '\n' || (char == '\r' && chars.get(index + 1) != Some('\n')) {
      starts.push(index + 2)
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
