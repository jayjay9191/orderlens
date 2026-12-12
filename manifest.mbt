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
  if before.length() + after.length() > 64 || paths.length() > 100000 {
    return None
  }
  guard compile(before + after) is Some(p) else { return None }
  let left = before_bits(before.length())
  let start = p.initial()
  // Lazy DFA. Intern immutable position vectors and cache only traversed edges.
  let ids : Map[Array[Int32], Int32] = Map([])
  ids[start] = 0
  let states = [start]
  let edges : Map[Int32, Int32] = Map([])
  let mut stored = start.length()
  let decisions : Map[Int32, (Int32, Int32, Int32, Int32)] = Map([])
  let deletion_counts_before = Array::make(before.length(), 0)
  let deletion_counts_after = Array::make(after.length(), 0)
  let added = []
  let removed = []
  let mut unchanged = 0
  let changed_counts = Array::makei(before.length() + 1, _ => {
    Array::make(after.length() + 1, 0)
  })
  // The last validated path is ASCII. Reuse its DFA state at each shared
  // prefix without sorting, so duplicates and input order are preserved.
  let prefix_states = Array::make(MAX_PATH + 1, 0)
  let mut previous = ""
  let mut work = 0
  for path in paths {
    if path.is_empty() ||
      path.length() > MAX_PATH ||
      path.has_prefix("/") ||
      path.has_suffix("/") ||
      path.contains("//") {
      return None
    }
    // Charge the original character budget even when a prefix is cached.
    work += path.length()
    if work > 20000000 {
      return None
    }
    let mut shared = 0
    while shared < previous.length() &&
          shared < path.length() &&
          previous[shared] == path[shared] {
      shared += 1
    }
    let mut state = prefix_states[shared]
    for i in shared..<path.length() {
      guard path[i].to_char() is Some(c) else { return None }
      if c != '/' && !alphabet.contains_char(c) {
        return None
      }
      if states[state].is_empty() {
        prefix_states[i + 1] = state
        continue
      }
      // ASCII codes fit in seven bits. At most 200001 states are interned.
      let key = state * 128 + c.to_int()
      if edges.get(key) is Some(next) {
        state = next
        prefix_states[i + 1] = state
        continue
      }
      work += states[state].length()
      if work > 20000000 || edges.length() >= 200000 {
        return None
      }
      let next = p.step(states[state], c)
      if ids.get(next) is Some(id) {
        state = id
      } else {
        stored += next.length()
        if stored > 1500000 {
          return None
        }
        state = states.length()
        states.push(next)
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
      deletion_counts_after[b - before.length()] += 1
    }
    if left == right {
      unchanged += 1
    } else {
      changed_counts[a + 1][after_index(b, before.length()) + 1] += 1
      if left {
        removed.push(path)
      } else {
        added.push(path)
      }
    }
  }
  Some({
    added,
    removed,
    unchanged,
    changed_counts,
    deletion_counts_before,
    deletion_counts_after,
  })
}
