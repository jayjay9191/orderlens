///|
#derive(ToJson, Debug)
pub struct IgnoreDiff {
  added : Array[String]
  removed : Array[String]
  unchanged : Int32
}

///|
priv struct IgnoreProgram {
  program : Program
  files : RuleMask
}

///|
/// Compile a case-sensitive root .gitignore subset. Adjacent alternatives
/// share the same action so the last matching bit is the last Git rule.
fn ignore_program(
  lines : Array[String],
  side : String,
) -> Result[IgnoreProgram, TreeProblem] {
  let rows = []
  let mut files = empty_mask
  for index, line in lines {
    if line.is_empty() || line.has_prefix("#") {
      continue
    }
    let problem : TreeProblem = { error: side, row: index, other: -1, }
    let keep = line.has_prefix("!")
    let start = if keep { 1 } else { 0 }
    let directory = line.has_suffix("/")
    let end = line.length() - (if directory { 1 } else { 0 })
    if start >= end {
      return Err(problem)
    }
    let rooted = line[start:end].has_prefix("/")
    let lo = start + (if rooted { 1 } else { 0 })
    if lo >= end {
      return Err(problem)
    }
    let pattern = line[lo:end].to_owned()
    if invalid_segments(pattern + "/", true) || pattern.length() > 128 {
      return Err(problem)
    }
    for c in pattern {
      if c != '/' && c != '*' && c != '?' && !alphabet.contains_char(c) {
        return Err(problem)
      }
    }
    let variants = [pattern]
    if pattern.has_prefix("**/") {
      variants.push(pattern[3:].to_owned())
    } else if pattern.contains("/**/") {
      variants.push(pattern.replace(old="/**/", new="/"))
    } else if !rooted && !pattern.contains("/") && pattern != "**" {
      variants.push("**/" + pattern)
    }
    // Only whole-segment globstars, at most one optional directory span.
    let tail = if pattern.has_suffix("/**") {
      pattern[:pattern.length() - 3].to_owned()
    } else {
      pattern
    }
    if tail != "**" && tail.contains("**") {
      let parts = tail.split("**").to_array()
      if parts.length() != 2 ||
        (!parts[0].is_empty() && !parts[0].has_suffix("/")) ||
        !parts[1].has_prefix("/") {
        return Err(problem)
      }
    }
    for v in variants {
      if rows.length() >= RULE_LIMIT || v.length() > 128 {
        return Err(problem)
      }
      if !directory {
        files = files | rule_bit(rows.length())
      }
      rows.push((if keep { "+" } else { "-" }) + v)
    }
  }
  guard compile(rows, true, allow_reverse=false) is Some(program) else {
    return Err({ error: side, row: -1, other: -1, })
  }
  Ok({ program, files, })
}

///|
/// Decide each ancestor first. Git does not descend into excluded directories,
/// even when a later rule would explicitly keep a child.
fn IgnoreProgram::visible(
  self : IgnoreProgram,
  path : String,
  remaining : Ref[Int32],
) -> Bool? {
  let p = self.program
  let mut active = p.initial()
  for c in path {
    remaining.val -= active.length() + 1
    if remaining.val < 0 {
      return None
    }
    if c == '/' {
      let hits = p.matches(active)
      if hits != empty_mask && !p.actions[hits.last()] {
        return Some(false)
      }
    }
    active = p.step(active, c)
    if active.is_empty() {
      return Some(true)
    }
  }
  let hits = p.matches(active) & self.files
  Some(hits == empty_mask || p.actions[hits.last()])
}

///|
/// Compare visibility on a concrete untracked inventory, not language equality.
pub fn audit_gitignore(
  before : Array[String],
  after : Array[String],
  paths : Array[String],
) -> Result[IgnoreDiff, TreeProblem] {
  if audit_tree([], [], paths) is Err(e) {
    return Err(e)
  }
  let old = match ignore_program(before, "before") {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let newer = match ignore_program(after, "after") {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let added = []
  let removed = []
  let mut unchanged = 0
  let remaining = Ref(20000000)
  for row, path in paths {
    if path.has_suffix("/") {
      continue
    }
    let problem : TreeProblem = { error: "limit", row, other: -1, }
    guard old.visible(path, remaining) is Some(a) else { return Err(problem) }
    guard newer.visible(path, remaining) is Some(b) else { return Err(problem) }
    if a == b {
      unchanged += 1
    } else if b {
      added.push(path)
    } else {
      removed.push(path)
    }
  }
  Ok({ added, removed, unchanged, })
}
