///|
// A branch commonly has zero or one variable, format or selector. Allocate
// a hash table only when a second distinct name is inserted during parsing.
priv enum Bindings[V] {
  Empty
  Single(String, V)
  Multiple(Map[String, V])
}

///|
fn[V] Bindings::get(self : Bindings[V], name : String) -> V? {
  match self {
    Empty => None
    Single(key, value) => if key == name { Some(value) } else { None }
    Multiple(entries) => entries.get(name)
  }
}

///|
fn[V] Bindings::put(
  self : Bindings[V],
  name : String,
  value : V,
) -> Bindings[V] {
  match self {
    Empty => Single(name, value)
    Single(key, _) if key == name => Single(name, value)
    Single(key, previous) => Multiple(Map([(key, previous), (name, value)]))
    Multiple(entries) => {
      entries[name] = value
      self
    }
  }
}

///|
fn[V] Bindings::sorted_names(self : Bindings[V]) -> Array[String] {
  match self {
    Empty => []
    Single(name, _) => [name]
    Multiple(entries) => sorted_keys(entries)
  }
}

///|
priv struct Scope {
  position : Int32
  mut arguments : Bindings[Bindings[Int32]]
  mut selectors : Bindings[Selector]
  mut number : Int32?
}

///|
priv struct Selector {
  position : Int32
  kind : String
  kind_position : Int32
  offset : String
  offset_position : Int32
  branches : Map[String, Branch]
}

///|
priv struct Branch {
  position : Int32
  body : Scope
}

///|
fn is_digit(char : Char) -> Bool {
  char >= '0' && char <= '9'
}

///|
fn Cursor::name(self : Cursor) -> String raise InputProblem {
  let start = self.offset
  guard is_icu_name_char(self.peek()) else {
    raise self.problem("Expected an ICU argument name, formatter or branch key")
  }
  self.advance()
  while is_icu_name_char(self.peek()) {
    self.advance()
  }
  self.slice(start)
}

///|
fn Cursor::integer(
  self : Cursor,
  negative_allowed : Bool,
) -> String raise InputProblem {
  let position = self.index + 1
  let negative = negative_allowed && self.take('-')
  if !negative {
    ignore(self.take('+'))
  }
  guard is_digit(self.peek()) else { raise self.problem("Expected an integer") }
  while self.take('0') {
    ()
  }
  let first_significant = self.offset
  while is_digit(self.peek()) {
    self.advance()
  }
  let magnitude = self.slice(first_significant)
  let exact_limit = "9007199254740991"
  guard magnitude.length() < exact_limit.length() ||
    (
      magnitude.length() == exact_limit.length() &&
      magnitude.lexical_compare(exact_limit) <= 0
    ) else {
    raise InputProblem(
      position, "Integer exceeds ICU's portable exact range (2^53 - 1)",
    )
  }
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
  self.advance()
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
      self.advance()
    }
  }
  false
}

