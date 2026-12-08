///|
priv suberror InputProblem {
  InputProblem(Int32, String)
}

///|
priv struct Cursor {
  chars : Array[Char]
  mut index : Int32
}

///|
fn Cursor::new(text : String) -> Cursor {
  { chars: text.to_array(), index: 0, }
}

///|
fn Cursor::done(self : Cursor) -> Bool {
  self.index == self.chars.length()
}

///|
fn Cursor::peek(self : Cursor) -> Char {
  self.chars.get(self.index).unwrap_or('\u0000')
}

///|
fn Cursor::slice(self : Cursor, start : Int32) -> String {
  String::from_array(self.chars[start:self.index])
}

///|
fn Cursor::problem(self : Cursor, message : String) -> InputProblem {
  InputProblem(self.index + 1, message)
}

///|
fn Cursor::skip_space(self : Cursor) -> Unit {
  while self.peek() is (' ' | '\t' | '\r' | '\n') {
    self.index += 1
  }
}

///|
fn Cursor::take(self : Cursor, char : Char) -> Bool {
  if self.peek() == char && !self.done() {
    self.index += 1
    true
  } else {
    false
  }
}

///|
fn Cursor::expect(self : Cursor, char : Char) -> Unit raise InputProblem {
  guard self.take(char) else { raise self.problem("Expected '\{char}'") }
}
