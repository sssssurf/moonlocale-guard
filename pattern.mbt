///|
priv struct Scope {
  position : Int32
  arguments : Map[String, Map[String, Int32]]
  selectors : Map[String, Selector]
  mut number : Int32?
}

///|
priv struct Selector {
  position : Int32
  kind : String
  offset : String
  branches : Map[String, Scope]
}

///|
fn is_digit(char : Char) -> Bool {
  char >= '0' && char <= '9'
}

///|
fn is_name_char(char : Char) -> Bool {
  (char >= 'a' && char <= 'z') ||
  (char >= 'A' && char <= 'Z') ||
  char == '_' ||
  is_digit(char)
}

///|
fn Cursor::name(self : Cursor) -> String raise InputProblem {
  let start = self.index
  guard is_name_char(self.peek()) else {
    raise self.problem(
      "Expected an ASCII argument name, formatter or branch key",
    )
  }
  self.index += 1
  while is_name_char(self.peek()) {
    self.index += 1
  }
  self.slice(start)
}

///|
fn Cursor::integer(
  self : Cursor,
  negative_allowed : Bool,
) -> String raise InputProblem {
  let negative = negative_allowed && self.take('-')
  guard is_digit(self.peek()) else { raise self.problem("Expected an integer") }
  while self.take('0') {
    ()
  }
  let first_significant = self.index
  while is_digit(self.peek()) {
    self.index += 1
  }
  let magnitude = self.slice(first_significant)
  if magnitude == "" {
    "0"
  } else if negative {
    "-\{magnitude}"
  } else {
    magnitude
  }
}

///|
fn Cursor::skip_quoted_text(self : Cursor, plural : Bool) -> Unit {
  self.index += 1
  if self.take('\'') {
    return
  }
  let next = self.peek()
  guard next is ('{' | '}') || (plural && next == '#') else { return }
  ignore(self.finish_quote())
}

///|
fn Cursor::finish_quote(self : Cursor) -> Bool {
  while !self.done() {
    if self.take('\'') {
      if !self.take('\'') {
        return true
      }
    } else {
      self.index += 1
    }
  }
  false
}

///|
fn Cursor::skip_style(self : Cursor) -> Unit raise InputProblem {
  self.skip_space()
  guard !self.done() && self.peek() != '}' else {
    raise self.problem("Expected a formatter style")
  }
  let mut nested = 0
  while !self.done() {
    match self.peek() {
      '}' if nested == 0 => return
      '}' => {
        nested -= 1
        self.index += 1
      }
      '{' => {
        nested += 1
        self.index += 1
      }
      '\'' => {
        self.index += 1
        if !self.take('\'') && !self.finish_quote() {
          raise self.problem("Unterminated quote in formatter style")
        }
      }
      _ => self.index += 1
    }
  }
}

///|
fn Scope::add_argument(
  self : Scope,
  name : String,
  kind : String,
  position : Int32,
) -> Unit {
  let formats = match self.arguments.get(name) {
    Some(formats) => formats
    None => {
      let formats = Map([])
      self.arguments[name] = formats
      formats
    }
  }
  if !formats.contains(kind) {
    formats[kind] = position
  }
}

///|
fn Cursor::scope(
  self : Cursor,
  depth : Int32,
  plural : Bool,
) -> Scope raise InputProblem {
  guard depth <= 32 else {
    raise self.problem("Message nesting exceeds 32 branches")
  }
  let scope : Scope = {
    position: self.index + 1,
    arguments: Map([]),
    selectors: Map([]),
    number: None,
  }
  while !self.done() {
    match self.peek() {
      '}' => break
      '{' => self.argument(scope, depth)
      '\'' => self.skip_quoted_text(plural)
      '#' if plural => {
        if scope.number is None {
          scope.number = Some(self.index + 1)
        }
        self.index += 1
      }
      _ => self.index += 1
    }
  }
  scope
}

///|
fn Cursor::argument(
  self : Cursor,
  scope : Scope,
  depth : Int32,
) -> Unit raise InputProblem {
  let position = self.index + 1
  self.expect('{')
  self.skip_space()
  let name = self.name()
  if name.has_prefix("0") && name.length() > 1 && name.to_array().all(is_digit) {
    raise InputProblem(
      position, "A numeric argument index cannot have leading zeros",
    )
  }
  self.skip_space()
  if self.take('}') {
    scope.add_argument(name, "plain", position)
    return
  }
  self.expect(',')
  self.skip_space()
  let kind = self.name()
  self.skip_space()
  match kind {
    "number" | "date" | "time" => {
      if self.take(',') {
        self.skip_style()
      }
      self.expect('}')
      scope.add_argument(name, kind, position)
    }
    "select" | "plural" | "selectordinal" => {
      guard !scope.selectors.contains(name) else {
        raise InputProblem(
          position,
          "Repeated selector '\{name}' in one branch scope",
        )
      }
      scope.selectors[name] = self.selector(position, kind, depth)
    }
    _ => raise self.problem("Unsupported formatter '\{kind}'")
  }
}

///|
fn Cursor::selector(
  self : Cursor,
  position : Int32,
  kind : String,
  depth : Int32,
) -> Selector raise InputProblem {
  let plural = kind != "select"
  self.expect(',')
  self.skip_space()
  let mut offset = "0"
  if plural && is_name_char(self.peek()) {
    let start = self.index
    let word = self.name()
    self.skip_space()
    if word == "offset" && self.take(':') {
      self.skip_space()
      offset = self.integer(false)
      self.skip_space()
    } else {
      self.index = start
    }
  }
  let branches : Map[String, Scope] = Map([])
  while !self.take('}') {
    let branch_position = self.index + 1
    let key = if plural && self.take('=') {
      "=\{self.integer(true)}"
    } else {
      let name = self.name()
      if plural &&
        !(name is ("zero" | "one" | "two" | "few" | "many" | "other")) {
        raise InputProblem(branch_position, "Unknown plural category '\{name}'")
      }
      name
    }
    guard !branches.contains(key) else {
      raise InputProblem(branch_position, "Duplicate branch '\{key}'")
    }
    self.skip_space()
    self.expect('{')
    branches[key] = self.scope(depth + 1, plural)
    self.expect('}')
    self.skip_space()
  }
  guard branches.contains("other") else {
    raise InputProblem(position, "Selector requires an 'other' branch")
  }
  { position, kind, offset, branches, }
}

///|
fn parse_pattern(text : String) -> Scope raise InputProblem {
  let cursor = Cursor::new(text)
  let scope = cursor.scope(0, false)
  guard cursor.done() else { raise cursor.problem("Unmatched closing brace") }
  scope
}
