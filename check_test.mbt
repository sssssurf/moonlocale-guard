///|
fn catalog(message : String) -> String {
  "{\"sample\":" + Json::string(message).stringify() + "}"
}

///|
fn compare(
  source : String,
  target : String,
) -> Array[@moonlocale-guard.Diagnostic] {
  @moonlocale-guard.check(catalog(source), catalog(target))
}

///|
test "lint checks one catalog without introducing comparison diagnostics" {
  assert_eq(@moonlocale-guard.lint("{}").length(), 0)
  assert_eq(
    @moonlocale-guard.lint(catalog("{n,plural,other {#}} {user}")).length(),
    0,
  )
  let source = "{\"z\":\"{bad\",\"valid\":\"{ok}\",\"a\":\"{x, bogus}\"}"
  let rows = @moonlocale-guard.lint(source)
  assert_eq(rows.map(row => (row.diagnostic.key, row.diagnostic.code)), [
    (Some("a"), "invalid_pattern"),
    (Some("z"), "invalid_pattern"),
  ])
  for row in rows {
    assert_eq(row.diagnostic.side, "source")
    assert_true(row.reference_at is None)
    assert_eq(row.diagnostic.reference_position, None)
  }
}

///|
test "lint rejects a duplicate decoded key before reporting ICU errors" {
  let rows = @moonlocale-guard.lint(
    "{\"a\":\"{bad\",\r\n \"\\u0061\":\"ok\"}",
    as_target=true,
  )
  assert_eq(rows.length(), 1)
  assert_eq(rows[0].diagnostic.code, "invalid_catalog")
  assert_eq(rows[0].diagnostic.side, "target")
  assert_eq(rows[0].at.map(at => (at.line, at.column)), Some((2, 2)))
}

///|
test "lint retains original escaped positions and cached paths are independent" {
  let source = "\uFEFF{\r\n\"x\":\"😀\\n{r,select,other {{v, \\u0062ad}}}\"\r\n}"
  let prepared = @moonlocale-guard.PreparedSource::new(source)
  let first = prepared.lint()[0]
  assert_eq(first.diagnostic.path, ["r:other"])
  assert_eq(first.at.map(at => (at.line, at.column)), Some((2, 30)))
  first.diagnostic.path.push("changed")
  assert_eq(prepared.lint()[0].diagnostic.path, ["r:other"])
  assert_true(
    prepared.check_located(source)[0].at == @moonlocale-guard.lint(source)[0].at,
  )
}

///|
test "lazy comparison preserves errors across valid, invalid and repeated targets" {
  let prepared = @moonlocale-guard.PreparedSource::new(
    catalog("{r,select,other {{v}}}"),
  )
  for _ in 0..<2 {
    assert_eq(
      prepared.check(catalog("{r,select,other {}}"))[0].code,
      "missing_argument",
    )
    assert_eq(prepared.check(catalog("{r,select,other {{v}}}")).length(), 0)
    assert_eq(prepared.check(catalog("{bad"))[0].code, "invalid_pattern")
    assert_eq(prepared.lint().length(), 0)
  }
}

///|
test "single and multiple arguments use the same sorted union in both directions" {
  let many = "{z} {c} {b}"
  assert_eq(compare("{a}", many).map(d => d.code), [
    "missing_argument", "extra_argument", "extra_argument", "extra_argument",
  ])
  assert_eq(compare(many, "{c}").map(d => d.reference_position), [
    Some(9),
    Some(1),
  ])
  assert_eq(compare("{z}", "{b}").map(d => d.code), [
    "extra_argument", "missing_argument",
  ])
  assert_eq(compare("{b}", "{z}").map(d => d.code), [
    "missing_argument", "extra_argument",
  ])
}

///|
test "adding kinds before and after a second name preserves the first occurrence" {
  let source = "{x,date} {x,time} {y} {x,date} {x,number}"
  assert_eq(compare(source, "{x,time} {x,number} {y} {x,date}").length(), 0)
  let changed = compare(source, "{y} {x,time} {x,number}")
  assert_eq(changed.length(), 1)
  assert_eq(changed[0].reference_position, Some(1))
}

