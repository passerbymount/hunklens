///|
test "Git headers, filenames with spaces and hunk function names" {
  let patch =
    #|diff --git a/a b b/a b
    #|index 8695e87..aba2236 100644
    #|--- a/a b
    #|+++ b/a b
    #|@@ -2,2 +2,2 @@ main
    #| -- context
    #|--- old
    #|+++ new
  let changes = parse_patch(patch)
  assert_eq(changes.length(), 1)
  assert_eq(changes[0].path, "a b")
  assert_eq(changes[0].kind, "edit")
  let h = changes[0].hunks[0]
  assert_eq(h.before, ["-- context\n", "-- old\n"])
  assert_eq(h.after, ["-- context\n", "++ new\n"])
}

///|
test "line endings and implicit counts" {
  let patch = "--- a/x\r\n+++ b/x\r\n@@ -1 +1 @@\r\n-a\r\n\\ No newline at end of file\r\n+b\r\n"
  let h = parse_patch(patch)[0].hunks[0]
  assert_eq(h.before, ["a"])
  assert_eq(h.after, ["b\n"])
}

///|
test "reject unsafe names on either side" {
  for
    path in [
      "", "../x", "x/./z", "x//z", "/x", "x\\y", ".GiT/config", "C:/x", "x\u{0000}y",
    ] {
    let result = paths("--- a/\{path}\n+++ b/\{path}\n@@ -1 +1 @@\n-x\n+y\n")
    assert_true(result.contains("error"))
  }
}

///|
test "truncation, surplus rows, duplicate files and unsupported formats" {
  let file = "--- a/x\n+++ b/x\n"
  let good = file + "@@ -1 +1 @@\n-x\n+y\n"
  for
    patch in [
      "",
      file,
      file + "@@ -1,2 +1 @@\n-x\n+y\n",
      good + "+extra\n",
      file + "@@ -0 +1 @@\n-x\n+y\n",
      good + good,
      "diff --git a/x b/x\nindex aaa..bbb 120000\n" + good,
      "diff --git a/x b/x\nGIT binary patch\n",
      "--- a/x\n+++ b/y\n@@ -1 +1 @@\n-x\n+y",
      "--- /dev/null\n+++ b/y\n@@ -1 +1 @@\n-x\n+y",
    ] {
    assert_true(paths(patch).contains("error"))
  }
}
