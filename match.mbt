///|
priv struct Hits {
  count : Int32
  first : Int32
}

///|
#derive(ToJson)
priv struct Finding {
  from_line : Int32
  to_line : Int32
  old_hits : Int32
  new_hits : Int32
  line : Int32?
  mut state : String
}

///|
#derive(ToJson)
priv struct Report {
  path : String
  kind : String
  findings : Array[Finding]
}

///|
/// Split only on LF and preserve the distinction between "a" and "a\n".
fn source_lines(text : String) -> Array[String] {
  let parts = text.replace_all(old="\r\n", new="\n").split("\n").collect()
  let result = []
  for i, part in parts {
    if i + 1 < parts.length() {
      result.push(part.to_owned() + "\n")
    } else if !part.is_empty() {
      result.push(part.to_owned())
    }
  }
  result
}

///|
/// KMP counts overlapping occurrences as well as disjoint ones.
fn locate(lines : Array[String], pattern : Array[String]) -> Hits {
  let size = pattern.length()
  if size == 0 || size > lines.length() {
    return { count: 0, first: 0, }
  }
  let prefix = Array::make(size, 0)
  let mut n = 0
  for i = 1; i < size; i = i + 1 {
    while n > 0 && pattern[n] != pattern[i] {
      n = prefix[n - 1]
    }
    if pattern[n] == pattern[i] {
      n += 1
    }
    prefix[i] = n
  }
  n = 0
  let mut count = 0
  let mut first = 0
  for i, line in lines {
    while n > 0 && pattern[n] != line {
      n = prefix[n - 1]
    }
    if pattern[n] == line {
      n += 1
    }
    if n == size {
      if count == 0 {
        first = i + 2 - size
      }
      count += 1
      n = prefix[n - 1]
    }
  }
  { count, first, }
}

///|
fn inspect_hunk(kind : String, h : Hunk, lines : Array[String]?) -> Finding {
  let result = (state, old_hits, new_hits, line) => Finding::{
    from_line: h.from_line,
    to_line: h.to_line,
    old_hits,
    new_hits,
    state,
    line,
  }
  guard lines is Some(file) else {
    let state = match kind {
      "add" => "ready"
      "delete" => "absent"
      _ => "missing"
    }
    return result(state, 0, 0, None)
  }
  if kind != "edit" {
    if kind == "delete" && file == h.before {
      return result("ready", 1, 0, Some(1))
    }
    if kind == "add" && file == h.after {
      return result("present", 0, 1, Some(1))
    }
    return result("conflict", 0, 0, None)
  }
  let old = locate(file, h.before)
  let new = locate(file, h.after)
  if h.before.is_empty() || h.after.is_empty() {
    return result("ambiguous", old.count, new.count, None)
  }
  match (old.count, new.count) {
    (1, 0) => result("ready", 1, 0, Some(old.first))
    (0, 1) => result("present", 0, 1, Some(new.first))
    (0, 0) => result("conflict", 0, 0, None)
    _ => result("ambiguous", old.count, new.count, None)
  }
}

///|
/// Every unique match must fit between the preceding and following matches.
/// Two passes mark both ends of an inversion, even with unmatched hunks between.
fn check_order(hunks : Array[Hunk], found : Array[Finding]) -> Unit {
  let mut right = 0
  for i, f in found {
    if f.line is Some(start) {
      let size = if f.state == "ready" {
        hunks[i].before.length()
      } else {
        hunks[i].after.length()
      }
      if start < right {
        f.state = "ambiguous"
      }
      if start + size > right {
        right = start + size
      }
    }
  }
  let mut left = 2147483647
  for i = found.length() - 1; i >= 0; i = i - 1 {
    let f = found[i]
    if f.line is Some(start) {
      let size = if f.old_hits == 1 {
        hunks[i].before.length()
      } else {
        hunks[i].after.length()
      }
      if start + size > left {
        f.state = "ambiguous"
      }
      if start < left {
        left = start
      }
    }
  }
}

///|
fn evaluate(
  changes : Array[Change],
  files : Map[String, String],
) -> Array[Report] raise InvalidPatch {
  let mut budget = 100000000
  let reports = []
  for change in changes {
    let content = files.get(change.path)
    if content is Some(text) {
      guard !text.contains("\u{0000}") else {
        raise InvalidPatch("Binary file")
      }
      if text.length() > budget / change.hunks.length() {
        raise InvalidPatch(
          "Scan budget exceeded. Split the patch into smaller pieces",
        )
      }
      budget -= text.length() * change.hunks.length()
    }
    let lines = content.map(source_lines)
    let hunks = change.hunks.map(h => inspect_hunk(change.kind, h, lines))
    if change.kind == "edit" {
      check_order(change.hunks, hunks)
    }
    reports.push(Report::{
      path: change.path,
      kind: change.kind,
      findings: hunks,
    })
  }
  reports
}

///|
/// Snapshot is a JSON object from patch-relative paths to UTF-8 text.
/// Omit only files known to be absent. Results contain no source text.
#export_name("audit")
pub fn audit(text : String, snapshot : String) -> String {
  let files : Map[String, String] = @json.from_json(
    @json.parse(snapshot, reject_duplicate_keys=true),
  ) catch {
    _ =>
      return Json::object({ "error": Json::string("Invalid file snapshot") }).stringify()
  }
  let reports = evaluate(parse_patch(text), files) catch {
    InvalidPatch(msg) =>
      return Json::object({ "error": Json::string(msg) }).stringify()
  }
  @json.to_json(reports).stringify()
}