///|
test "several selectors retain independent branches when reusing a source" {
  let a = "{a,select,other {{x}}}"
  let b = "{b,plural,one {#} other {{y}}}"
  let prepared = @moonlocale-guard.PreparedSource::new(catalog(a + b))
  assert_eq(prepared.check(catalog(b)).map(d => d.code), ["missing_selector"])
  assert_eq(prepared.check(catalog(a + a))[0].code, "invalid_pattern")
  assert_eq(prepared.check(catalog(b + a)).length(), 0)
  assert_eq(compare(a, b + a).map(d => d.code), ["extra_selector"])
}

///|
test "allows reordering, repeated placeholders, different styles and quoted braces" {
  let source = "Hi {name}, you've earned {amount, number, integer}. '{literal}'"
  let target = "{amount, number, :: currency/USD}，你好 {name} {name}。'{isn''t}'"
  assert_eq(compare(source, target).length(), 0)
}

///|
test "finds the variable that disappears in a single nested branch" {
  let source = "{role, select, admin {{n, plural, one {{owner}} other {# items for {owner}}}} other {{owner}}}"
  let target = "{role, select, other {{owner}} admin {{n, plural, other {# items} one {{owner}}}}}"
  let result = compare(source, target)
  assert_eq(result.map(d => d.code), ["missing_argument"])
  assert_eq(result[0].path, ["role:admin", "n:other"])
  assert_eq(result[0].reference_path, result[0].path)
  assert_eq(result[0].message, "Missing argument 'owner'")
}

///|
test "allows locale categories to vary and borrows the source fallback contract" {
  let source = "{n, plural, one {{thing}} other {# {thing}}}"
  let clean = "{n, plural, few {# {thing}} many {# {thing}} other {# {thing}}}"
  let broken = "{n, plural, few {#} many {# {thing}} other {# {thing}}}"
  assert_eq(compare(source, clean).length(), 0)
  let result = compare(source, broken)
  assert_eq(result.map(d => d.code), ["missing_argument"])
  assert_eq(result[0].path, ["n:few"])
  assert_eq(result[0].reference_path, ["n:other"])
}

///|
test "rejects changes to application-defined and exact-match keys" {
  let source = "{role, select, admin {A} other {O}} {n, plural, =0 {None} other {#}}"
  let target = "{role, select, staff {B} other {O}} {n, plural, =-1 {Bad} other {#}}"
  let result = compare(source, target)
  assert_eq(result.map(d => d.path), [
    ["n:=-1"],
    ["n:=0"],
    ["role:admin"],
    ["role:staff"],
  ])
  assert_eq(result.map(d => d.code), [
    "extra_branch", "missing_branch", "missing_branch", "extra_branch",
  ])
}

///|
test "compares formatter types, selector type and offset" {
  let source = "{date, date, short} {count, plural, offset:01 other {#}} {rank, selectordinal, other {#}}"
  let target = "{date, time, short} {count, plural, offset:2 other {#}} {rank, plural, other {#}}"
  assert_eq(compare(source, target).map(d => d.code), [
    "argument_type_changed", "offset_changed", "selector_type_changed",
  ])
  assert_eq(
    compare(
      "{n, plural, offset:000 =-00 {Zero} other {#}}", "{n, plural, =0 {Zero} other {#}}",
    ).length(),
    0,
  )
}

