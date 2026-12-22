///|
#derive(ToJson, Debug)
pub struct Manifest {
  added : Array[String]
  removed : Array[String]
  unchanged : Int32
  // Changed files by (old winner + 1, new winner + 1), including defaults.
  changed_counts : Array[Array[Int32]]
  deletion_counts_before : Array[Int32]
  deletion_counts_after : Array[Int32]
}

///|
const MAX_PATH : Int32 = 4096

///|
/// Compare concrete files in input order. Reject unsupported paths instead of
/// omitting them. This is a finite inventory, not a proof of equivalence.
pub fn audit(
  before : Array[String],
  after : Array[String],
  paths : Array[String],
) -> Manifest? {
  match audit_entries(before, after, paths, false) {
    Ok(report) => Some(report)
    Err(_) => None
  }
}

///|
/// Keep original inventory row numbers even when the tree includes directories.
fn audit_entries(
  before : Array[String],
  after : Array[String],
  paths : Array[String],
  tree : Bool,
) -> Result[Manifest, TreeProblem] {
  if before.length() + after.length() > RULE_LIMIT || paths.length() > 100000 {
    return Err({ error: "limit", row: -1, other: -1, })
  }
  guard compile(before + after, tree) is Some(p) else {
    return Err({ error: "invalid", row: -1, other: -1, })
  }
  // A wide suffix can favor reversal for a global search while real
  // files share a rejecting prefix. Retry once in the original order
  // only after a reverse budget failure, never after a validation error.
  let result = scan_entries(p, before.length(), paths, tree)
  if p.reversed && result is Err({ error: "limit", .. }) {
    guard compile(before + after, tree, allow_reverse=false) is Some(forward) else {
      return Err({ error: "invalid", row: -1, other: -1, })
    }
    return scan_entries(forward, before.length(), paths, tree)
  }
  result
}

///|
fn scan_entries(
  p : Program,
  split : Int32,
  paths : Array[String],
  tree : Bool,
) -> Result[Manifest, TreeProblem] {
  let valid = Array::make(128, false)
  for c in alphabet {
    valid[c.to_int()] = true
  }
  valid['/'.to_int()] = true
  // Four 32-bit words per DFA state. Only currently active literals
  // can distinguish two name characters. In particular a directory's
  // literals must not keep splitting the cache after leaving it.
  let masks : Array[Int32] = []
  fn record(active : Array[Int32]) -> Unit {
    let base = masks.length()
    for _ in 0..<4 {
      masks.push(0)
    }
    for pos in active {
      if p.code[pos] is Literal(c) {
        let n = c.to_int()
        let slot = base + (n >> 5)
        masks[slot] = masks[slot] | (1 << (n & 31))
      }
    }
  }
  let left = before_bits(split)
  let start = p.initial()
  // Lazy DFA. Intern immutable position vectors and cache only traversed edges.
  let ids : Map[Array[Int32], Int32] = Map([])
  ids[start] = 0
  let states = [start]
  record(start)
  let edges : Map[Int32, Int32] = Map([])
  let mut stored = start.length()
  let decisions : Map[Int32, (Int32, Int32, Int32, Int32)] = Map([])
  let deletion_counts_before = Array::make(split, 0)
  let deletion_counts_after = Array::make(p.actions.length() - split, 0)
  let added = []
  let removed = []
  let mut unchanged = 0
  let changed_counts = Array::makei(split + 1, _ => {
    Array::make(p.actions.length() - split + 1, 0)
  })
  // In reverse mode a shared traversal prefix is a common path suffix.
  // Index the original strings so invalid UTF-16 cannot change during
  // reversal. Preserve original paths and row order in the report.
  fn unit(path : String, i : Int32) -> Int32 {
    path[if p.reversed { path.length() - 1 - i } else { i }].to_int()
  }
  let prefix_states = Array::make(MAX_PATH + 1, 0)
  let mut previous = ""
  let mut work = 0
  for row, path in paths {
    if tree && path.has_suffix("/") {
      continue
    }
    if path.is_empty() ||
      path.length() > MAX_PATH ||
      path.has_prefix("/") ||
      path.has_suffix("/") ||
      path.contains("//") {
      return Err({ error: "path", row, other: -1, })
    }
    // Charge the original character budget even when a prefix is cached.
    work += path.length()
    if work > 20000000 {
      return Err({ error: "limit", row, other: -1, })
    }
    let mut shared = 0
    while shared < previous.length() &&
          shared < path.length() &&
          unit(previous, shared) == unit(path, shared) {
      shared += 1
    }
    let mut state = prefix_states[shared]
    for i in shared..<path.length() {
      let ascii = unit(path, i)
      if ascii >= valid.length() || !valid[ascii] {
        return Err({ error: "path", row, other: -1, })
      }
      if states[state].is_empty() {
        prefix_states[i + 1] = state
        continue
      }
      // ASCII codes fit in seven bits. At most 200001 states are interned.
      // Class zero is never a path character. A slash always gets its
      // own class because neither '?' nor '*' can cross it.
      let literal = masks[state * 4 + (ascii >> 5)] & (1 << (ascii & 31))
      let symbol = if literal != 0 || ascii == '/'.to_int() { ascii } else { 0 }
      let key = state * 128 + symbol
      if edges.get(key) is Some(next) {
        state = next
        prefix_states[i + 1] = state
        continue
      }
      work += states[state].length()
      if work > 20000000 || edges.length() >= 200000 {
        return Err({ error: "limit", row, other: -1, })
      }
      let next = p.step(states[state], ascii.to_char().unwrap())
      if ids.get(next) is Some(id) {
        state = id
      } else {
        stored += next.length()
        if stored > 1500000 {
          return Err({ error: "limit", row, other: -1, })
        }
        state = states.length()
        states.push(next)
        record(next)
        ids[next] = state
      }
      edges[key] = state
      prefix_states[i + 1] = state
    }
    previous = path
    let (a, b, alt_a, alt_b) = match decisions.get(state) {
      Some(ids) => ids
      None => {
        let ids = winners(p.matches(states[state]), left)
        decisions[state] = ids
        ids
      }
    }
    let left = p.includes(a)
    let right = p.includes(b)
    if a >= 0 && left != p.includes(alt_a) {
      deletion_counts_before[a] += 1
    }
    if b >= 0 && right != p.includes(alt_b) {
      deletion_counts_after[b - split] += 1
    }
    if left == right {
      unchanged += 1
    } else {
      changed_counts[a + 1][after_index(b, split) + 1] += 1
      if left {
        removed.push(path)
      } else {
        added.push(path)
      }
    }
  }
  Ok({
    added,
    removed,
    unchanged,
    changed_counts,
    deletion_counts_before,
    deletion_counts_after,
  })
}
