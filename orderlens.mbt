///|
/// First-match rule syntax: +pattern includes, -pattern excludes. Default: exclude.
/// '*' and '?' cannot cross a slash, '**' can. No implicit slash removal.
priv enum Token {
  Literal(Char)
  One
  Star
  Tree
  End(Int32)
}

///|
priv struct Program {
  code : Array[Token]
  starts : Array[Int32]
  actions : Array[Bool]
}

///|
/// One shortest distinguishing path per changed pair of first-match rules.
#derive(ToJson, Debug, Eq)
pub struct Change {
  before : Int32
  after : Int32
  included : Bool
  path : String
}

///|
/// The second rule list uses global IDs inside Program, local IDs outside.
fn after_index(id : Int32, split : Int32) -> Int32 {
  if id < 0 {
    -1
  } else {
    id - split
  }
}

///|
/// Indexes are zero based. -1 denotes the default.
#derive(ToJson, Debug)
pub struct Report {
  status : String
  changes : Array[Change]
  // A shortest path for each nonempty joint match mask, when exportable.
  basis : Array[String]?
  rollback : Rollback?
  // Indices into changes covering all affected winners. Complete searches only.
  cover : Array[Int32]
  added : String
  removed : String
  witness : String
  before : Int32
  after : Int32
  before_included : Bool
  after_included : Bool
  examples_before : Array[String]
  examples_after : Array[String]
  shadow_before : Array[Int32]
  shadow_after : Array[Int32]
  blockers_before : Array[Array[Int32]]
  blockers_after : Array[Array[Int32]]
  deletion_before : Array[String]
  deletion_after : Array[String]
  // True only with a proof of minimum retained line count in original order.
  optimal_before : Bool
  optimal_after : Bool
  keep_before : Array[String]
  keep_after : Array[String]
  states : Int32
}

///|
let alphabet = "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ._-"

///|
fn compile(rules : Array[String]) -> Program? {
  let code : Array[Token] = []
  let starts = []
  let actions = []
  let allowed = alphabet.to_array()
  for id, rule in rules {
    if rule.length() < 2 || rule.length() > 129 {
      return None
    }
    let chars = rule.to_array()
    if chars[0] != '+' && chars[0] != '-' {
      return None
    }
    actions.push(chars[0] == '+')
    starts.push(code.length())
    let mut i = 1
    while i < chars.length() {
      match chars[i] {
        '*' =>
          if i + 1 < chars.length() && chars[i + 1] == '*' {
            i += 1
            if i + 1 < chars.length() && chars[i + 1] == '*' {
              return None
            }
            code.push(Tree)
          } else {
            code.push(Star)
          }
        '?' => code.push(One)
        c => {
          if c != '/' && !allowed.contains(c) {
            return None
          }
          code.push(Literal(c))
        }
      }
      i += 1
    }
    code.push(End(id))
  }
  Some({ code, starts, actions, })
}

///|
/// Split only on literals active here. Wildcards cannot distinguish the
/// remaining segment characters, and only Tree can consume a separator.
fn Program::symbols(self : Program, active : Array[Int32]) -> Array[Char] {
  let literals = Array::make(128, false)
  let mut any = false
  let mut slash = false
  for pos in active {
    match self.code[pos] {
      Literal('/') => slash = true
      Literal(c) => literals[c.to_int()] = true
      Star | One => any = true
      Tree => {
        any = true
        slash = true
      }
      End(_) => ()
    }
  }
  let out = []
  for c in alphabet {
    if literals[c.to_int()] {
      out.push(c)
    } else if any {
      out.push(c)
      any = false
    }
  }
  if slash {
    out.push('/')
  }
  out
}

///|
/// Positions are emitted in sorted order. A star also permits an epsilon step.
/// Adjacent stars are collapsed or rejected during parsing.
fn Program::add(self : Program, out : Array[Int32], pos : Int32) -> Unit {
  // A previous transition may have added this star and its epsilon successor.
  if out.last() is Some(last) && last >= pos {
    return
  }
  out.push(pos)
  if self.code[pos] is Star || self.code[pos] is Tree {
    out.push(pos + 1)
  }
}

///|
fn Program::step(
  self : Program,
  active : Array[Int32],
  c : Char,
) -> Array[Int32] {
  let out = []
  for pos in active {
    match self.code[pos] {
      Tree => self.add(out, pos)
      Star => if c != '/' { self.add(out, pos) }
      One => if c != '/' { self.add(out, pos + 1) }
      Literal(ch) => if c == ch { self.add(out, pos + 1) }
      End(_) => ()
    }
  }
  out
}

///|
#derive(Hash, Eq)
priv struct State {
  active : Array[Int32]
  boundary : Bool
}

///|
priv struct Node {
  state : State
  parent : Int32
  via : Char
}

///|
fn trace(nodes : Array[Node], index : Int32) -> String {
  let chars = []
  let mut i = index
  while i > 0 {
    chars.push(nodes[i].via)
    i = nodes[i].parent
  }
  chars.rev_in_place()
  String::from_array(chars)
}

