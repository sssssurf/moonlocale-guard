///|
// The two syntax properties are stable across Unicode versions (UAX #31).
fn is_pattern_space(char : Char) -> Bool {
  match char.to_int() {
    0x0009..<=0x000D | 0x0020 | 0x0085 | 0x200E..<=0x200F | 0x2028..<=0x2029 =>
      true
    _ => false
  }
}

///|
fn is_pattern_syntax(char : Char) -> Bool {
  match char.to_int() {
    0x0021..<=0x002F
    | 0x003A..<=0x0040
    | 0x005B..<=0x005E
    | 0x0060
    | 0x007B..<=0x007E => true
    0x00A1..<=0x00A7
    | 0x00A9
    | 0x00AB..<=0x00AC
    | 0x00AE
    | 0x00B0..<=0x00B1
    | 0x00B6
    | 0x00BB
    | 0x00BF
    | 0x00D7
    | 0x00F7 => true
    0x2010..<=0x2027 | 0x2030..<=0x203E | 0x2041..<=0x2053 | 0x2055..<=0x205E =>
      true
    0x2190..<=0x245F | 0x2500..<=0x2775 | 0x2794..<=0x2BFF | 0x2E00..<=0x2E7F =>
      true
    0x3001..<=0x3003
    | 0x3008..<=0x3020
    | 0x3030
    | 0xFD3E..<=0xFD3F
    | 0xFE45..<=0xFE46 => true
    _ => false
  }
}

///|
fn is_icu_name_char(char : Char) -> Bool {
  // Disallow control and direction override characters in names that become
  // diagnostic text. Direction marks that are pattern whitespace still work
  // as separators, and both can be used in the message text itself.
  match char.to_int() {
    0x0000..<=0x001F
    | 0x007F..<=0x009F
    | 0x061C
    | 0x202A..<=0x202E
    | 0x2066..<=0x2069 => false
    _ => !is_pattern_space(char) && !is_pattern_syntax(char)
  }
}

///|
fn Cursor::skip_pattern_space(self : Cursor) -> Unit {
  while is_pattern_space(self.peek()) {
    self.index += 1
  }
}