///|
test "branch and selector differences point at the tokens that changed" {
  let findings = compare(
    "{mode, select, ready {} other {}}", "{mode, select, sent {} other {}}",
  )
  assert_eq(findings.map(d => (d.code, d.position, d.reference_position)), [
    ("missing_branch", Some(1), Some(16)),
    ("extra_branch", Some(16), None),
  ])
  let plural = "{n, plural, offset: +01 =0 {} other {#}}"
  let implicit = "{n, plural, =+01 {} other {#}}"
  let changes = compare(plural, implicit)
  assert_eq(changes.map(d => (d.code, d.position, d.reference_position)), [
    ("offset_changed", Some(1), Some(21)),
    ("missing_branch", Some(1), Some(25)),
    ("extra_branch", Some(13), None),
  ])
  let reverse = compare(implicit, plural)
  assert_eq(reverse[0].position, Some(21))
  assert_eq(reverse[0].reference_position, Some(1))
  let kind = compare(plural, "😀{n, selectordinal, other {#}}")[0]
  assert_eq(
    (kind.code, kind.position, kind.reference_position),
    ("selector_type_changed", Some(6), Some(5)),
  )
}

///|
test "escaped branch labels map to raw columns while body errors stay inside the body" {
  let source = "{\"k\":\"😀{s, select, \\u0061 {} other {{x}}}\"}"
  let target = "{\"k\":\"😀{s, select, \\u0062 {} other {ok}}\"}"
  let rows = @moonlocale-guard.PreparedSource::new(source).check_located(target)
  assert_eq(
    rows.map(r => {
      (
        r.diagnostic.code,
        r.at.map(a => a.column),
        r.reference_at.map(a => a.column),
      )
    }),
    [
      ("missing_branch", Some(8), Some(20)),
      ("extra_branch", Some(20), None),
      ("missing_argument", Some(37), Some(37)),
    ],
  )
}

///|
test "distinguishes literal hash from plural number and counts Unicode positions" {
  let source = "{n, plural, other {#}}"
  let target = "{n, plural, other {'#'}}"
  assert_eq(compare(source, target).map(d => d.code), ["missing_plural_number"])
  assert_eq(compare("done", "🙂中 {y}")[0].position, Some(4))
  let nested = "{n, plural, other {{state, select, other {#}}}}"
  let translated = "{n, plural, other {{state, select, other {任意}}}}"
  assert_eq(compare(nested, translated).length(), 0)
}

///|
test "requires other and rejects malformed or ambiguous patterns" {
  let bad = [
    "{n, plural, one {#}}", "{n, select, other {A} other {B}}", "{n, plural, =0 {A} =-0 {B} other {C}}",
    "{n, plural, sometime {X} other {Y}}", "{n, number, }", "{n, choice, 0#zero}",
    "{n", "oops}", "{n, select, other {A}} {n, select, other {B}}", "{n, plural, offset:-1 other {#}}",
    "{person.name}", "{n, select, not-ready {A} other {B}}", "{01}",
  ]
  for message in bad {
    let result = compare("", message)
    assert_eq(result.map(d => (d.side, d.code)), [("target", "invalid_pattern")])
  }
}

///|
test "bounds branch recursion and reports source and target syntax independently" {
  let mut pattern = "{x}"
  for i = 0; i < 33; i = i + 1 {
    pattern = "{n, select, other {" + pattern + "}}"
  }
  let result = compare(pattern, "{oops")
  assert_eq(result.map(d => (d.side, d.code)), [
    ("source", "invalid_pattern"),
    ("target", "invalid_pattern"),
  ])
  assert_eq(result[0].message, "Message nesting exceeds 32 branches")
}

///|
test "accepts catalog BOM and escaped strings and rejects duplicate decoded IDs" {
  let source = "\uFEFF{\"\\u0061\":\"backslash \\\\ and quote \\\"\",\"empty\":\"\"}"
  let target = "{\"empty\":\"\",\"a\":\"译文\"}"
  assert_eq(@moonlocale-guard.check(source, target).length(), 0)
  let result = @moonlocale-guard.check(
    "{\"a\":\"X\",\"\\u0061\":\"Y\"}", target,
  )
  assert_eq(result.map(d => (d.side, d.code, d.position)), [
    ("source", "invalid_catalog", Some(10)),
  ])
}

