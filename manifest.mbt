///|
#derive(ToJson, Debug)
pub struct Manifest {
  added : Array[String]
  removed : Array[String]
  unchanged : Int32
}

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
  let start = p.initial()
  // Lazy DFA. Intern immutable position vectors and cache only traversed edges.
  let ids : Map[Array[Int32], Int32] = Map([])
  ids[start] = 0
  let states = [start]
  let edges : Map[(Int32, Char), Int32] = Map([])
  let mut stored = start.length()
  let added = []
  let removed = []
  let mut unchanged = 0
  let mut work = 0
  for path in paths {
    if path.is_empty() ||
      path.length() > 4096 ||
      path.has_prefix("/") ||
      path.has_suffix("/") ||
      path.contains("//") {
      return None
    }
    let mut state = 0
    for c in path {
      if c != '/' && !alphabet.contains_char(c) {
        return None
      }
      work += 1
      if work > 20000000 {
        return None
      }
      if states[state].is_empty() {
        continue
      }
      let key = (state, c)
      if edges.get(key) is Some(next) {
        state = next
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
    }
    let (a, b) = p.winners(states[state], before.length())
    let left = a >= 0 && p.actions[a]
    let right = b >= 0 && p.actions[b]
    if left == right {
      unchanged += 1
    } else if left {
      removed.push(path)
    } else {
      added.push(path)
    }
  }
  Some({ added, removed, unchanged, })
}