///|
fn Program::winners(
  self : Program,
  active : Array[Int32],
  split : Int32,
  selected? : Array[Bool],
) -> (Int32, Int32, Int32, Int32) {
  let mut a = -1
  let mut b = -1
  let mut alt_a = -1
  let mut alt_b = -1
  for pos in active {
    if self.code[pos] is End(id) {
      if selected is Some(mask) && !mask[id] {
        continue
      }
      if id < split && a < 0 {
        a = id
      } else if id < split && alt_a < 0 {
        alt_a = id
      } else if id >= split && b < 0 {
        b = id
      } else if id >= split && alt_b < 0 {
        alt_b = id
      }
    }
  }
  (a, b, alt_a, alt_b)
}

///|
fn Program::includes(self : Program, id : Int32) -> Bool {
  id >= 0 && self.actions[id]
}

///|
fn Program::initial(self : Program) -> Array[Int32] {
  let start = []
  for i in self.starts {
    self.add(start, i)
  }
  start
}

///|
/// Compare ordered filters on nonempty relative paths without empty segments.
/// "limit" is inconclusive, never a proof. Shadow lists require full exploration.
pub fn compare(
  before : Array[String],
  after : Array[String],
  budget~ : Int32 = 20000,
  reduction_budget~ : Int32 = 500000,
) -> Report {
  let blank : Report = {
    status: "invalid",
    changes: [],
    basis: None,
    rollback: None,
    cover: [],
    added: "",
    removed: "",
    witness: "",
    before: -1,
    after: -1,
    before_included: false,
    after_included: false,
    examples_before: [],
    examples_after: [],
    shadow_before: [],
    shadow_after: [],
    blockers_before: [],
    blockers_after: [],
    deletion_before: [],
    deletion_after: [],
    optimal_before: false,
    optimal_after: false,
    keep_before: [],
    keep_after: [],
    states: 0,
  }
  let split = before.length()
  let count = split + after.length()
  if count > 64 ||
    budget < 1 ||
    budget > 50000 ||
    reduction_budget < 0 ||
    reduction_budget > 4000000 {
    return blank
  }
  guard compile(before + after) is Some(p) else { return blank }
  let start = p.initial()
  let root = { active: start, boundary: true, }
  let nodes : Array[Node] = [{ state: root, parent: -1, via: '/', }]
  let visited : Map[State, Bool] = Map([])
  visited[root] = true
  let reached = Array::make(count, "")
  let deletion = Array::make(count, "")
  let won : Array[Array[Int32]] = Array::makei(count, _ => [])
  let signatures : Map[UInt64, Int32] = Map([])
  let blocks = Array::makei(count, _ => Array::make(count, false))
  let mut result = { ..blank, status: "equivalent", }
  // Slot zero represents the default decision on either side.
  let seen = Array::makei(split + 1, _ => Array::make(after.length() + 1, false))
  let mut head = 0
  let mut work = 0
  let mut stored = start.length()
  let mut truncated = false
  while head < nodes.length() {
    let state = nodes[head].state
    if !state.boundary {
      let (a, b, alt_a, alt_b) = p.winners(state.active, split)
      // Include shadowed matches. The first BFS representative of a mask
      // suffices for all reorderings and subsequences of these patterns.
      let mut mask = 0UL
      for pos in state.active {
        if p.code[pos] is End(id) {
          mask = mask | (1UL << id)
          let winner = if id < split { a } else { b }
          if winner != id {
            blocks[id][winner] = true
          }
        }
      }
      if mask != 0UL && !signatures.contains(mask) {
        signatures[mask] = head
      }
      if a >= 0 {
        won[a].push(head)
      }
      if b >= 0 {
        won[b].push(head)
      }
      if a >= 0 && reached[a] == "" {
        reached[a] = trace(nodes, head)
      }
      if b >= 0 && reached[b] == "" {
        reached[b] = trace(nodes, head)
      }
      let left = p.includes(a)
      let right = p.includes(b)
      // Only deleting the winning rule can change a path's decision.
      // The next match (or the default) then decides for this side.
      if a >= 0 && deletion[a] == "" && left != p.includes(alt_a) {
        deletion[a] = trace(nodes, head)
      }
      if b >= 0 && deletion[b] == "" && right != p.includes(alt_b) {
        deletion[b] = trace(nodes, head)
      }
      let j = after_index(b, split)
      if left != right && !seen[a + 1][j + 1] {
        seen[a + 1][j + 1] = true
        let path = trace(nodes, head)
        result.changes.push({ before: a, after: j, included: right, path, })
        if right && result.added == "" {
          result = { ..result, added: path, }
        }
        if left && result.removed == "" {
          result = { ..result, removed: path, }
        }
        if result.status == "equivalent" {
          result = {
            ..result,
            status: "different",
            witness: path,
            before: a,
            after: j,
            before_included: left,
            after_included: right,
          }
        }
      }
    }
    // The queue still contains a BFS prefix, including any earlier witnesses.
    if truncated {
      head += 1
      continue
    }
    let symbols = p.symbols(state.active)
    work += (symbols.length() + 1) * state.active.length()
    if work > 12000000 {
      truncated = true
      head += 1
      continue
    }
    for c in symbols {
      if c == '/' && state.boundary {
        continue
      }
      let next = p.step(state.active, c)
      if next.is_empty() {
        continue
      }
      let key = { active: next, boundary: c == '/', }
      if !visited.contains(key) {
        stored += next.length()
        if stored > 1500000 || nodes.length() >= budget {
          truncated = true
          break
        }
        visited[key] = true
        nodes.push({ state: key, parent: head, via: c, })
      }
    }
    head += 1
  }
  if truncated {
    if result.status == "different" {
      return { ..result, status: "different_partial", states: nodes.length(), }
    }
    return { ..blank, status: "limit", states: nodes.length(), }
  }
  // Work backwards. For each original winner, the retained suffix is final.
  // A mismatch requires this rule, and no earlier rule matches its witness.
  // Each node is examined at most once per side, in BFS order within a bucket.
  let chosen = Array::make(count, false)
  for i = count - 1; i >= 0; i = i - 1 {
    let end = if i < split { split } else { count }
    for node in won[i] {
      let mut fallback = false
      for pos in nodes[node].state.active {
        if p.code[pos] is End(k) && k > i && k < end && chosen[k] {
          fallback = p.includes(k)
          break
        }
      }
      if fallback != p.includes(i) {
        chosen[i] = true
        break
      }
    }
  }
  let optimal_before = p.minimize(
    signatures, chosen, 0, split, reduction_budget,
  )
  let optimal_after = p.minimize(
    signatures, chosen, split, count, reduction_budget,
  )
  // Dropping a prefix can expose a shorter witness for a retained rule.
  // Replay the existing BFS with only retained terminals enabled.
  let keep = Array::make(count, "")
  for index, node in nodes {
    if node.state.boundary {
      continue
    }
    let (a, b, alt_a, alt_b) = p.winners(
      node.state.active,
      split,
      selected=chosen,
    )
    if a >= 0 && keep[a] == "" && p.includes(a) != p.includes(alt_a) {
      keep[a] = trace(nodes, index)
    }
    if b >= 0 && keep[b] == "" && p.includes(b) != p.includes(alt_b) {
      keep[b] = trace(nodes, index)
    }
  }
  for i in 0..<count {
    let earlier = []
    let base = if i < split { 0 } else { split }
    for k in base..<i {
      if blocks[i][k] {
        earlier.push(k - base)
      }
    }
    if i < split {
      result.blockers_before.push(earlier)
    } else {
      result.blockers_after.push(earlier)
    }
    if reached[i] == "" {
      if i < split {
        result.shadow_before.push(i)
      } else {
        result.shadow_after.push(i - split)
      }
    }
  }
  {
    ..result,
    states: nodes.length(),
    cover: minimum_cover(result.changes, split, after.length()),
    basis: regression_basis(nodes, signatures),
    rollback: Some(p.rollback(nodes, signatures, split)),
    optimal_before,
    optimal_after,
    keep_before: keep[:split].to_owned(),
    keep_after: keep[split:].to_owned(),
    deletion_before: deletion[:split].to_owned(),
    deletion_after: deletion[split:].to_owned(),
    examples_before: reached[:split].to_owned(),
    examples_after: reached[split:].to_owned(),
  }
}

