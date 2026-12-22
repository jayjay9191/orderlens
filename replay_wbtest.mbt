///|
test "fragment replay retains only terminal witnesses" {
  let rules = [
    "+**a????????????????a**", "-**c????????????????d**", "+**e????????????????f**",
  ]
  guard compile(rules, true) is Some(p) else { fail("compile") }
  let root : Node = {
    state: { active: p.initial(), segment: Start, },
    witness: None,
    parent: -1,
    via: '/',
    depth: 0,
  }
  let nodes = [root]
  assert_true(p.seed_fragments(nodes, 50000))
  assert_eq(nodes.length(), 8)
  for i in 1..<nodes.length() {
    assert_true(p.trace(nodes, i).length() >= 18)
  }
}
