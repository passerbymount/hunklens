///|
let edits =
  #|--- a/log
  #|+++ b/log
  #|@@ -1 +1 @@
  #|-old
  #|+new
  #|@@ -8 +8 @@
  #|-first
  #|+last

///|
test "report a shifted and partially applied edit" {
  let file = "preamble\r\nnew\r\nextra\r\nfirst\r\n"
  let findings = evaluate(parse_patch(edits), { "log": file })[0].findings
  assert_eq(findings.map(f => f.state), ["present", "ready"])
  assert_eq(findings.map(f => f.line), [Some(2), Some(4)])
  assert_eq(findings[1].from_line, 8)
}

///|
test "both versions or repeated lines provide no unique target" {
  let findings = evaluate(parse_patch(edits), {
      "log": "old\nnew\nfirst\nfirst\n",
    })[0].findings
  assert_eq(findings.map(f => f.state), ["ambiguous", "ambiguous"])
  assert_eq(findings[0].new_hits, 1)
  assert_eq(findings[1].old_hits, 2)
}

///|
test "KMP finds overlaps and falls back after a partial match" {
  let h = locate(["a", "a", "a", "a"], ["a", "a"])
  assert_eq((h.count, h.first), (3, 1))
  let z = locate(["b", "a", "b", "a", "b", "a", "c"], ["a", "b", "a", "c"])
  assert_eq((z.count, z.first), (1, 4))
}

///|
test "flag both sides when hunks are out of order" {
  let findings = evaluate(parse_patch(edits), { "log": "first\nnew\n" })[0].findings
  assert_eq(findings.map(f => f.state), ["ambiguous", "ambiguous"])
}

///|
test "overlapping unique matches" {
  let patch = "--- a/log\n+++ b/log\n@@ -1,2 +1 @@\n-A\n-B\n+X\n@@ -6,2 +5 @@\n-B\n-C\n+Y\n"
  let findings = evaluate(parse_patch(patch), { "log": "A\nB\nC\n" })[0].findings
  assert_eq(findings.map(f => f.state), ["ambiguous", "ambiguous"])
}

///|
test "unanchored insertion and deletion" {
  let patch = "--- a/log\n+++ b/log\n@@ -1,0 +2 @@\n+A\n@@ -3 +3,0 @@\n-B\n"
  let findings = evaluate(parse_patch(patch), { "log": "A\nB\n" })[0].findings
  assert_eq(findings.map(f => f.state), ["ambiguous", "ambiguous"])
}

///|
test "new and deleted files require whole-file equality" {
  let patch = "--- /dev/null\n+++ b/a\n@@ -0,0 +1 @@\n+x\n--- a/b\n+++ /dev/null\n@@ -1 +0,0 @@\n-y\n"
  let changes = parse_patch(patch)
  let states = (files : Map[String, String]) => {
    let r = evaluate(changes, files) catch { _ => return [] }
    r.map(f => f.findings[0].state)
  }
  assert_eq(states(Map([])), ["ready", "absent"])
  assert_eq(states({ "a": "x\n", "b": "y\n" }), ["present", "ready"])
  assert_eq(states({ "a": "x\nextra\n", "b": "prefix\ny\n" }), [
    "conflict", "conflict",
  ])
}

///|
test "missing and unmatched are distinct" {
  let changes = parse_patch(edits)
  assert_eq(evaluate(changes, Map([]))[0].findings[0].state, "missing")
  assert_eq(
    evaluate(changes, { "log": "old" })[0].findings[0].state,
    "conflict",
  )
  assert_eq(source_lines(""), [])
  assert_eq(source_lines("\n\n"), ["\n", "\n"])
}

///|
test "reject invalid, repeated and non-string snapshot values" {
  for
    files in [
      "{", "[]", "{\"log\":false}", "{\"log\":\"a\",\"log\":\"b\"}", "{\"log\":\"\\u0000\"}",
    ] {
    assert_true(audit(edits, files).contains("error"))
  }
}
