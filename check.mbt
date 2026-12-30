///|
/// A catalog or message diagnostic. Positions are 1-based Unicode code-point
/// offsets within the file text (`catalog`) or decoded message (`message`).
#derive(ToJson)
pub(all) struct Diagnostic {
  code : String
  side : String
  location : String
  key : String?
  path : Array[String]
  position : Int32?
  reference_path : Array[String]
  reference_position : Int32?
  message : String
}

///|
fn[V] sorted_keys(entries : Map[String, V]) -> Array[String] {
  let keys = entries.keys().to_array()
  keys.sort_by(String::lexical_compare)
  keys
}

///|
fn[A, B] union_keys(
  left : Map[String, A],
  right : Map[String, B],
) -> Array[String] {
  let keys = left.keys().to_array()
  for key in right.keys() {
    if !left.contains(key) {
      keys.push(key)
    }
  }
  keys.sort_by(String::lexical_compare)
  keys
}

///|
fn[V] scope_keys(left : Bindings[V], right : Bindings[V]) -> Array[String] {
  match (left, right) {
    (Empty, other) | (other, Empty) => other.sorted_names()
    (Multiple(a), Multiple(b)) => union_keys(a, b)
    (Single(a, _), Single(b, _)) =>
      if a == b {
        [a]
      } else if a.lexical_compare(b) < 0 {
        [a, b]
      } else {
        [b, a]
      }
    (Single(key, _), Multiple(entries)) | (Multiple(entries), Single(key, _)) => {
      let keys = entries.keys().to_array()
      if !entries.contains(key) {
        keys.push(key)
      }
      keys.sort_by(String::lexical_compare)
      keys
    }
  }
}

///|
priv struct Comparison {
  key : String
  diagnostics : Array[Diagnostic]
}

///|
fn Comparison::emit(
  self : Comparison,
  code : String,
  message : String,
  path : Array[String],
  position : Int32,
  reference_path : Array[String],
  reference_position : Int32?,
) -> Unit {
  self.diagnostics.push({
    code,
    side: "target",
    location: "message",
    key: Some(self.key),
    path,
    position: Some(position),
    reference_path,
    reference_position,
    message,
  })
}

///|
fn Comparison::compare_scope(
  self : Comparison,
  source : Scope,
  target : Scope,
  reference_path : Array[String],
  path : Array[String],
) -> Unit {
  for name in scope_keys(source.arguments, target.arguments) {
    match (source.arguments.get(name), target.arguments.get(name)) {
      (Some(expected), None) => {
        let kind = expected.sorted_names()[0]
        self.emit(
          "missing_argument",
          "Missing argument '\{name}'",
          path,
          target.position,
          reference_path,
          expected.get(kind),
        )
      }
      (None, Some(actual)) => {
        let kind = actual.sorted_names()[0]
        self.emit(
          "extra_argument",
          "Unexpected argument '\{name}'",
          path,
          actual.get(kind).unwrap(),
          [],
          None,
        )
      }
      (Some(expected), Some(actual)) => {
        let expected_kinds = expected.sorted_names()
        let actual_kinds = actual.sorted_names()
        if expected_kinds != actual_kinds {
          let before = expected_kinds.join(", ")
          let after = actual_kinds.join(", ")
          let changed_from = expected_kinds
            .iter()
            .find_first(kind => actual.get(kind) is None)
            .unwrap_or(expected_kinds[0])
          let changed_to = actual_kinds
            .iter()
            .find_first(kind => expected.get(kind) is None)
            .unwrap_or(actual_kinds[0])
          self.emit(
            "argument_type_changed",
            "Argument '\{name}' uses [\{after}], expected [\{before}]",
            path,
            actual.get(changed_to).unwrap(),
            reference_path,
            expected.get(changed_from),
          )
        }
      }
      (None, None) => ()
    }
  }
  match (source.number, target.number) {
    (Some(position), None) =>
      self.emit(
        "missing_plural_number",
        "Missing plural number placeholder '#'",
        path,
        target.position,
        reference_path,
        Some(position),
      )
    (None, Some(position)) =>
      self.emit(
        "extra_plural_number",
        "Unexpected plural number placeholder '#'",
        path,
        position,
        [],
        None,
      )
    _ => ()
  }
  for name in scope_keys(source.selectors, target.selectors) {
    match (source.selectors.get(name), target.selectors.get(name)) {
      (Some(expected), None) =>
        self.emit(
          "missing_selector",
          "Missing selector '\{name}'",
          path,
          target.position,
          reference_path,
          Some(expected.position),
        )
      (None, Some(actual)) =>
        self.emit(
          "extra_selector",
          "Unexpected selector '\{name}'",
          path,
          actual.position,
          [],
          None,
        )
      (Some(expected), Some(actual)) =>
        self.compare_selector(name, expected, actual, reference_path, path)
      (None, None) => ()
    }
  }
}

