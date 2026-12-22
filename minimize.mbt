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
  signatures : Map[RuleMask, Int32],
  split : Int32,
) -> Rollback {
  let forced = []
  let witnesses = []
  let mut kept = empty_mask
  // A final virtual exclude-all row checks for any unmet positive obligation.
  for i in split..<=self.actions.length() {
    let is_default = i == self.actions.length()
    let bit = if is_default { empty_mask } else { rule_bit(i) }
    let mut first = nodes.length()
    for mask, node in signatures {
      if node >= first ||
        (mask & kept) != empty_mask ||
        (!is_default && (mask & bit) == empty_mask) {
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
  signatures : Map[RuleMask, Int32],
  chosen : Array[Bool],
  start : Int32,
  end : Int32,
  budget : Int32,
) -> Bool {
  let mut side = empty_mask
  let mut best = empty_mask
  let mut positive = empty_mask
  for i in start..<end {
    side = side | rule_bit(i)
    if chosen[i] {
      best = best | rule_bit(i)
    }
    if self.actions[i] {
      positive = positive | rule_bit(i)
    }
  }
  if best.popcnt() <= 1 {
    return true
  }
  if budget == 0 {
    return false
  }
  // Project onto this list. Empty masks always use the default.
  let masks : Map[RuleMask, Bool] = Map([])
  for signature, _ in signatures {
    let mask = signature & side
    if mask != empty_mask {
      masks[mask] = self.actions[mask.ctz()]
    }
  }
  let rows = masks.to_array()
  let mut remaining = budget
  fn search(picked : RuleMask, available : RuleMask) -> Bool {
    let mut bound = picked.popcnt()
    if bound >= best.popcnt() {
      return true
    }
    let mut packed = empty_mask
    let mut choices = empty_mask
    for row in rows {
      if remaining == 0 {
        return false
      }
      remaining -= 1
      let (mask, want) = row
      let hit = picked & mask
      if (hit != empty_mask && self.actions[hit.ctz()]) == want {
        continue
      }
      // A wrong first match can only be overridden by an earlier match
      // with the desired action. No match is the implicit final exclusion.
      let earlier = if hit == empty_mask {
        mask
      } else {
        mask & before_bits(hit.ctz())
      }
      let options = earlier &
        available &
        (if want { positive } else { positive.lnot() })
      if options == empty_mask {
        return true
      }
      // Disjoint repair sets require distinct additional rules.
      if (options & packed) == empty_mask {
        packed = packed | options
        bound += 1
        if bound >= best.popcnt() {
          return true
        }
      }
      if choices == empty_mask || options.popcnt() < choices.popcnt() {
        choices = options
      }
    }
    if choices == empty_mask {
      best = picked
      return true
    }
    // Branch on the tightest repair, excluding earlier siblings so that a
    // subsequence satisfying multiple options belongs to just one branch.
    let mut rest = available
    while choices != empty_mask && bound < best.popcnt() {
      let bit = rule_bit(choices.last())
      choices = choices ^ bit
      rest = rest ^ bit
      if !search(picked | bit, rest) {
        return false
      }
    }
    true
  }
  guard search(empty_mask, empty_mask.lnot()) else { return false }
  for i in start..<end {
    chosen[i] = (best & rule_bit(i)) != empty_mask
  }
  true
}

///|
/// Never label a partial set as complete. Match the audit path limit and
/// cap output independently of the optimization search.
fn Program::regression_basis(
  self : Program,
  nodes : Array[Node],
  signatures : Map[RuleMask, Int32],
  order : Array[RuleMask],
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
