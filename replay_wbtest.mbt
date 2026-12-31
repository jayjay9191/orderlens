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
  assert_true(p.seed_fragments(nodes, 50000) > 0)
  assert_eq(nodes.length(), 8)
  for i in 1..<nodes.length() {
    assert_true(p.trace(nodes, i).length() >= 18)
  }
}

///|
test "short competing literals remain exact without admitting dot segments" {
  let left = "+**a????????????????b**"
  let right = "+**c????????????????d**"
  for small in ["x", "xy", ".x", "x?"] {
    for tree in [true, false] {
      let r = compare([left, "-**" + small + "**"], [right], tree_domain=tree)
      assert_eq(r.status, "different")
      assert_eq(r.added.length(), 18)
      assert_eq(r.removed.length(), 18)
      assert_true(r.states < 200)
    }
  }
}

///|
test "short dot and wildcard masks use the shortest legal segment" {
  for (part, width) in [(".", 2), ("..", 3), ("?", 1), (".?", 2), ("??", 2)] {
    for tree in [true, false] {
      let r = compare(
        ["+**a????????????????b**", "-**" + part + "**"],
        ["+**c????????????????d**"],
        tree_domain=tree,
      )
      assert_eq(r.status, "different")
      assert_eq(r.added.length(), 18)
      assert_eq(r.removed.length(), 18)
      let paths = r.basis.unwrap()
      assert_true(
        paths.any(x => x.length() == (if tree { width } else { part.length() })),
      )
      if tree {
        assert_false(paths.any(x => x == "." || x == ".."))
      }
    }
  }
}

///|
test "single star endpoints cover every sufficiently long single segment" {
  for tree in [true, false] {
    let r = compare(
      ["+*a????????????????a*", "-*?*"],
      ["+??*", "-*.."],
      tree_domain=tree,
    )
    assert_eq(r.status, "different")
    assert_eq(r.added.length(), 2)
    assert_eq(r.removed, "")
    let paths = r.basis.unwrap()
    assert_true(
      paths.any(p => {
        p.has_suffix("..") && p.length() == (if tree { 3 } else { 2 })
      }),
    )
  }
}

///|
test "long-run projection preserves both directions and all short combinations" {
  let long = "+*a????????????????a*"
  let r = compare([long, "-*.?"], ["+.*", "-*??"], tree_domain=true)
  assert_eq(r.status, "different")
  assert_eq(r.added.length(), 2)
  assert_eq(r.removed.length(), 18)
  assert_eq(r.basis.unwrap().length(), 8)
  // The other row cannot match before the proposed long row's
  // minimum width, so a failed run cannot certify its negative case.
  guard compile([long, "+*b????????????????b*"], true) is Some(p) else {
    fail("compile")
  }
  assert_true(p.split_owner(p.owners(), 20000) is None)
}

///|
test "long literal exceptions are checked against the projected wildcard" {
  let long = "+**a????????????????b**"
  let file = "assets/icons/placeholder.png"
  for tree in [false, true] {
    let r = compare([long, "-**.?"], ["+**x**", "-" + file], tree_domain=tree)
    assert_eq(r.status, "different")
    assert_eq(r.removed.length(), 18)
    assert_eq(r.added.length(), 1)
    assert_true(r.basis.unwrap().contains(file))
  }
}

///|
test "literal hits restore duplicate wildcard bits on every split run" {
  let file = "assets/a0123456789abcdefb"
  let long = "**a????????????????b**"
  let r = compare(
    ["+" + long, "-" + file],
    ["-" + file, "+" + long],
    tree_domain=true,
  )
  assert_eq(r.status, "different")
  assert_eq(r.removed, file)
  assert_eq(r.added, "")
  let paths = r.basis.unwrap()
  assert_eq(paths.length(), 2)
  assert_true(paths.contains(file))
  assert_eq(r.shadow_before, [1])
}

///|
test "segment projection requires a common orientation and preserves priority" {
  let first = ["+*a??????????b**", "+*c??????????d**", "+*e??????????f**"]
  let last = ["+**a??????????b*", "+**c??????????d*", "+**e??????????f*"]
  for tree_domain in [true, false] {
    for (rules, deny) in [(first, "-*a?**"), (last, "-**a?*")] {
      let r = compare(rules, [deny] + rules, tree_domain~)
      assert_eq(r.status, "different")
      assert_eq(r.removed.length(), 12)
      assert_eq(r.added, "")
      assert_eq(r.rollback.unwrap().forced, [0])
      let tiny = compare(rules, [deny] + rules, tree_domain~, budget=2)
      assert_eq(tiny.status, "limit")
      assert_true(tiny.basis is None)
    }
  }
  for
    rows in [
      first + last,
      first + ["+**a?**"],
      last + ["+a**"],
      first + ["+*a/b**"],
    ] {
    guard compile(rows, true) is Some(p) else { fail("compile") }
    assert_true(p.fragment_paths() is None)
  }
}