///|
test "rejects malformed catalog JSON without cascades" {
  for
    bad in [
      "[]", "{\"x\":3}", "{\"x\":{}}", "{\"x\":\"X\",}", "{} trailing", "{\"x\":\"\\q\"}",
      "{\"x\":\"foo\nbar\"}", "{\"x\":\"",
    ] {
    assert_eq(@moonlocale-guard.check(bad, "{}").map(d => d.code), [
      "invalid_catalog",
    ])
  }
  assert_eq(@moonlocale-guard.check("[]", "[]").map(d => d.side), [
    "source", "target",
  ])
}

///|
test "orders message IDs and diagnoses missing and extra messages" {
  let result = @moonlocale-guard.check(
    "{\"z\":\"Z\",\"a\":\"{x}\"}", "{\"q\":\"Q\",\"a\":\"{y}\"}",
  )
  assert_eq(result.map(d => d.key), [Some("a"), Some("a"), Some("q"), Some("z")])
  assert_eq(result.map(d => d.code), [
    "missing_argument", "extra_argument", "extra_message", "missing_message",
  ])
}

///|
test "detects argument movement and tracks used kinds independent of order" {
  let source = "{x} {x, number} {n, select, on {{x}} other {{x}}}"
  let target = "{x, number} {x} {n, select, on {{x}} other {{x, number}}}"
  let result = compare(source, target)
  assert_eq(result.map(d => d.code), ["argument_type_changed"])
  assert_eq(result[0].path, ["n:other"])
}

///|
test "reuses a source between independent checks without changing report order" {
  let source = "{\"b\":\"{person}\",\"a\":\"{n, plural, other {#}}\"}"
  let prepared = @moonlocale-guard.PreparedSource::new(source)
  let broken = "{\"a\":\"{n, plural, other {no count}}\",\"b\":\"没有变量\"}"
  let diagnostics = prepared.check(broken)
  assert_eq(diagnostics.map(d => d.code), [
    "missing_plural_number", "missing_argument",
  ])
  // The caller can mutate a previous report without affecting the cached tree.
  diagnostics[0].path.push("edited")
  assert_eq(prepared.check(broken)[0].path, ["n:other"])
  assert_eq(prepared.check(source).length(), 0)
  assert_eq(prepared.check(broken)[0].path, ["n:other"])
}

///|
test "preserves side and ordering of cached source syntax errors" {
  let source = "{\"a\":\"{broken\",\"b\":\"{x}\"}"
  let prepared = @moonlocale-guard.PreparedSource::new(source)
  let findings = prepared.check("{\"a\":\"{target\",\"b\":\"missing\"}")
  assert_eq(findings.map(d => (d.side, d.code, d.key)), [
    ("source", "invalid_pattern", Some("a")),
    ("target", "invalid_pattern", Some("a")),
    ("target", "missing_argument", Some("b")),
  ])
  assert_eq(prepared.check("[]").map(d => (d.side, d.code)), [
    ("target", "invalid_catalog"),
    ("source", "invalid_pattern"),
  ])
  assert_eq(prepared.check("{}").map(d => d.code), [
    "missing_message", "invalid_pattern", "missing_message",
  ])
}

///|
test "reports pattern errors on the readable side of an invalid catalog" {
  let invalid_catalog = "{"
  let readable = "{\r\n  \"z\":\"{bad\",\r\n  \"ok\":\"{name}\",\r\n  \"a\":\"😀\\n{bad\"\r\n}"
  for
    (source, target, broken, readable_side) in [
      (invalid_catalog, readable, "source", "target"),
      (readable, invalid_catalog, "target", "source"),
    ] {
    let prepared = @moonlocale-guard.PreparedSource::new(source)
    let findings = prepared.check_located(target)
    assert_eq(
      findings.map(row => {
        let d = row.diagnostic
        (d.side, d.code, d.key, row.at.map(at => (at.line, at.column)))
      }),
      [
        (broken, "invalid_catalog", None, Some((1, 2))),
        (readable_side, "invalid_pattern", Some("a"), Some((4, 15))),
        (readable_side, "invalid_pattern", Some("z"), Some((2, 12))),
      ],
    )
    assert_eq(
      prepared.check(target).map(d => d.code),
      findings.map(row => row.diagnostic.code),
    )
  }
}