///|
/// Bipartite edge cover. Each changed rule pair is one edge, with a default
/// vertex on each side. A maximum matching pairs as many winners as possible.
fn minimum_cover(
  changes : Array[Change],
  left : Int32,
  right : Int32,
) -> Array[Int32] {
  let outgoing : Array[Array[Int32]] = Array::makei(left + 1, _ => [])
  for i, c in changes {
    outgoing[c.before + 1].push(i)
  }
  let matched = Array::make(right + 1, -1)
  let seen = Array::make(right + 1, -1)
  fn augment(u : Int32, round : Int32) -> Bool {
    for i in outgoing[u] {
      let v = changes[i].after + 1
      if seen[v] == round {
        continue
      }
      seen[v] = round
      let old = matched[v]
      if old < 0 || augment(changes[old].before + 1, round) {
        matched[v] = i
        return true
      }
    }
    false
  }
  for u in 0..<(left + 1) {
    ignore(augment(u, u))
  }
  let covered = Array::make(left + 1, false)
  for i in matched {
    if i >= 0 {
      covered[changes[i].before + 1] = true
    }
  }
  // No two unmatched vertices are adjacent. Add the first BFS example
  // for each remaining endpoint, and emit all indices in original order.
  let cover = []
  for i, c in changes {
    let u = c.before + 1
    let v = c.after + 1
    if matched[v] == i || matched[v] < 0 || !covered[u] {
      cover.push(i)
      covered[u] = true
      if matched[v] < 0 {
        matched[v] = i
      }
    }
  }
  cover
}
