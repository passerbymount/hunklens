///|
/// A hunk retains the line terminators from both sides of a unified diff.
priv struct Hunk {
  from_line : Int32
  to_line : Int32
  before : Array[String]
  after : Array[String]
}

///|
priv struct Change {
  path : String
  kind : String
  hunks : Array[Hunk]
}

///|
priv suberror InvalidPatch {
  InvalidPatch(String)
}

///|
fn decimal(s : StringView) -> Int32 raise InvalidPatch {
  guard !s.is_empty() else { raise InvalidPatch("Empty hunk number") }
  let mut n = 0
  for c in s {
    guard c >= '0' && c <= '9' && n <= 99999999 else {
      raise InvalidPatch("Invalid or oversized hunk number")
    }
    n = n * 10 + c.to_int() - 48
  }
  n
}

///|
fn parse_range(
  s : StringView,
  sign : StringView,
) -> (Int32, Int32) raise InvalidPatch {
  guard s.strip_prefix(sign) is Some(value) else {
    raise InvalidPatch("Invalid hunk range")
  }
  let (start, count) = match value.split_once(",") {
    Some((left, right)) => (decimal(left), decimal(right))
    None => (decimal(value), 1)
  }
  guard start > 0 || count == 0 else { raise InvalidPatch("Invalid line zero") }
  (start, count)
}

///|
fn file_name(line : String, prefix : StringView) -> String raise InvalidPatch {
  guard line.strip_prefix(prefix) is Some(name) else {
    raise InvalidPatch("Expected paired --- and +++ lines")
  }
  let name = match name.split_once("\t") {
    Some((path, _)) => path
    None => name
  }
  if name == "/dev/null" {
    return ""
  }
  let path = match
    name.strip_prefix(if prefix == "--- " { "a/" } else { "b/" }) {
    Some(rest) => rest
    None => name
  }
  for ch in path {
    guard ch.to_int() >= 32 &&
      ch.to_int() != 127 &&
      ch != '\\' &&
      ch != '"' &&
      ch != ':' else {
      raise InvalidPatch(
        "Unsupported path. Use git -c core.quotePath=false diff for UTF-8 names",
      )
    }
  }
  for part in path.split("/") {
    guard !part.is_empty() &&
      part != "." &&
      part != ".." &&
      part.to_lower() != ".git" else {
      raise InvalidPatch("Unsafe or empty path")
    }
  }
  path.to_owned()
}

///|
fn read_hunk(
  lines : Array[String],
  start : Int32,
) -> (Hunk, Int32) raise InvalidPatch {
  let fail = InvalidPatch("Malformed hunk at patch line \{start + 1}")
  guard lines[start].strip_prefix("@@ ") is Some(header) else { raise fail }
  guard header.split_once(" @@") is Some((ranges, _)) else { raise fail }
  guard ranges.split_once(" ") is Some((minus, plus)) else { raise fail }
  let (from_line, old_count) = parse_range(minus, "-")
  let (to_line, new_count) = parse_range(plus, "+")
  let before = []
  let after = []
  let mut i = start + 1
  let mut changed = false
  while before.length() < old_count || after.length() < new_count {
    guard i < lines.length() else { raise fail }
    let row = lines[i]
    guard row.has_prefix(" ") || row.has_prefix("+") || row.has_prefix("-") else {
      raise fail
    }
    i += 1
    let no_lf = i < lines.length() && lines[i] == "\\ No newline at end of file"
    if no_lf {
      i += 1
    }
    let value = row[1:].to_owned() + (if no_lf { "" } else { "\n" })
    if !row.has_prefix("+") {
      before.push(value)
    }
    if !row.has_prefix("-") {
      after.push(value)
    }
    if !row.has_prefix(" ") {
      changed = true
    }
  }
  guard changed && before.length() == old_count && after.length() == new_count else {
    raise fail
  }
  ({ from_line, to_line, before, after, }, i)
}

///|
fn parse_patch(text : String) -> Array[Change] raise InvalidPatch {
  guard !text.contains("\u{0000}") else { raise InvalidPatch("Binary input") }
  let lines = text
    .replace_all(old="\r\n", new="\n")
    .split("\n")
    .map(s => s.to_owned())
    .collect()
  let changes = []
  let seen : Map[String, Bool] = Map([])
  let mut i = 0
  let mut pending = false
  while i < lines.length() {
    let line = lines[i]
    if line.has_prefix("diff --git ") {
      guard !pending else {
        raise InvalidPatch("Missing text hunks before line \{i + 1}")
      }
      pending = true
      i += 1
      continue
    }
    if pending &&
      line.has_prefix("index ") &&
      (line.has_suffix(" 120000") || line.has_suffix(" 160000")) {
      raise InvalidPatch("Symlinks and submodules are unsupported")
    }
    if line.is_empty() ||
      (
        pending &&
        (
          line.has_prefix("index ") ||
          line.has_prefix("new file mode 100") ||
          line.has_prefix("deleted file mode 100")
        )
      ) {
      i += 1
      continue
    }
    guard line.has_prefix("--- ") && i + 1 < lines.length() else {
      raise InvalidPatch(
        "Unsupported patch metadata or extra lines at patch line \{i + 1}",
      )
    }
    let src = file_name(line, "--- ")
    let dst = file_name(lines[i + 1], "+++ ")
    guard src != "" || dst != "" else {
      raise InvalidPatch("Both paths are /dev/null")
    }
    let kind = if src == "" {
      "add"
    } else if dst == "" {
      "delete"
    } else {
      "edit"
    }
    guard kind != "edit" || src == dst else {
      raise InvalidPatch("Renames are unsupported")
    }
    let path = if src == "" { dst } else { src }
    guard !seen.contains(path) else {
      raise InvalidPatch("Repeated path in patch")
    }
    seen[path] = true
    pending = false
    i += 2
    let hunks : Array[Hunk] = []
    while i < lines.length() && lines[i].has_prefix("@@ ") {
      let (h, next) = read_hunk(lines, i)
      if (
          kind == "add" &&
          (h.from_line != 0 || h.to_line != 1 || !h.before.is_empty())
        ) ||
        (
          kind == "delete" &&
          (h.to_line != 0 || h.from_line != 1 || !h.after.is_empty())
        ) {
        raise InvalidPatch("Invalid file creation or deletion")
      }
      hunks.push(h)
      i = next
    }
    guard !hunks.is_empty() && (kind == "edit" || hunks.length() == 1) else {
      raise InvalidPatch("Expected text hunks for \{path}")
    }
    changes.push({ path, kind, hunks, })
  }
  guard !pending && !changes.is_empty() else {
    raise InvalidPatch("No complete text patch")
  }
  changes
}

///|
/// List only the files explicitly named in a validated patch.
#export_name("paths")
pub fn paths(text : String) -> String {
  let changes = parse_patch(text) catch {
    InvalidPatch(msg) =>
      return Json::object({ "error": Json::string(msg) }).stringify()
  }
  @json.to_json(changes.map(c => c.path)).stringify()
}
