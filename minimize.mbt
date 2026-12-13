///|
/// Deletion-only repair of the second list. An empty uncovered path proves
/// success. Otherwise no subsequence can restore the first list's behavior.
#derive(ToJson, Debug)
pub struct Rollback {
  forced : Array[Int32]
  witnesses : Array[String]
  uncovered : String
}

///|
/// Scan the new list in order. A wrong decision on any still-unmatched
/// path forces deletion, since even keeping every safe predecessor would
/// leave the path exposed. Keeping a safe rule can only relax later checks.
/// Thus all solutions are subsets of the retained list. At the end a wanted
/// path with no retained match proves impossibility. Use BFS order for ties.
fn Program::rollback(
  self : Program,
  nodes : Array[Node],
  signatures : Map[UInt64, Int32],
  split : Int32,
) -> Rollback {
  let forced = []
  let witnesses = []
  let mut kept = 0UL
  // A final virtual exclude-all row checks for any unmet positive obligation.
  for i in split..<=self.actions.length() {
    let is_default = i == self.actions.length()
    let bit = if is_default { 0UL } else { 1UL << i }
    let mut first = nodes.length()
    for mask, node in signatures {
      if node >= first ||
        (mask & kept) != 0UL ||
        (!is_default && (mask & bit) == 0UL) {
        continue
      }
      let original = mask.ctz()
      let want = original < split && self.actions[original]
      if want != (!is_default && self.actions[i]) {
        first = node
      }
    }
    if first == nodes.length() {
      kept = kept | bit
    } else if is_default {
      return { forced, witnesses, uncovered: self.trace(nodes, first), }
    } else {
      forced.push(i - split)
      witnesses.push(self.trace(nodes, first))
    }
  }
  { forced, witnesses, uncovered: "", }
}

///|
/// Exact order-preserving reduction. Two paths with the same terminal mask
/// have the same answer for every subsequence. Keep the greedy incumbent
/// unchanged if the per-side mask inspection budget runs out.
fn Program::minimize(
  self : Program,
  signatures : Map[UInt64, Int32],
  chosen : Array[Bool],
  start : Int32,
  end : Int32,
  budget : Int32,
) -> Bool {
  let mut side = 0UL
  let mut best = 0UL
  let mut positive = 0UL
  for i in start..<end {
    side = side | (1UL << i)
    if chosen[i] {
      best = best | (1UL << i)
    }
    if self.actions[i] {
      positive = positive | (1UL << i)
    }
  }
  if best.popcnt() <= 1 {
    return true
  }
  if budget == 0 {
    return false
  }
  // Project onto this list. Empty masks always use the default.
  let masks : Map[UInt64, Bool] = Map([])
  for signature, _ in signatures {
    let mask = signature & side
    if mask != 0UL {
      masks[mask] = self.actions[mask.ctz()]
    }
  }
  let rows = masks.to_array()
  let mut remaining = budget
  fn search(picked : UInt64, available : UInt64) -> Bool {
    let mut bound = picked.popcnt()
    if bound >= best.popcnt() {
      return true
    }
    let mut packed = 0UL
    let mut choices = 0UL
    for row in rows {
      if remaining == 0 {
        return false
      }
      remaining -= 1
      let (mask, want) = row
      let hit = picked & mask
      if (hit != 0UL && self.actions[hit.ctz()]) == want {
        continue
      }
      // A wrong first match can only be overridden by an earlier match
      // with the desired action. No match is the implicit final exclusion.
      let earlier = if hit == 0UL {
        mask
      } else {
        mask & ((1UL << hit.ctz()) - 1UL)
      }
      let options = earlier &
        available &
        (if want { positive } else { positive.lnot() })
      if options == 0UL {
        return true
      }
      // Disjoint repair sets require distinct additional rules.
      if (options & packed) == 0UL {
        packed = packed | options
        bound += 1
        if bound >= best.popcnt() {
          return true
        }
      }
      if choices == 0UL || options.popcnt() < choices.popcnt() {
        choices = options
      }
    }
    if choices == 0UL {
      best = picked
      return true
    }
    // Branch on the tightest repair, excluding earlier siblings so that a
    // subsequence satisfying multiple options belongs to just one branch.
    let mut rest = available
    while choices != 0UL && bound < best.popcnt() {
      let bit = 1UL << (63 - choices.clz())
      choices = choices ^ bit
      rest = rest ^ bit
      if !search(picked | bit, rest) {
        return false
      }
    }
    true
  }
  guard search(0UL, 0UL.lnot()) else { return false }
  for i in start..<end {
    chosen[i] = (best & (1UL << i)) != 0UL
  }
  true
}

///|
/// Never label a partial set as complete. Match the audit path limit and
/// cap output independently of the optimization search.
fn Program::regression_basis(
  self : Program,
  nodes : Array[Node],
  signatures : Map[UInt64, Int32],
  order : Array[UInt64],
) -> Array[String]? {
  if signatures.length() > 256 {
    return None
  }
  let paths = []
  for mask in order {
    let path = self.trace(nodes, signatures[mask])
    if path.length() > MAX_PATH {
      return None
    }
    paths.push(path)
  }
  Some(paths)
}