///|
test "finds original positions across emoji, escapes, BOM and CRLF" {
  let source = "\uFEFF{\r\n  \"welcome\": \"你好 \\uD83D\\uDE42 \\u007bname\\u007d\"\r\n}"
  let target = "{\n  \"welcome\": \"Hi 😀\"\n}"
  let findings = @moonlocale-guard.PreparedSource::new(source).check_located(
    target,
  )
  assert_eq(findings.length(), 1)
  assert_eq(findings[0].diagnostic.code, "missing_argument")
  assert_eq(findings[0].diagnostic.reference_position, Some(6))
  assert_eq(findings[0].at.map(at => (at.line, at.column)), Some((2, 15)))
  assert_eq(
    findings[0].reference_at.map(at => (at.line, at.column)),
    Some((2, 31)),
  )
}

///|
test "maps mixed-width JSON escapes across index checkpoints and at EOF" {
  let mut prefix = ""
  let mut raw_width = 0
  for i in 0..<260 {
    if i is (126 | 127 | 128 | 129 | 254 | 255 | 256 | 257) {
      let source = "{\"x\":\"" + prefix + "\\u007bname}\"}"
      let prepared = @moonlocale-guard.PreparedSource::new(source)
      let d = prepared.check_located("{\"x\":\"ok\"}")[0]
      assert_eq(d.diagnostic.reference_position, Some(i + 1))
      assert_eq(d.reference_at.map(at => at.column), Some(7 + raw_width))
      let incomplete = "{\"x\":\"" + prefix + "{\"}"
      let bad = prepared.check_located(incomplete)[0]
      assert_eq(bad.diagnostic.code, "invalid_pattern")
      assert_eq(bad.at.map(at => at.column), Some(8 + raw_width))
    }
    let (token, width) = match i % 4 {
      0 => ("😀", 1)
      1 => ("\\n", 2)
      2 => ("\\u4E2D", 6)
      _ => ("\\uD83D\\uDE42", 12)
    }
    prefix += token
    raw_width += width
  }
}

///|
test "locates raw syntax failures and reference-only missing keys" {
  let duplicate = "{\"alias\":\"Hi\",\r\"\\u0061lias\":\"again\"}"
  let invalid = @moonlocale-guard.PreparedSource::new(duplicate).check_located(
    "{}",
  )
  assert_eq(invalid[0].diagnostic.code, "invalid_catalog")
  assert_eq(invalid[0].at.map(at => (at.line, at.column)), Some((2, 1)))
  let source = "\uFEFF{\r\n  \"missing\":\"\"\r\n}"
  let missing = @moonlocale-guard.PreparedSource::new(source).check_located(
    "{}",
  )
  assert_eq(missing[0].diagnostic.code, "missing_message")
  assert_true(missing[0].at is None)
  assert_eq(
    missing[0].reference_at.map(at => (at.line, at.column)),
    Some((2, 3)),
  )
}

///|
test "locates invalid JSON string characters in original code-point columns" {
  let prepared = @moonlocale-guard.PreparedSource::new("{}")
  for
    (token, column) in [
      ("\"😀\\q\":\"text\"", 6),
      ("\"id\":\"😀\\q\"", 11),
      ("\"id\":\"😀\\u12Z4\"", 14),
      ("\"id\":\"😀\\uDC00\"", 10),
      ("\"id\":\"😀\\uD800x\"", 10),
      ("\"id\":\"😀\ttext\"", 10),
      ("\"id\":\"😀\ntext\"", 10),
    ] {
    let target = "\uFEFF{\r\n  " + token + "\r\n}"
    let findings = prepared.check_located(target)
    assert_eq(findings.length(), 1)
    assert_eq(findings[0].diagnostic.code, "invalid_catalog")
    assert_eq(findings[0].at.map(at => (at.line, at.column)), Some((2, column)))
  }
  for
    (text, column) in [("{\r  \"id\":\"😀", 10), ("{\r  \"id\":\"😀\\", 11)] {
    let result = prepared.check_located(text)
    assert_eq(result[0].diagnostic.code, "invalid_catalog")
    assert_eq(result[0].at.map(at => (at.line, at.column)), Some((2, column)))
  }
}

