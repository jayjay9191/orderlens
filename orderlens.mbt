///|
/// First-match rule syntax: +pattern includes, -pattern excludes. Default: exclude.
/// '*' and '?' cannot cross a slash, '**' can. No implicit slash removal.
priv enum Token {
  Literal(Char)
  One
  Star
  Tree
  End(RuleMask)
}

///|
priv struct Program {
  code : Array[Token]
  tree_domain : Bool
  opposed : Bool
  dense_fragments : Bool
  reversed : Bool
  subsumes_from : Array[Int32]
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
let alphabet = "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ._-=%"

///|
// Estimate the widest set of competing wildcard starts in each direction.
// A tree star can cross a slash, but once the literal slash is consumed
// all paths entering the following fixed segment share one start. Count
// competing starts again only after another star in that segment.
fn widths(code : Array[Token], starts : Array[Int32]) -> (Int32, Int32) {
  fn width(start : Int32, end : Int32, step : Int32) -> Int32 {
    let mut star = false
    let mut literal = false
    let mut questions = 0
    let mut widest = 0
    for i = start; i != end; i = i + step {
      match code[i] {
        Star | Tree => {
          star = true
          literal = false
          questions = 0
        }
        Literal(c) => {
          if questions > widest {
            widest = questions
          }
          if c == '/' {
            star = false
            questions = 0
          }
          literal = star
        }
        One => if literal { questions += 1 }
        End(_) => break
      }
    }
    if questions > widest {
      questions
    } else {
      widest
    }
  }
  let mut forward = 0
  let mut backward = 0
  for start in starts {
    let mut end = start
    while !(code[end] is End(_)) {
      end += 1
    }
    let f = width(start, end, 1)
    let b = width(end - 1, start - 1, -1)
    if f > forward {
      forward = f
    }
    if b > backward {
      backward = b
    }
  }
  (forward, backward)
}

///|
fn compile(
  rules : Array[String],
  tree : Bool,
  allow_reverse~ : Bool = true,
) -> Program? {
  let code : Array[Token] = []
  let starts = []
  let actions = []
  let ends : Map[String, Int32] = Map([])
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
    // Share the pattern, never the decision. An accepting position votes
    // for every original row on both sides, including opposite actions.
    let pattern = rule[1:].to_owned()
    let bit = rule_bit(id)
    if ends.get(pattern) is Some(k) && code[k] is End(mask) {
      code[k] = End(mask | bit)
      continue
    }
    // Keep the row ID and parse every token, even if no path can match.
    // Only omit its automaton entry point. A wildcard may still match a
    // hidden file, so reject only whole, literal forbidden segments.
    if !invalid_segments(pattern + "/", tree) {
      starts.push(code.length())
    }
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
    ends[pattern] = code.length()
    code.push(End(bit))
  }
  let (forward, backward) = widths(code, starts)
  let reversed = allow_reverse && forward > backward
  if reversed {
    // The grammar (including single dot and dot-dot exclusions) is
    // invariant under reversal. Leave every terminal bit mask in place.
    for start in starts {
      let mut end = start
      while !(code[end] is End(_)) {
        end += 1
      }
      for i in 0..<((end - start) / 2) {
        let j = end - i - 1
        let t = code[start + i]
        code[start + i] = code[j]
        code[j] = t
      }
    }
  }
  // For a run of '?' followed by '*' or '**', fewer remaining questions
  // accept every suffix accepted by more. The star can absorb the extra
  // non-slash characters. Never cross a literal or a fixed-width tail.
  let subsumes_from = Array::makei(code.length(), i => i)
  for i, token in code {
    if token is Star || token is Tree {
      let mut first = i
      while first > 0 && code[first - 1] is One {
        first -= 1
      }
      for j in (first + 1)..<=i {
        subsumes_from[j] = first
      }
    }
  }
  Some({
    code,
    starts,
    actions,
    subsumes_from,
    reversed,
    tree_domain: tree,
    opposed: forward >= 12 && backward >= 12,
    dense_fragments: starts.length() >= 3 && forward >= 3 && backward >= 3,
  })
}

