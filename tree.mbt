///|
/// Zero-based entry indices. -1 denotes a whole-inventory error or no second row.
#derive(ToJson, Debug)
pub struct TreeProblem {
  error : String
  row : Int32
  other : Int32
}

///|
/// The final slash terminates the last segment, even for a file.
/// A literal empty segment cannot be repaired by expanding adjacent globs.
fn invalid_segments(key : String, tree : Bool) -> Bool {
  key.has_prefix("/") ||
  key.contains("//") ||
  (
    tree &&
    (
      key.has_prefix("./") ||
      key.has_prefix("../") ||
      key.contains("/./") ||
      key.contains("/../")
    )
  )
}

///|
/// Validate a single case-sensitive file tree before applying either policy.
/// Directories end in '/' and participate in validation but never in file counts.
pub fn audit_tree(
  before : Array[String],
  after : Array[String],
  entries : Array[String],
) -> Result[Manifest, TreeProblem] {
  if entries.length() > 100000 {
    return Err({ error: "limit", row: -1, other: -1, })
  }
  let mut has_file = false
  let keys = []
  let mut total = 0
  for i, path in entries {
    if path.is_empty() || path.length() > MAX_PATH {
      return Err({ error: "path", row: i, other: -1, })
    }
    total += path.length()
    if total > 20000000 {
      return Err({ error: "limit", row: i, other: -1, })
    }
    let directory = path.has_suffix("/")
    // Terminating both kinds with a slash puts the parent immediately before
    // its subtree. Without it "a.0" can sort between "a" and "a/b".
    let key = if directory { path } else { path + "/" }
    if invalid_segments(key, true) {
      return Err({ error: "path", row: i, other: -1, })
    }
    if directory {
      for c in path {
        if c != '/' && !alphabet.contains_char(c) {
          return Err({ error: "path", row: i, other: -1, })
        }
      }
    } else {
      has_file = true
    }
    keys.push((key, i))
  }
  // String.compare uses length first, which can separate a node and its child.
  keys.sort_by((a, b) => a.0.lexical_compare(b.0))
  for k in 1..<keys.length() {
    let (prefix, row) = keys[k - 1]
    let (key, other) = keys[k]
    if prefix == key && entries[row] == entries[other] {
      return Err({ error: "duplicate", row, other, })
    }
    if prefix == key ||
      (!entries[row].has_suffix("/") && key.has_prefix(prefix)) {
      return Err({ error: "file_directory", row, other, })
    }
  }
  if !has_file {
    return Err({ error: "empty", row: -1, other: -1, })
  }
  audit_entries(before, after, entries, true)
}