///|
fn Comparison::compare_selector(
  self : Comparison,
  name : String,
  source : Selector,
  target : Selector,
  reference_path : Array[String],
  path : Array[String],
) -> Unit {
  if source.kind != target.kind {
    self.emit(
      "selector_type_changed",
      "Selector '\{name}' uses \{target.kind}, expected \{source.kind}",
      path,
      target.kind_position,
      reference_path,
      Some(source.kind_position),
    )
    return
  }
  if target.offset != source.offset {
    self.emit(
      "offset_changed",
      "Selector '\{name}' uses offset \{target.offset}, expected \{source.offset}",
      path,
      target.offset_position,
      reference_path,
      Some(source.offset_position),
    )
  }
  for branch in union_keys(source.branches, target.branches) {
    let label = "\{name}:\{branch}"
    let target_path = [..path, label]
    let source_path = [..reference_path, label]
    let fixed = source.kind == "select" || branch.has_prefix("=")
    match (source.branches.get(branch), target.branches.get(branch)) {
      (Some(expected), Some(actual)) =>
        self.compare_scope(expected.body, actual.body, source_path, target_path)
      (Some(expected), None) if fixed =>
        self.emit(
          "missing_branch",
          "Missing branch '\{branch}' of '\{name}'",
          target_path,
          target.position,
          source_path,
          Some(expected.position),
        )
      (None, Some(actual)) if fixed =>
        self.emit(
          "extra_branch",
          "Unexpected branch '\{branch}' of '\{name}'",
          target_path,
          actual.position,
          [],
          None,
        )
      (None, Some(actual)) =>
        self.compare_scope(
          source.branches["other"].body,
          actual.body,
          [..reference_path, "\{name}:other"],
          target_path,
        )
      _ => ()
    }
  }
}

///|
fn input_diagnostic(
  side : String,
  key : String?,
  position : Int32,
  message : String,
  path~ : Array[String] = [],
) -> Diagnostic {
  let (location, code) = if key is None {
    ("catalog", "invalid_catalog")
  } else {
    ("message", "invalid_pattern")
  }
  {
    code,
    side,
    location,
    key,
    path,
    position: Some(position),
    reference_path: [],
    reference_position: None,
    message,
  }
}

///|
fn read_catalog(
  catalog : Result[Map[String, CatalogEntry], InputProblem],
  side : String,
  diagnostics : Array[Diagnostic],
) -> Map[String, CatalogEntry]? {
  match catalog {
    Ok(entries) => Some(entries)
    Err(InputProblem(position, message)) => {
      diagnostics.push(input_diagnostic(side, None, position, message))
      None
    }
  }
}

///|
fn Comparison::read_pattern(
  self : Comparison,
  entry : CatalogEntry?,
  side : String,
) -> Scope? {
  guard entry is Some(entry) else { return None }
  match entry.pattern.read() {
    Ok(scope) => Some(scope)
    Err(problem) => {
      self.diagnostics.push(
        input_diagnostic(
          side,
          Some(self.key),
          problem.position,
          problem.message,
          path=problem.path.copy(),
        ),
      )
      None
    }
  }
}

///|
fn report_pattern_errors(
  entries : Map[String, CatalogEntry],
  side : String,
  diagnostics : Array[Diagnostic],
) -> Unit {
  for key in sorted_keys(entries) {
    let comparison : Comparison = { key, diagnostics, }
    ignore(comparison.read_pattern(entries.get(key), side))
  }
}

