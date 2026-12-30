///|
priv suberror InputProblem {
  InputProblem(Int32, String)
}

///|
priv struct Cursor {
  text : String
  // UTF-16 offset for slicing and code-point index for public diagnostics.
  mut offset : Int32
  mut index : Int32
}

///|
fn Cursor::new(text : String) -> Cursor {
  { text, offset: 0, index: 0, }
}

///|
fn Cursor::done(self : Cursor) -> Bool {
  self.offset == self.text.length()
}

///|
fn Cursor::peek(self : Cursor) -> Char {
  self.text.get_char(self.offset).unwrap_or('\u0000')
}

///|
fn Cursor::advance(self : Cursor) -> Unit {
  self.offset += self.peek().utf16_len()
  self.index += 1
}

///|
fn Cursor::slice(self : Cursor, start : Int32) -> String {
  self.text[start:self.offset].to_owned()
}

///|
fn Cursor::problem(self : Cursor, message : String) -> InputProblem {
  InputProblem(self.index + 1, message)
}

///|
fn Cursor::skip_space(self : Cursor) -> Unit {
  while self.peek() is (' ' | '\t' | '\r' | '\n') {
    self.advance()
  }
}

///|
fn Cursor::take(self : Cursor, char : Char) -> Bool {
  if self.peek() == char && !self.done() {
    self.advance()
    true
  } else {
    false
  }
}

///|
fn Cursor::expect(self : Cursor, char : Char) -> Unit raise InputProblem {
  guard self.take(char) else { raise self.problem("Expected '\{char}'") }
}