///|
test "a nested syntax error records only active branches and the formatter start" {
  let prefix = "{role, select, user {OK} staff {{n, plural, one {OK} other {{name, "
  let source = catalog(prefix + "bogus}}}} other {OK}}")
  let prepared = @moonlocale-guard.PreparedSource::new(source)
  let result = prepared.check_located(catalog("Hi"))
  assert_eq(result.length(), 1)
  let d = result[0].diagnostic
  assert_eq((d.code, d.side), ("invalid_pattern", "source"))
  assert_eq(d.path, ["role:staff", "n:other"])
  assert_eq(d.position, Some(prefix.length() + 1))
  assert_eq(result[0].at.map(at => at.column), Some(prefix.length() + 12))
  d.path.push("edited")
  assert_eq(prepared.check("{")[1].path, ["role:staff", "n:other"])
  let nested = compare("OK", "{渠道, select, 邮件 {{n, plural, =+01 {{bad")
  assert_eq(nested[0].path, ["渠道:邮件", "n:=1"])
  assert_eq(compare("OK", "{x, select, other {ok}}}")[0].path, [])
}

///|
test "truncated JSON strings locate earlier bad escapes and raw controls" {
  for
    (token, column) in [
      ("ab\\q", 11),
      ("a\nb", 9),
      ("\\u12Z", 12),
      ("\\uD800x", 8),
      ("😀\\uD83D\\uDE42\\q", 22),
    ] {
    let result = @moonlocale-guard.PreparedSource::new("{}").check_located(
      "{\"id\":\"" + token,
    )
    assert_eq(result[0].diagnostic.code, "invalid_catalog")
    assert_eq(result[0].at.map(at => (at.line, at.column)), Some((1, column)))
  }
}

///|
test "an incomplete message points to its closing JSON quote" {
  let source = catalog("plain")
  let target = "{\r\n  \"sample\":\"😀\\n{x\"\r\n}"
  let invalid = @moonlocale-guard.PreparedSource::new(source).check_located(
    target,
  )
  assert_eq(invalid[0].diagnostic.code, "invalid_pattern")
  assert_eq(invalid[0].diagnostic.position, Some(5))
  assert_eq(invalid[0].at.map(at => (at.line, at.column)), Some((2, 18)))
}

///|
test "ignores quoted braces and balanced literals inside formatter styles" {
  assert_eq(
    compare(
      "{when, date, yyyy 'at {' HH:mm} {name}", "{name} {when, date, '{'yyyy'}'}",
    ).length(),
    0,
  )
  assert_eq(
    compare("{amount, number, {#}}", "{amount, number, integer}").length(),
    0,
  )
  for bad in ["{when, date, yyyy 'at { HH:mm}", "{amount, number, {#}"] {
    assert_eq(compare("", bad).map(d => d.code), ["invalid_pattern"])
  }
}

///|
test "a formatter contract change points to the changed occurrences" {
  let source = "{when, date} {when, number}"
  let target = "{when, date} {when, time}"
  let findings = compare(source, target)
  assert_eq(findings[0].code, "argument_type_changed")
  assert_eq(findings[0].position, Some(14))
  assert_eq(findings[0].reference_position, Some(14))
}

///|
test "checks multilingual identifiers without folding Unicode spelling" {
  let source = "{客户名} {имя} {𐐀} {café}"
  let target = "{cafe\u0301} {𐐀} {имя} {客户名}"
  assert_eq(compare(source, target).map(d => d.code), [
    "extra_argument", "missing_argument",
  ])
  assert_eq(compare(source, "{café} {𐐀} {имя} {客户名}").length(), 0)
}