///|
fn Cursor::skip_style(self : Cursor) -> Unit raise InputProblem {
  self.skip_pattern_space()
  guard !self.done() && self.peek() != '}' else {
    raise self.problem("Expected a formatter style")
  }
  let mut nested = 0
  while !self.done() {
    match self.peek() {
      '}' if nested == 0 => return
      '}' => {
        nested -= 1
        self.advance()
      }
      '{' => {
        nested += 1
        self.advance()
      }
      '\'' => {
        self.advance()
        if !self.take('\'') && !self.finish_quote() {
          raise self.problem("Unterminated quote in formatter style")
        }
      }
      _ => self.advance()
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
  let formats = self.arguments.get(name).unwrap_or(Empty)
  if formats.get(kind) is None {
    self.arguments = self.arguments.put(name, formats.put(kind, position))
  }
}

///|
fn Cursor::scope(
  self : Cursor,
  path : Array[(String, String)],
  plural : Bool,
) -> Scope raise InputProblem {
  guard path.length() <= 32 else {
    raise self.problem("Message nesting exceeds 32 branches")
  }
  let scope : Scope = {
    position: self.index + 1,
    arguments: Empty,
    selectors: Empty,
    number: None,
  }
  while !self.done() {
    match self.peek() {
      '}' => break
      '{' => self.argument(scope, path)
      '\'' => self.skip_quoted_text(plural)
      '#' if plural => {
        if scope.number is None {
          scope.number = Some(self.index + 1)
        }
        self.advance()
      }
      _ => self.advance()
    }
  }
  scope
}

///|
fn Cursor::argument(
  self : Cursor,
  scope : Scope,
  path : Array[(String, String)],
) -> Unit raise InputProblem {
  let position = self.index + 1
  self.expect('{')
  self.skip_pattern_space()
  let starts_with_digit = is_digit(self.peek())
  let name = self.name()
  if starts_with_digit && name.iter().all(is_digit) {
    if name.has_prefix("0") && name.length() > 1 {
      raise InputProblem(
        position, "A numeric argument index cannot have leading zeros",
      )
    }
    let max_index = "32767"
    if name.length() > max_index.length() ||
      (
        name.length() == max_index.length() &&
        name.lexical_compare(max_index) > 0
      ) {
      raise InputProblem(
        position, "Numeric argument index exceeds ICU's limit of 32767",
      )
    }
  }
  self.skip_pattern_space()
  if self.take('}') {
    scope.add_argument(name, "plain", position)
    return
  }
  self.expect(',')
  self.skip_pattern_space()
  let formatter_position = self.index + 1
  let formatter = self.name()
  let kind = String::from_iter(formatter.iter().map(Char::to_ascii_lowercase))
  self.skip_pattern_space()
  match kind {
    "number" | "date" | "time" => {
      if self.take(',') {
        self.skip_style()
      }
      self.expect('}')
      scope.add_argument(name, kind, position)
    }
    "select" | "plural" | "selectordinal" => {
      guard scope.selectors.get(name) is None else {
        raise InputProblem(
          position,
          "Repeated selector '\{name}' in one branch scope",
        )
      }
      let selector = self.selector(
        name, position, kind, formatter_position, path,
      )
      scope.selectors = scope.selectors.put(name, selector)
    }
    _ =>
      raise InputProblem(
        formatter_position,
        "Unsupported formatter '\{formatter}'",
      )
  }
}

///|
fn Cursor::selector(
  self : Cursor,
  selector_name : String,
  position : Int32,
  kind : String,
  kind_position : Int32,
  path : Array[(String, String)],
) -> Selector raise InputProblem {
  let plural = kind != "select"
  self.expect(',')
  self.skip_pattern_space()
  let mut offset = "0"
  // An implicit zero has no numeric token. Anchor it to the selector.
  let mut offset_position = position
  if plural && is_icu_name_char(self.peek()) {
    let start = self.index
    let start_offset = self.offset
    let word = self.name()
    if word == "offset" {
      guard self.take(':') else {
        raise self.problem("Expected ':' immediately after 'offset'")
      }
      self.skip_pattern_space()
      offset_position = self.index + 1
      offset = self.integer(false)
      self.skip_pattern_space()
    } else {
      self.index = start
      self.offset = start_offset
    }
  }
  let branches : Map[String, Branch] = Map([], capacity=2)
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
    self.skip_pattern_space()
    self.expect('{')
    // Leave the active branch on the stack if its body fails to parse.
    path.push((selector_name, key))
    let body = self.scope(path, plural)
    branches[key] = { position: branch_position, body, }
    self.expect('}')
    ignore(path.pop())
    self.skip_pattern_space()
  }
  guard branches.contains("other") else {
    raise InputProblem(position, "Selector requires an 'other' branch")
  }
  { position, kind, kind_position, offset, offset_position, branches, }
}

///|
priv struct PatternProblem {
  position : Int32
  message : String
  path : Array[String]
}

///|
fn parse_pattern(text : String) -> Result[Scope, PatternProblem] {
  let cursor = Cursor::new(text)
  let path = []
  let scope = cursor.scope(path, false) catch {
    InputProblem(position, message) =>
      return Err({
        position,
        message,
        path: path.map(pair => "\{pair.0}:\{pair.1}"),
      })
  }
  guard cursor.done() else {
    return Err({
      position: cursor.index + 1,
      message: "Unmatched closing brace",
      path: [],
    })
  }
  Ok(scope)
}