///|
test "moderate wildcard runs compete before any individual run is wide" {
  for
    q in ["???", "????", "?????", "??????", "???????", "????????", "?????????"] {
    let rows = ["ab", "cd", "ef", "gh", "ij"].map(pair => {
      "+*" + pair[0:1].to_owned() + q + pair[1:].to_owned() + "**"
    })
    for tree_domain in [false, true] {
      let r = compare(rows, ["-*a?**"] + rows, tree_domain~)
      assert_eq(r.status, "different")
      assert_eq(r.removed.length(), q.length() + 2)
      assert_eq(r.rollback.unwrap().forced, [0])
      assert_true(r.basis is Some(_))
    }
  }
}

///|
test "private endpoint permutations and filler jumps agree with single steps" {
  let pairs = [
    "ab", "cd", "ef", "gh", "ij", "kl", "mn", "op", "qr", "st", "uv", "wx",
  ]
  for
    (q, n) in [
      ("???", 6),
      ("???", 11),
      ("?????", 12),
      ("???", 10),
      ("????", 8),
      ("?????", 9),
      ("??????", 8),
      ("??????????", 10),
      ("????????????????", 10),
    ] {
    let rows = pairs[:n]
      .to_owned()
      .map(t => "+*" + t[0:1].to_owned() + q + t[1:].to_owned() + "**")
    let changed = ["-*a?**"] + rows
    let r = compare(rows, changed, tree_domain=true)
    assert_eq(r.status, "different")
    assert_eq(r.removed.length(), q.length() + 2)
    assert_eq(r.rollback.unwrap().forced, [0])
    assert_true(r.states <= 20000)
    guard compile(rows + changed, true) is Some(p) else { fail("compile") }
    let nodes : Array[Node] = []
    assert_eq(p.seed_fragments(nodes, 20000), r.states)
    // A match of the ab row forces the a? row. Exclude the all-zero mask.
    assert_eq(nodes.length(), 3 * (1 << (n - 1)) - 1)
    for node in nodes {
      let mut active = p.initial()
      let chars = node.witness.unwrap().to_array()
      if p.reversed {
        chars.rev_in_place()
      }
      for c in chars {
        active = p.step(active, c)
      }
      if n > 10 {
        assert_true(p.matches(active) == p.matches(node.state.active))
      } else {
        assert_true(active == node.state.active)
      }
    }
    let denied : Array[Node] = []
    assert_eq(p.seed_fragments(denied, r.states - 1), 0)
    assert_true(denied.is_empty())
  }
}

///|
test "multiple short guards cover every closed subset in either direction" {
  let pairs = ["ab", "cd", "ef", "gh", "ij", "kl"]
  for flip in [false, true] {
    let rules = pairs.map(t => {
      "+*" + t[0:1].to_owned() + "??" + t[1:].to_owned() + "**"
    })
    let extra = if flip {
      ["-*?b**", "-*?d**", "-*?f**"]
    } else {
      ["-*a?**", "-*c?**", "-*e?**"]
    }
    let changed = extra + rules
    guard compile(rules + changed, true) is Some(p) else { fail("compile") }
    let nodes = []
    assert_eq(p.packed_pairs(nodes, 215), 0)
    assert_true(nodes.is_empty())
    assert_eq(p.packed_pairs(nodes, 216), 216)
    let seen : Map[RuleMask, Bool] = Map([])
    let mut depth = 0
    for node in nodes {
      let mut active = p.initial()
      let chars = node.witness.unwrap().to_array()
      assert_true(chars.length() >= depth)
      depth = chars.length()
      if p.reversed {
        chars.rev_in_place()
      }
      for c in chars {
        active = p.step(active, c)
      }
      let mask = p.matches(active)
      assert_true(mask == p.matches(node.state.active) && !seen.contains(mask))
      seen[mask] = true
    }
    assert_eq(seen.length(), 215)
    let r = compare(rules, changed, tree_domain=true)
    assert_eq(r.rollback.unwrap().forced, [0, 1, 2])
  }
}