///|
fn CatalogInput::lint(
  self : CatalogInput,
  side : String,
) -> Array[LocatedDiagnostic] {
  let errors = []
  if read_catalog(self.catalog, side, errors) is Some(entries) {
    report_pattern_errors(entries, side, errors)
  }
  errors.map(diagnostic => {
    let at = self.locate(
      diagnostic.position,
      diagnostic.location,
      diagnostic.key,
    )
    { diagnostic, at, reference_at: None, }
  })
}

///|
/// Check JSON and ICU syntax without comparing against another catalog.
/// Use as_target=true when the input is the readable target of a failed pair.
pub fn lint(
  text : String,
  as_target~ : Bool = false,
) -> Array[LocatedDiagnostic] {
  CatalogInput::parse(text).lint(if as_target { "target" } else { "source" })
}

///|
/// A parsed source catalog that can be compared against multiple translations.
struct PreparedSource {
  source : CatalogInput
}

///|
/// Parse the source catalog and its ICU message patterns once. Source input
/// errors are retained and surfaced by each comparison.
pub fn PreparedSource::new(source : String) -> PreparedSource {
  { source: CatalogInput::parse(source, prepare=true), }
}

///|
/// Return source syntax errors without reparsing or requiring a target.
pub fn PreparedSource::lint(self : PreparedSource) -> Array[LocatedDiagnostic] {
  self.source.lint("source")
}

///|
/// Compare a target catalog against the prepared source. Diagnostics are emitted
/// deterministically by message ID and grouped by selector branch.
pub fn PreparedSource::check(
  self : PreparedSource,
  target : String,
) -> Array[Diagnostic] {
  compare_catalogs(self.source, CatalogInput::parse(target))
}

///|
/// Compare a target and look up positions in the original JSON files.
pub fn PreparedSource::check_located(
  self : PreparedSource,
  target : String,
) -> Array[LocatedDiagnostic] {
  let target = CatalogInput::parse(target)
  compare_catalogs(self.source, target).map(diagnostic => {
    let input = if diagnostic.side == "source" { self.source } else { target }
    let at = input.locate(
      diagnostic.position,
      diagnostic.location,
      diagnostic.key,
    )
    let reference_at = self.source.locate(
      diagnostic.reference_position,
      diagnostic.location,
      diagnostic.key,
    )
    { diagnostic, at, reference_at, }
  })
}

///|
fn compare_catalogs(
  source : CatalogInput,
  target : CatalogInput,
) -> Array[Diagnostic] {
  let diagnostics : Array[Diagnostic] = []
  let source = read_catalog(source.catalog, "source", diagnostics)
  let target = read_catalog(target.catalog, "target", diagnostics)
  guard (source, target) is (Some(source), Some(target)) else {
    if source is Some(entries) {
      report_pattern_errors(entries, "source", diagnostics)
    }
    if target is Some(entries) {
      report_pattern_errors(entries, "target", diagnostics)
    }
    return diagnostics
  }
  for key in union_keys(source, target) {
    let comparison : Comparison = { key, diagnostics, }
    let source_entry = source.get(key)
    let target_entry = target.get(key)
    match (source_entry, target_entry) {
      (Some(entry), None) =>
        diagnostics.push({
          code: "missing_message",
          side: "target",
          location: "catalog",
          key: Some(key),
          path: [],
          position: None,
          reference_path: [],
          reference_position: Some(entry.position),
          message: "Missing message ID",
        })
      (None, Some(entry)) =>
        diagnostics.push({
          code: "extra_message",
          side: "target",
          location: "catalog",
          key: Some(key),
          path: [],
          position: Some(entry.position),
          reference_path: [],
          reference_position: None,
          message: "Unexpected message ID",
        })
      _ => ()
    }
    let expected = comparison.read_pattern(source_entry, "source")
    let actual = comparison.read_pattern(target_entry, "target")
    if (expected, actual) is (Some(expected), Some(actual)) {
      comparison.compare_scope(expected, actual, [], [])
    }
  }
  diagnostics
}

///|
/// Compare a source and target catalog in one call.
pub fn check(source : String, target : String) -> Array[Diagnostic] {
  PreparedSource::new(source).check(target)
}