///|
test "locates a missing argument under a Unicode select key" {
  let source = "{渠道, select, 邮件 {Email {客户名}} other {Hi {客户名}}}"
  let target = "{渠道, select, 邮件 {邮件已发送} other {你好 {客户名}}}"
  let results = @moonlocale-guard.PreparedSource::new(catalog(source)).check_located(
    catalog(target),
  )
  assert_eq(results.length(), 1)
  assert_eq(results[0].diagnostic.code, "missing_argument")
  assert_eq(results[0].diagnostic.path, ["渠道:邮件"])
  assert_true(results[0].at is Some(_))
  assert_true(results[0].reference_at is Some(_))
}

///|
test "keeps ICU pattern whitespace separate from JSON syntax and literal text" {
  let source = "{\u200E数量\u2028,\u0085plural,\u000Bother\u200F{# {名称}}}"
  let target = "{数量, plural, other {名称 {名称}，共 # 项}}"
  assert_eq(compare(source, target).length(), 0)
  assert_eq(
    @moonlocale-guard.check("{\u0085\"x\":\"ok\"}", "{}").map(d => d.code),
    ["invalid_catalog"],
  )
  assert_eq(
    compare("标识符之外\u202E仍是消息文本", "plain").length(),
    0,
  )
}

///|
test "rejects syntax punctuation and direction controls inside identifiers" {
  let patterns = [
    "{客户—名}", "{客户\u0000名}", "{客户\u202E名}", "{渠道, select, 邮件、短信 {x} other {y}}",
  ]
  for pattern in patterns {
    assert_eq(compare("plain", pattern).map(d => d.code), ["invalid_pattern"])
  }
}

///|
test "normalizes ICU formatter case without folding variables or select keys" {
  let source = "{name, NUMBER} {rank, SelectOrdinal, other {#}} {role, SELECT, Admin {{when, DATE}} other {ok}}"
  let target = "{name, number} {rank, selectordinal, other {#}} {role, select, Admin {{when, date}} other {ok}}"
  assert_eq(compare(source, target).length(), 0)
  let different_key = "{name, number} {rank, selectordinal, other {#}} {role, select, admin {{when, date}} other {ok}}"
  assert_eq(compare(source, different_key).map(d => d.code), [
    "missing_branch", "extra_branch",
  ])
}

///|
test "constrains numeric argument indices without restricting digit-prefixed names" {
  assert_eq(
    compare("{32767} {32768name} {01abc}", "{01abc}{32768name}{32767}").length(),
    0,
  )
  for value in ["{32768}", "{99999999999999999999999}"] {
    let findings = compare("plain", value)
    assert_eq(findings.map(d => d.code), ["invalid_pattern"])
    assert_eq(findings[0].position, Some(1))
  }
}

///|
test "validates ICU offset punctuation and normalizes signed integer selectors" {
  let source = "{n, plural, offset:+1 =+2 {two} =-1 {negative} other {#}}"
  let target = "{n, plural, offset: 01 =2 {two} =-01 {negative} other {#}}"
  assert_eq(compare(source, target).length(), 0)
  for
    wrong in [
      "{n, plural, offset :1 other {#}}", "{n, plural, offset\u200E:1 other {#}}",
    ] {
    assert_eq(compare("plain", wrong).map(d => d.code), ["invalid_pattern"])
  }
  assert_eq(
    compare("plain", "{n, plural, =+1 {a} =01 {b} other {#}} ").map(d => d.code),
    ["invalid_pattern"],
  )
}

///|
test "rejects integer values that could collapse to one floating-point value" {
  let comparable = "{n, plural, offset:9007199254740991 =-9007199254740991 {negative} other {#}}"
  assert_eq(compare(comparable, comparable).length(), 0)
  for
    wrong in [
      "{n, plural, =9007199254740992 {first} =9007199254740993 {second} other {#}}",
      "{n, plural, =-9007199254740992 {negative} other {#}}", "{n, plural, offset:9007199254740992 other {#}}",
    ] {
    let findings = compare("plain", wrong)
    assert_eq(findings.map(d => d.code), ["invalid_pattern"])
    assert_true(
      findings[0].message.has_prefix(
        "Integer exceeds ICU's portable exact range",
      ),
    )
  }
}
