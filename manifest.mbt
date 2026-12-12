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
    let mut active = start
    for c in path {
      if c != '/' && !alphabet.contains_char(c) {
        return None
      }
      work += 1 + active.length()
      if work > 20000000 {
        return None
      }
      if !active.is_empty() {
        active = p.step(active, c)
      }
    }
    let (a, b) = p.winners(active, before.length())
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