///|
/// Split only on literals active here. Wildcards cannot distinguish the
/// remaining segment characters, and only Tree can consume a separator.
fn Program::symbols(
  self : Program,
  active : Array[Int32],
  split_dot : Bool,
) -> Array[Char] {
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
  // A dot at the start of a segment or just after one dot changes the
  // path grammar even if none of the active rules has a literal dot.
  if split_dot && any {
    literals['.'.to_int()] = true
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
  if out.last() is Some(last) {
    if last >= pos {
      return
    }
    // Positions arrive in order. Only the furthest start in a run survives.
    if last >= self.subsumes_from[pos] {
      ignore(out.pop())
    }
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
  self.step_into(active, c, out)
  out
}

///|
/// Replay alternates two distinct buffers. Ordinary BFS owns each result.
fn Program::step_into(
  self : Program,
  active : Array[Int32],
  c : Char,
  out : Array[Int32],
) -> Unit {
  out.clear()
  for pos in active {
    match self.code[pos] {
      Tree => self.add(out, pos)
      Star => if c != '/' { self.add(out, pos) }
      One => if c != '/' { self.add(out, pos + 1) }
      Literal(ch) => if c == ch { self.add(out, pos + 1) }
      End(_) => ()
    }
  }
}

///|
#derive(Hash, Eq)
priv enum Segment {
  Start
  Dot
  DotDot
  Name
}

///|
#derive(Hash, Eq)
priv struct State {
  active : Array[Int32]
  segment : Segment
}

///|
fn advance_segment(current : Segment, c : Char, tree : Bool) -> Segment? {
  Some(
    if c == '/' {
      if current != Name {
        return None
      }
      Start
    } else if tree && c == '.' {
      match current {
        Start => Dot
        Dot => DotDot
        DotDot | Name => Name
      }
    } else {
      Name
    },
  )
}

///|
// Project away one long pattern. Each projected mask must either
// have a shorter witness or identify a literal path with known membership.
fn Program::split_owner(
  self : Program,
  ends : Array[Int32],
  budget : Int32,
) -> (Int32, RuleMask, RuleMask)? {
  if ends.is_empty() || self.starts.length() < 2 || budget < 256 {
    return None
  }
  let mut owner = -1
  let mut width = 11
  let mut fixed = empty_mask
  for start in self.starts {
    let mut n = 0
    let mut literal = true
    for i in start..<ends[start] {
      if !(self.code[i] is Literal(_)) {
        literal = false
      }
      if self.code[i] is One || self.code[i] is Literal(_) {
        n += 1
      }
    }
    // A literal path has no competing NFA runs, regardless of width.
    if literal && self.code[ends[start]] is End(bits) {
      fixed = fixed | bits
    } else if n > width {
      width = n
      owner = ends[start]
    }
  }
  if owner < 0 {
    return None
  }
  // A mask containing a literal identifies a single path. Replay that
  // path on the removed row and save its exact inclusion decision.
  let mut included = empty_mask
  let mut replay = 0
  let initial = self.initial().filter(pos => ends[pos] == owner)
  for start in self.starts {
    guard self.code[ends[start]] is End(bits) &&
      (fixed & bits) != empty_mask &&
      ends[start] - start >= width else {
      continue
    }
    let mut active = initial
    for i in start..<ends[start] {
      if active.is_empty() {
        break
      }
      replay += active.length()
      if replay > 200000 {
        return None
      }
      guard self.code[i] is Literal(c) else { return None }
      active = self.step(active, c)
    }
    if self.matches(active) != empty_mask {
      included = included | bits
    }
  }
  let root : State = {
    active: self.initial().filter(pos => ends[pos] != owner),
    segment: Start,
  }
  let queue = [(root, 0)]
  let visited : Map[State, Bool] = Map([])
  visited[root] = true
  let short : Map[RuleMask, Bool] = Map([])
  let mut head = 0
  let mut work = replay
  while head < queue.length() {
    let (s, d) = queue[head]
    head += 1
    if s.segment == Name {
      let mask = self.matches(s.active)
      if mask != empty_mask {
        if d >= width && !short.contains(mask) && (mask & fixed) == empty_mask {
          return None
        }
        short[mask] = true
      }
    }
    let chars = self.symbols(
      s.active,
      self.tree_domain && s.segment is (Start | Dot),
    )
    work += (chars.length() + 1) * s.active.length()
    if work > 200000 {
      return None
    }
    for c in chars {
      guard advance_segment(s.segment, c, self.tree_domain) is Some(segment) else {
        continue
      }
      let active = self.step(s.active, c)
      if active.is_empty() {
        continue
      }
      let next = { active, segment, }
      if !visited.contains(next) {
        if queue.length() >= budget.min(1024) {
          return None
        }
        visited[next] = true
        queue.push((next, d + 1))
      }
    }
  }
  guard self.code[owner] is End(bits) else { return None }
  Some((owner, included, bits))
}

///|
// Keep all other rows deterministic. A failed branch may report only
// a projected mask whose shorter real witness was proved above.
fn split_positions(
  active : Array[Int32],
  ends : Array[Int32],
  owner : Int32,
) -> Array[Array[Int32]] {
  let mut lo = 0
  while lo < active.length() && ends[active[lo]] < owner {
    lo += 1
  }
  let mut hi = lo
  while hi < active.length() && ends[active[hi]] == owner {
    hi += 1
  }
  if hi - lo < 2 {
    return [active]
  }
  let out = []
  for i in lo..<hi {
    let branch = active[:lo].to_owned()
    branch.push(active[i])
    for j in hi..<active.length() {
      branch.push(active[j])
    }
    out.push(branch)
  }
  out
}

///|
priv struct Node {
  witness : String?
  state : State
  parent : Int32
  via : Char
  depth : Int32
}

///|
fn Program::trace(self : Program, nodes : Array[Node], index : Int32) -> String {
  if nodes[index].witness is Some(path) {
    return path
  }
  let chars = []
  let mut i = index
  while nodes[i].parent >= 0 {
    chars.push(nodes[i].via)
    i = nodes[i].parent
  }
  if !self.reversed {
    chars.rev_in_place()
  }
  String::from_array(chars)
}

///|
fn Program::matches(self : Program, active : Array[Int32]) -> RuleMask {
  let mut mask = empty_mask
  for pos in active {
    if self.code[pos] is End(bits) {
      mask = mask | bits
    }
  }
  mask
}

///|
// End positions identify distinct patterns, including shared duplicate rows.
fn Program::owners(self : Program) -> Array[Int32] {
  let ends = Array::make(self.code.length(), 0)
  let mut end = 0
  for i = self.code.length() - 1; i >= 0; i = i - 1 {
    if self.code[i] is End(_) {
      end = i
    }
    ends[i] = end
  }
  ends
}

///|
// A reached trailing ** accepts every continuation. If these permanent
// matches already have a witness (or are empty), and only one other
// pattern survives, only its positive matches can add a new signature.
// Explore its NFA positions separately. Failure of one branch can only
// reproduce the known base mask, never prove that another branch failed.
fn Program::branches(
  self : Program,
  active : Array[Int32],
  ends : Array[Int32],
  known : Map[RuleMask, Int32],
) -> Array[Array[Int32]] {
  let fixed = []
  let mut base = empty_mask
  let mut lo = -1
  let mut hi = -1
  let mut i = 0
  while i < active.length() {
    let start = i
    let end = ends[active[i]]
    while i < active.length() && ends[active[i]] == end {
      i += 1
    }
    if i - start >= 2 &&
      active[i - 1] == end &&
      active[i - 2] == end - 1 &&
      self.code[end - 1] is Tree &&
      self.code[end] is End(bits) {
      fixed.push(end - 1)
      fixed.push(end)
      base = base | bits
    } else {
      if lo >= 0 {
        return [active]
      }
      lo = start
      hi = i
    }
  }
  if lo < 0 {
    return [fixed]
  }
  if hi - lo <= 1 || (base != empty_mask && !known.contains(base)) {
    return [active]
  }
  let branches = []
  for j in lo..<hi {
    let pos = active[j]
    let branch = []
    for k in fixed {
      if k < pos {
        branch.push(k)
      }
    }
    branch.push(pos)
    for k in fixed {
      if k > pos {
        branch.push(k)
      }
    }
    branches.push(branch)
  }
  branches
}

///|
fn first_two(bits : RuleMask) -> (Int32, Int32) {
  if bits == empty_mask {
    return (-1, -1)
  }
  let rest = bits.drop_first()
  (bits.ctz(), if rest == empty_mask { -1 } else { rest.ctz() })
}

///|
fn winners(mask : RuleMask, left : RuleMask) -> (Int32, Int32, Int32, Int32) {
  let (a, alt_a) = first_two(mask & left)
  let (b, alt_b) = first_two(mask & left.lnot())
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
// With at most one variable-width token per pattern, total length fixes
// every star's exit depth. For longer paths the longest anchored prefix
// and suffix are disjoint. Replace their gap by "a" or "a/a" according
// to slash presence: all literals, ? and * constraints are preserved,
// including segment validity at both joins. Stay longer than exact rows.
fn Program::length_plan(self : Program) -> (Int32, Array[Int32])? {
  if !self.opposed {
    return None
  }
  let tail = Array::make(self.code.length(), -1)
  let mut prefix = 0
  let mut suffix = 0
  let mut exact = 0
  for start in self.starts {
    let mut star = -1
    let mut end = start
    while !(self.code[end] is End(_)) {
      if self.code[end] is (Tree | Star) {
        if star >= 0 {
          return None
        }
        star = end
      }
      end += 1
    }
    if star < 0 {
      if end - start > exact {
        exact = end - start
      }
    } else {
      tail[star] = end - star - 1
      if star - start > prefix {
        prefix = star - start
      }
      if tail[star] > suffix {
        suffix = tail[star]
      }
    }
  }
  let bound = prefix + suffix + 3
  // If exact rows are longer, keep the gap padded with ordinary letters.
  Some((if bound > exact { bound } else { exact + 1 }, tail))
}

///|
// Start only patterns able to finish at the requested length. No epsilon
// branch is needed: even a zero-width star has a unique exit point.
fn Program::at_length(
  self : Program,
  length : Int32,
  tail : Array[Int32],
) -> Array[Int32] {
  let active = []
  for start in self.starts {
    let mut i = start
    while tail[i] < 0 && !(self.code[i] is End(_)) {
      i += 1
    }
    if (tail[i] < 0 && i - start == length) ||
      (tail[i] >= 0 && i - start + tail[i] <= length) {
      active.push(if tail[start] == length { start + 1 } else { start })
    }
  }
  active
}

///|
fn Program::length_step(
  self : Program,
  active : Array[Int32],
  c : Char,
  remaining : Int32,
  tail : Array[Int32],
) -> Array[Int32] {
  let out = []
  for pos in active {
    let next = match self.code[pos] {
      Tree => pos
      Star => if c == '/' { continue } else { pos }
      One => if c == '/' { continue } else { pos + 1 }
      Literal(ch) => if ch != c { continue } else { pos + 1 }
      End(_) => continue
    }
    out.push(if tail[next] == remaining { next + 1 } else { next })
  }
  out
}

///|
// Fixed-width fragments with matching wildcard kinds. A missing leading
// or trailing wildcard pins that occurrence to the corresponding endpoint.
fn Program::parts(
  self : Program,
) -> (Array[(Array[Token], Bool, Bool)], Char, Bool)? {
  if self.starts.length() < 2 || self.starts.length() > 24 {
    return None
  }
  let mut first_edge = self.starts[0]
  while self.code[first_edge] is Literal(_) || self.code[first_edge] is One {
    first_edge += 1
  }
  let tree = self.code[first_edge] is Tree
  fn edge(t : Token) -> Bool {
    if tree {
      t is Tree
    } else {
      t is Star
    }
  }
  // *part** sees only the first segment, **part* only the last.
  // If every pattern uses the same orientation, projecting a nonempty
  // match onto that segment preserves the entire mask and cannot lengthen
  // a witness. Never mix orientations, pinned ends or internal separators.
  let mut last_edge = first_edge
  while !(self.code[last_edge] is End(_)) {
    last_edge += 1
  }
  let mixed = first_edge == self.starts[0] &&
    last_edge > first_edge + 1 &&
    (self.code[last_edge - 1] is Star || self.code[last_edge - 1] is Tree) &&
    !edge(self.code[last_edge - 1])

  let fragments = []

  let used = Array::make(128, false)
  for start in self.starts {
    let prefix = !edge(self.code[start])
    let part = []
    let mut i = if prefix { start } else { start + 1 }
    while !(self.code[i] is Star ||
          self.code[i] is Tree ||
          self.code[i] is End(_)) {
      match self.code[i] {
        One => ()
        Literal(c) => {
          if c == '/' {
            return None
          }
          used[c.to_int()] = true
        }
        _ => return None
      }
      part.push(self.code[i])
      i += 1
    }
    let suffix = self.code[i] is End(_)
    if mixed {
      if prefix || suffix || edge(self.code[i]) {
        return None
      }
    } else if !suffix && !edge(self.code[i]) {
      return None
    }
    if part.is_empty() ||
      (prefix && suffix) ||
      (!suffix && !(self.code[i + 1] is End(_))) {
      return None
    }

    fragments.push((part, prefix, suffix))
  }
  // Filling every ? with a fresh character defeats every avoidable
  // occurrence of the other fragment simultaneously. If it still matches,
  // those literal positions are forced and no exclusive witness exists.
  let mut fresh = '/'
  for c in alphabet {
    if !used[c.to_int()] && (!self.tree_domain || c != '.') {
      fresh = c
      break
    }
  }
  if fresh == '/' {
    return None
  }
  Some((fragments, fresh, tree && !mixed))
}

///|
// Equal-width floating pairs with private endpoints admit an exact packing.
// For gap g, starts cannot coincide or differ by g. Each 2g block therefore
// holds at most g starts (one per residue); filling its first g slots attains
// the bound for every prefix. A separate short row needs one free literal
// position, or one extra character when the packing is full.
fn Program::packed_pairs(
  self : Program,
  nodes : Array[Node],
  budget : Int32,
) -> Int32 {
  guard self.starts.length() >= 8 && self.starts.length() <= 20 else {
    return 0
  }
  guard self.parts() is Some((parts, fresh, _)) else { return 0 }
  let pairs : Array[(Char, Char, Int32)] = []
  let used = Array::make(128, false)
  let mut gap = 0
  let shorts : Array[(Char, Int32)] = []
  let mut flip = false
  for i, part in parts {
    let (body, left, right) = part
    guard !left && !right else { return 0 }
    let end = self.starts[i] + body.length() + 2
    guard self.code[end] is End(_) else { return 0 }
    if body.length() == 2 {
      let (key, reverse) = match body[:] {
        [Literal(c), One] => (c, false)
        [One, Literal(c)] => (c, true)
        _ => return 0
      }
      guard shorts.is_empty() || reverse == flip else { return 0 }
      flip = reverse
      shorts.push((key, end))
      continue
    }
    let g = body.length() - 1
    guard g >= 2 &&
      g <= 32 &&
      (gap == 0 || gap == g) &&
      body[1:g].all(t => t is One) else {
      return 0
    }
    guard body[0] is Literal(x) && body[g] is Literal(y) else { return 0 }
    guard x != y && !used[x.to_int()] && !used[y.to_int()] else { return 0 }
    used[x.to_int()] = true
    used[y.to_int()] = true
    gap = g
    pairs.push((x, y, end))
  }
  let n = pairs.length()
  guard n <= 14 && (n >= 11 || (n >= 6 && shorts.length() >= 2)) else {
    return 0
  }
  if flip {
    for i, (x, y, end) in pairs {
      pairs[i] = (y, x, end)
    }
  }
  // Each linked pair has three possibilities: neither, short only, or
  // both. Other pairs have two. Charge the root for the empty subset.
  let links = []
  let mut linked = 0
  let mut count = 1 << n
  for (key, end) in shorts {
    let mut bit = 0
    for i, (x, _, _) in pairs {
      if x == key {
        bit = 1 << i
      }
    }
    guard bit != 0 && (linked & bit) == 0 else { return 0 }
    links.push((key, end, bit))
    linked = linked | bit
    count = count / 2 * 3
  }
  guard count <= budget else { return 0 }
  let staged : Array[Node] = []
  let pos = Array::make(128, 0UL)
  for bits in 0..<(1 << n) {
    let optional = linked - (linked & bits)
    // Enumerate just the subsets of short rows not implied by a pair.
    for v = optional; v >= 0; v = (if v == 0 { -1 } else { (v - 1) & optional }) {
      if bits == 0 && v == 0 {
        continue
      }
      let k = bits.popcnt()
      let last = k - 1
      let width = if k == 0 { 0 } else { last + last / gap * gap + gap + 1 }
      // Every extra key needs a free slot before the last character.
      // With pairs the last endpoint already occupies that character.
      let minimum = if k == 0 { v.popcnt() + 1 } else { 2 * k + v.popcnt() }
      let size = if width > minimum { width } else { minimum }
      guard size <= 63 else { return 0 }
      let path = Array::make(size, fresh)
      let mut j = 0
      for i, (x, y, _) in pairs {
        if (bits & (1 << i)) != 0 {
          let start = j + j / gap * gap + (size - width)
          path[start] = x
          path[start + gap] = y
          j += 1
        }
      }
      let mut slot = 0
      for i, (x, _, _) in pairs {
        if (v & (1 << i)) != 0 {
          while slot < size - 1 && path[slot] != fresh {
            slot += 1
          }
          guard slot < size - 1 else { return 0 }
          path[slot] = x
          slot += 1
        }
      }
      // Replay all offsets in parallel. Only terminal positions are consumed
      // by the seeded search. Reject the whole batch on any mask mismatch.
      for i, c in path {
        pos[c.to_int()] = pos[c.to_int()] | (1UL << i)
      }
      let active = []
      for i, (x, y, end) in pairs {
        let hit = (pos[x.to_int()] & (pos[y.to_int()] >> gap)) != 0UL
        guard hit == ((bits & (1 << i)) != 0) else { return 0 }
        if hit {
          active.push(end)
        }
      }
      for (key, short, bit) in links {
        let hit = (pos[key.to_int()] & ((1UL << (size - 1)) - 1UL)) != 0UL
        let expected = ((bits | v) & bit) != 0
        guard hit == expected else { return 0 }
        if hit {
          active.push(short)
        }
      }
      for c in path {
        pos[c.to_int()] = 0UL
      }
      if flip != self.reversed {
        path.rev_in_place()
      }
      staged.push({
        state: { active, segment: Name, },
        parent: -1,
        via: '/',
        depth: size,
        witness: Some(String::from_array(path)),
      })
    }
  }
  guard staged.length() + 1 == count else { return 0 }
  staged.sort_by((a, b) => a.depth - b.depth)
  for node in staged {
    nodes.push(node)
  }
  count
}

///|
fn Program::fragment_paths(self : Program) -> (Array[Array[Char]], Bool)? {
  // Several simultaneous runs can exhaust BFS before one run is very wide.
  if !self.opposed && !self.dense_fragments {
    return None
  }
  guard self.parts() is Some((fragments, fresh, crosses)) else { return None }
  let patterns = fragments.map(f => f.0)
  let pinned = fragments.any(f => f.1 || f.2)
  fn fill(part : Array[Token]) -> Array[Char] {
    part.map(t => if t is Literal(c) { c } else { fresh })
  }
  // A pinned pair may need extra space to avoid the excluded endpoint.
  // Require distinct replay masks for every placement-derived certificate.
  if pinned || patterns.length() > 2 || patterns.any(p => p.length() < 3) {
    guard group_paths(fragments, fresh, self.tree_domain, crosses)
      is Some(paths) else {
      return None
    }
    return Some((paths, true))
  }
  let a = patterns[0]
  let b = patterns[1]
  let paths = if a.length() <= b.length() {
    [fill(a), fill(b)]
  } else {
    [fill(b), fill(a)]
  }
  // A shortest joint witness spans two touching or overlapping occurrences.
  // Try both orders, including containment. No slash or dot-only segment
  // is required for two fragments of width at least three.
  let mut best = fill(a) + fill(b)
  for (left, right) in [(a, b), (b, a)] {
    for offset in 0..<left.length() {
      if offset + right.length() >= best.length() {
        break
      }
      let candidate = fill(left)
      let mut fits = true
      for j, t in right {
        let k = offset + j
        if k >= left.length() {
          candidate.push(if t is Literal(c) { c } else { fresh })
        } else if t is Literal(c) {
          if left[k] is Literal(d) && d != c {
            fits = false
            break
          }
          candidate[k] = c
        }
      }
      if fits && candidate.length() < best.length() {
        best = candidate
      }
    }
  }
  paths.push(best)
  Some((paths, false))
}

///|
// A pair that disagrees on a literal at the same offset cannot start
// together. In a clique of k such fragments of width at least w, some
// occurrence starts at k-1 or later, giving a lower bound w+k-1.
fn group_paths(
  fragments : Array[(Array[Token], Bool, Bool)],
  fresh : Char,
  tree : Bool,
  crosses_slash : Bool,
) -> Array[Array[Char]]? {
  fragments.sort_by((a, b) => b.0.length() - a.0.length())
  let patterns = fragments.map(f => f.0)
  let n = patterns.length()
  // Every occurrence of a narrower rule also hits any fragment
  // whose literal constraints it forces at a single alignment.
  let implies = Array::make(n, 0)
  let at_start = Array::make(n, 0)
  let at_end = Array::make(n, 0)
  for i, long in patterns {
    // A dot-only occurrence cannot occupy a whole tree segment.
    let width = if tree &&
      long.length() <= 2 &&
      long.all(t => t is Literal('.')) {
      long.length() + 1
    } else {
      long.length()
    }
    for j, short in patterns {
      // With single stars the entire matched path is one segment.
      // A one-character endpoint is also guaranteed across double
      // stars since valid paths never start or end in a slash.
      let endpoint = fragments[j].1 || fragments[j].2
      if i != j &&
        short.length() <= width &&
        (!crosses_slash || !endpoint || short.length() == 1) &&
        short.all(t => t is One) {
        implies[i] = implies[i] | (1 << j)
        continue
      }
      if i == j || short.length() > long.length() {
        continue
      }
      for off in 0..<=(long.length() - short.length()) {
        if (fragments[j].1 && off != 0) ||
          (fragments[j].2 && off + short.length() != long.length()) {
          continue
        }
        let mut forced = true
        for k, t in short {
          if t is Literal(c) {
            if long[off + k] is Literal(d) && c == d {
              continue
            }
            forced = false
            break
          }
        }
        if forced {
          // An otherwise free occurrence may force another row only
          // when it touches one endpoint. Record the conditional implication.
          if fragments[j].1 && !fragments[i].1 {
            at_start[i] = at_start[i] | (1 << j)
          } else if fragments[j].2 && !fragments[i].2 {
            at_end[i] = at_end[i] | (1 << j)
          } else {
            implies[i] = implies[i] | (1 << j)
          }
          break
        }
      }
    }
  }
  let incompatible = Array::make(n, 0)
  for i, left in patterns {
    for j in 0..<i {
      for k, t in left {
        if t is Literal(c) && patterns[j][k] is Literal(d) && c != d {
          incompatible[i] = incompatible[i] | (1 << j)
          break
        }
      }
    }
  }
  // Construct only subsets whose pinned rows can coexist. Two prefixes
  // share a start; two suffixes share an end even at unequal widths.
  let mut masks = [0]
  for i, left in patterns {
    let mut conflicts = 0
    let mut required_by = 0
    for j in 0..<i {
      if (implies[j] & (1 << i)) != 0 {
        required_by = required_by | (1 << j)
      }
      if fragments[i].1 && fragments[j].1 {
        conflicts = conflicts | (incompatible[i] & (1 << j))
      } else if fragments[i].2 && fragments[j].2 {
        let right = patterns[j]
        let offset = right.length() - left.length()
        for k, t in left {
          if t is Literal(c) && right[offset + k] is Literal(d) && c != d {
            conflicts = conflicts | (1 << j)
            break
          }
        }
      }
    }
    // Close implications on the decided prefix in both directions.
    // Future bits cannot repair a contradiction between decided rows.
    let next = []
    let bit = 1 << i
    let needs = implies[i] & (bit - 1)
    for mask in masks {
      if (mask & required_by) == 0 {
        next.push(mask)
      }
    }
    // Visit the zero-bit half first, preserving the original numeric
    // mask order for deterministic ties between shortest witnesses.
    for mask in masks {
      if (mask & conflicts) == 0 && (mask & needs) == needs {
        next.push(mask | bit)
      }
      if next.length() > 4096 {
        return None
      }
    }
    masks = next
  }
  let paths = []
  let mut work = 0
  for mask in masks {
    if mask == 0 {
      continue
    }
    let mut clique = 0
    let mut size = 0
    let mut lower = 0
    let mut upper = 0
    let selected = []
    let mut margins = 0
    for i, part in patterns {
      if (mask & (1 << i)) == 0 {
        continue
      }
      // If an included longer fragment already forces this match, it
      // needs no separate placement. Strict length prevents cycles.
      let mut forced = false
      for j in 0..<i {
        if patterns[j].length() > part.length() &&
          (mask & (1 << j)) != 0 &&
          (implies[j] & (1 << i)) != 0 {
          forced = true
          break
        }
      }
      if forced &&
        (at_start[i] & mask) == at_start[i] &&
        (at_end[i] & mask) == at_end[i] {
        continue
      }
      let skip_left = (at_start[i] & mask) != at_start[i]
      let skip_right = (at_end[i] & mask) != at_end[i]
      if skip_left {
        margins = margins | 1
      }
      if skip_right {
        margins = margins | 2
      }
      selected.push(
        (part, fragments[i].1, fragments[i].2, skip_left, skip_right),
      )
      upper += part.length()
      if (clique & incompatible[i]) == clique {
        clique = clique | (1 << i)
        let bound = part.length() + size
        if bound > lower {
          lower = bound
        }
        size += 1
      }
    }
    // Pin endpoints before branching so incompatible anchors fail immediately.
    selected.sort_by((a, b) => {
      (if a.1 || a.2 { 0 } else { 1 }) - (if b.1 || b.2 { 0 } else { 1 })
    })
    // A floating pair of private literals separated by wildcards has
    // interchangeable placements with every private pair of equal width.
    // Neither literal can overlap another literal. Sort their offsets to
    // avoid trying all permutations, without constraining shared letters.
    let freq = Array::make(128, 0)
    for item in selected {
      for t in item.0 {
        if t is Literal(c) {
          freq[c.to_int()] += 1
        }
      }
    }
    let previous = Array::make(selected.length(), -1)
    let offsets = Array::make(selected.length(), 0)
    let by_width : Map[Int32, Int32] = Map([])
    for j, item in selected {
      let part = item.0
      let w = part.length()
      if w < 2 || item.1 || item.2 || item.3 || item.4 {
        continue
      }
      guard part[0] is Literal(a) && part[w - 1] is Literal(b) else { continue }
      if freq[a.to_int()] == 1 &&
        freq[b.to_int()] == 1 &&
        part[1:w - 1].all(t => t is One) {
        previous[j] = by_width.get(w).unwrap_or(-1)
        by_width[w] = j
      }
    }
    // Distinct literals cannot share a position. Equal-width private
    // pairs also forbid two starts exactly gap = width-1 apart. Each
    // complete block of 2*gap starts holds at most gap pairs; the last
    // block needs at least one position per remaining start.
    let mut distinct = 0
    for count in freq {
      if count > 0 {
        distinct += 1
      }
    }
    lower = lower.max(distinct)
    // Reserve a distinct start for every later interchangeable pair.
    let later = Array::make(selected.length(), 0)
    for j = selected.length() - 1; j >= 0; j = j - 1 {
      if previous[j] >= 0 {
        later[previous[j]] = later[j] + 1
      }
    }
    for j, item in selected {
      if previous[j] < 0 && later[j] > 0 {
        let gap = item.0.length() - 1
        lower = lower.max(item.0.length() + later[j] + later[j] / gap * gap)
      }
    }
    // For a fixed length enumerate placements, not strings. Only literal
    // constraints need storage; a fresh symbol fills all remaining slots.
    fn place(index : Int32, path : Array[Char]) -> Array[Char]? {
      if index == selected.length() {
        // These witnesses have no separators. A fresh non-dot fills
        // every free slot, so an all-dot short path is forced invalid.
        if tree && path.length() <= 2 && !path.any(c => c != '.') {
          return None
        }
        return Some(path)
      }
      let (part, prefix, suffix, skip_left, skip_right) = selected[index]
      let last = path.length() - part.length()
      let lo = if previous[index] >= 0 {
        offsets[previous[index]] + 1
      } else if skip_left {
        1
      } else {
        0
      }
      let hi = if skip_right { last - 1 } else { last - later[index] }
      if hi < lo {
        return None
      }
      for
        off in (if suffix { last } else { lo })..<=(if prefix { 0 } else { hi }) {
        work += path.length()
        if work > 1000000 {
          return None
        }
        let next = path.copy()
        let mut ok = true
        for k, t in part {
          if t is Literal(c) {
            if next[off + k] != fresh && next[off + k] != c {
              ok = false
              break
            }
            next[off + k] = c
          }
        }
        offsets[index] = off
        if ok && place(index + 1, next) is Some(solution) {
          return Some(solution)
        }
        if work > 1000000 {
          return None
        }
      }
      None
    }
    // Compress uncovered gaps. Keeping one spare character on each
    // forbidden side suffices, even when the gap is between two anchors.
    // A spare can be needed to separate a pinned occurrence from the
    // opposite endpoint. No other placement tests depend on gap lengths.
    upper += (margins & 1) + (margins >> 1)
    // A forced "." or ".." may need a free slot. At length three even
    // an all-dot segment is legal, so longer gaps need no extra slack.
    if tree && upper < 3 {
      upper = 3
    }
    // Two incompatible prefixes or suffixes may have no joint witness.
    for length in lower..<=upper {
      if place(0, Array::make(length, fresh)) is Some(path) {
        paths.push(path)
        break
      }
      if work > 1000000 {
        return None
      }
    }
  }
  paths.sort_by((a, b) => a.length() - b.length())
  Some(paths)
}

///|
// Replay through the ordinary automaton so duplicate rows, opposite
// actions and the high bit all use the original terminal masks.
fn Program::seed_fragments(
  self : Program,
  nodes : Array[Node],
  budget : Int32,
) -> Int32 {
  let packed = self.packed_pairs(nodes, budget)
  if packed > 0 {
    return packed
  }
  guard self.fragment_paths() is Some((paths, strict)) else { return 0 }
  // A character absent from every literal can only traverse question
  // marks or stay on a star. A star followed by One could spawn a new
  // partial match at every step; keep ordinary replay in that case.
  let literal = Array::make(128, false)
  let mut jump = true
  let stop = Array::makei(self.code.length(), i => i)
  for i = self.code.length() - 1; i >= 0; i = i - 1 {
    match self.code[i] {
      Literal(c) => literal[c.to_int()] = true
      One => stop[i] = stop[i + 1]
      Star | Tree => if self.code[i + 1] is One { jump = false }
      End(_) => ()
    }
  }
  let mut cost = 1
  // Each constructed witness matches at least the requested subset.
  // Distinct replay masks for all closed subsets prove exactness: a
  // strict superset would collide with a larger subset. Never keep a
  // partial certificate if replay or its work budget fails.
  let seen : Map[RuleMask, Bool] = Map([])
  let staged : Array[Node] = []
  let mut replay_work = 0
  for path in paths {
    let mut active = self.initial()
    let mut spare = []
    let mut i = 0
    while i < path.length() {
      cost += 1
      replay_work += active.length()
      if cost > budget || replay_work > 4000000 {
        return 0
      }
      let start = i
      if jump {
        while i < path.length() && !literal[path[i].to_int()] {
          i += 1
        }
      }
      if i - start <= 1 {
        self.step_into(active, path[start], spare)
        i = start + 1
      } else {
        spare.clear()
        for pos in active {
          let dest = pos + (i - start)
          if dest <= stop[pos] {
            self.add(spare, dest)
          } else if self.code[stop[pos]] is Star || self.code[stop[pos]] is Tree {
            self.add(spare, stop[pos])
          }
        }
      }
      let prev = active
      active = spare
      spare = prev
    }
    // Intermediate states never branch. Keep the original path directly
    // and commit terminal rows only after validating the entire certificate.
    if self.reversed {
      path.rev_in_place()
    }
    staged.push({
      state: { active, segment: Name, },
      parent: -1,
      via: '/',
      depth: path.length(),
      witness: Some(String::from_array(path)),
    })
    if strict {
      let mask = self.matches(active)
      if mask == empty_mask || seen.contains(mask) {
        return 0
      }
      seen[mask] = true
    }
  }
  for node in staged {
    nodes.push(node)
  }
  cost
}

///|
/// Compare ordered filters on nonempty relative paths without empty segments.
/// With tree_domain, restrict every proof to single files accepted by
/// audit_tree (no . or .. segment, at most 4096 ASCII characters).
/// "limit" is inconclusive, never a proof. Shadow lists require full exploration.
pub fn compare(
  before : Array[String],
  after : Array[String],
  budget~ : Int32 = 20000,
  reduction_budget~ : Int32 = 500000,
  tree_domain~ : Bool = false,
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
  if count > RULE_LIMIT ||
    budget < 1 ||
    budget > 50000 ||
    reduction_budget < 0 ||
    reduction_budget > 4000000 {
    return blank
  }
  guard compile(before + after, tree_domain) is Some(p) else { return blank }
  let (bound, tail) = p.length_plan().unwrap_or((0, []))
  let ends = if bound == 0 && p.opposed { p.owners() } else { [] }
  let mut length = 0
  let mut level = -1
  let start = if bound == 0 { p.initial() } else { [] }
  let root = { active: start, segment: Start, }
  let nodes : Array[Node] = [
    { state: root, witness: None, parent: -1, via: '/', depth: 0, },
  ]
  let replay_states = if bound == 0 {
    p.seed_fragments(nodes, budget)
  } else {
    0
  }
  let seeded = replay_states > 0
  let (split_end, included, owner_bits) = if seeded {
    (-1, empty_mask, empty_mask)
  } else {
    p.split_owner(ends, budget).unwrap_or((-1, empty_mask, empty_mask))
  }
  let visited : Map[State, Bool] = Map([])
  visited[root] = true
  let reached = Array::make(count, "")
  let deletion = Array::make(count, "")
  let left_bits = before_bits(split)
  let order = []
  let won : Array[Array[RuleMask]] = Array::makei(count, _ => [])
  let signatures : Map[RuleMask, Int32] = Map([])
  let blocks = Array::makei(count, _ => Array::make(count, false))
  let mut result = { ..blank, status: "equivalent", }
  // Slot zero represents the default decision on either side.
  let seen = Array::makei(split + 1, _ => Array::make(after.length() + 1, false))
  let mut head = 0
  let mut work = 0
  let mut stored = start.length()
  let mut truncated = false
  while head < nodes.length() || (!truncated && length < bound) {
    if head == nodes.length() {
      length += 1
      let active = p.at_length(length, tail)
      if active.is_empty() {
        continue
      }
      stored += active.length()
      if nodes.length() >= budget || stored > 1500000 {
        truncated = true
        break
      }
      nodes.push({
        state: { active, segment: Start, },
        witness: None,
        parent: -1,
        via: '/',
        depth: 0,
      })
      level = -1
    }
    // A fixed-length search merges only within one depth. The same
    // active positions with less room left can have different exits.
    if bound > 0 && level != nodes[head].depth {
      visited.clear()
      level = nodes[head].depth
    }
    let state = nodes[head].state
    // For an identical set of matching rows, all winners, fallbacks and
    // deletion outcomes coincide. Only its first BFS path can be shortest.
    let mask = if state.segment == Name {
      let found = p.matches(state.active)
      // Every split run reaching a literal spells the same complete
      // path. Restore all duplicate owner bits even on a failed run.
      if split_end >= 0 && (found & included) != empty_mask {
        found | owner_bits
      } else {
        found
      }
    } else {
      empty_mask
    }
    if mask != empty_mask && !signatures.contains(mask) {
      signatures[mask] = head
      order.push(mask)
      let (a, b, alt_a, alt_b) = winners(mask, left_bits)
      let mut remaining = mask
      while remaining != empty_mask {
        let id = remaining.ctz()
        let winner = if id < split { a } else { b }
        if winner != id {
          blocks[id][winner] = true
        }
        remaining = remaining.drop_first()
      }
      if a >= 0 {
        won[a].push(mask & left_bits)
      }
      if b >= 0 {
        won[b].push(mask & left_bits.lnot())
      }
      if a >= 0 && reached[a] == "" {
        reached[a] = p.trace(nodes, head)
      }
      if b >= 0 && reached[b] == "" {
        reached[b] = p.trace(nodes, head)
      }
      let left = p.includes(a)
      let right = p.includes(b)
      // Only deleting the winning rule can change a path's decision.
      // The next match (or the default) then decides for this side.
      if a >= 0 && deletion[a] == "" && left != p.includes(alt_a) {
        deletion[a] = p.trace(nodes, head)
      }
      if b >= 0 && deletion[b] == "" && right != p.includes(alt_b) {
        deletion[b] = p.trace(nodes, head)
      }
      let j = after_index(b, split)
      if left != right && !seen[a + 1][j + 1] {
        seen[a + 1][j + 1] = true
        let path = p.trace(nodes, head)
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
    // BFS first visits a state at minimum depth. Any later visit has
    // no more room for suffixes, so depth need not enter the state key.
    if seeded ||
      truncated ||
      (bound > 0 && level == length) ||
      (tree_domain && nodes[head].depth == MAX_PATH) {
      head += 1
      continue
    }
    let symbols = p.symbols(
      state.active,
      tree_domain && state.segment is (Start | Dot),
    )
    work += (symbols.length() + 1) * state.active.length()
    if work > 12000000 {
      truncated = true
      head += 1
      continue
    }
    for c in symbols {
      guard advance_segment(state.segment, c, tree_domain) is Some(segment) else {
        continue
      }
      let next = if bound > 0 {
        p.length_step(state.active, c, length - level - 1, tail)
      } else {
        p.step(state.active, c)
      }
      if next.is_empty() {
        continue
      }
      let branches = if ends.is_empty() || next.length() < 2 {
        [next]
      } else if split_end >= 0 {
        split_positions(next, ends, split_end)
      } else {
        p.branches(next, ends, signatures)
      }
      for active in branches {
        let key = { active, segment, }
        if !visited.contains(key) {
          stored += active.length()
          if stored > 1500000 || nodes.length() >= budget {
            truncated = true
            break
          }
          visited[key] = true
          nodes.push({
            state: key,
            witness: None,
            parent: head,
            via: c,
            depth: nodes[head].depth + 1,
          })
        }
      }
      if truncated {
        break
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
  // Each signature is examined at most once per side.
  let chosen = Array::make(count, false)
  let mut suffix = empty_mask
  for i = count - 1; i >= 0; i = i - 1 {
    for mask in won[i] {
      let rest = mask & suffix
      let fallback = rest != empty_mask && p.actions[rest.ctz()]
      if fallback != p.actions[i] {
        chosen[i] = true
        suffix = suffix | rule_bit(i)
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
  // Replay the distinct signatures in BFS order with retained rows only.
  let keep = Array::make(count, "")
  let mut selected = empty_mask
  for i, kept in chosen {
    if kept {
      selected = selected | rule_bit(i)
    }
  }
  for mask in order {
    let index = signatures[mask]
    let (a, b, alt_a, alt_b) = winners(mask & selected, left_bits)
    if a >= 0 && keep[a] == "" && p.includes(a) != p.includes(alt_a) {
      keep[a] = p.trace(nodes, index)
    }
    if b >= 0 && keep[b] == "" && p.includes(b) != p.includes(alt_b) {
      keep[b] = p.trace(nodes, index)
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
    // Keep logical replay cost comparable with the public state budget.
    states: if seeded {
      replay_states
    } else {
      nodes.length()
    },
    cover: minimum_cover(result.changes, split, after.length()),
    basis: p.regression_basis(nodes, signatures, order),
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
