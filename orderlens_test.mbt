///|
test "first match wins and a catch-all shadows later filters" {
  let r = @orderlens.compare(["-build/**", "+**"], ["+**", "-build/**"])
  assert_eq(r.status, "different")
  assert_eq(r.witness, "build/a")
  assert_true(!r.before_included && r.after_included)
  assert_eq(r.shadow_after, [1])
  assert_eq(r.shadow_before, [])
}

///|
test "joint shadow, not just pairwise subsumption" {
  let r = @orderlens.compare(["+a", "-a?*", "+a*"], ["+a"])
  assert_eq(r.status, "equivalent")
  assert_eq(r.shadow_before, [2])
}

///|
test "wildcards and hierarchy" {
  assert_eq(@orderlens.compare(["+*"], ["+**"]).witness, "a/a")
  assert_eq(@orderlens.compare(["+?"], ["+*"]).witness, "aa")
  assert_eq(@orderlens.compare(["+a/**/b"], []).witness, "a/a/b")
  assert_eq(
    @orderlens.compare(["+src/*.mbt"], ["+src/**.mbt"]).witness,
    "src/a/.mbt",
  )
}

///|
test "empty segments are not paths; a matching deny is reachable" {
  let r = @orderlens.compare(["-/a", "+a/", "+a//b", "-a"], [])
  assert_eq(r.status, "equivalent")
  assert_eq(r.shadow_before, [0, 1, 2])
  assert_eq(@orderlens.compare([], []).status, "equivalent")
}

///|
test "do not conflate a budget cutoff with equivalence" {
  assert_eq(@orderlens.compare(["+**"], [], budget=1).status, "limit")
  let r = @orderlens.compare(["+a*", "-a*b"], [], budget=2)
  assert_eq(r.status, "different_partial")
  assert_eq(r.witness, "a")
  assert_eq(r.shadow_before, [])
}

///|
test "invalid pattern syntax and bounds" {
  for rule in ["+", "bad", "-***", "+[x]", "+馃悎"] {
    assert_eq(@orderlens.compare([rule], []).status, "invalid")
  }
  assert_eq(@orderlens.compare(Array::make(257, "+a"), []).status, "invalid")
  assert_eq(@orderlens.compare([], [], budget=0).status, "invalid")
}

///|
test "witness can be longer than sampled file lists" {
  let path = "lib/alpha/examples/a-very-deep-directory/sample.mbt"
  let r = @orderlens.compare([], ["+" + path])
  assert_eq(r.witness, path)
  assert_eq(r.before, -1)
  assert_eq(r.after, 0)
}

///|
test "synthesize a shortest regression fixture per reachable rule" {
  let r = @orderlens.compare(["-a", "+a*", "+a?"], ["-**"])
  assert_eq(r.examples_before, ["a", "aa", ""])
  assert_eq(r.examples_after, ["a"])
  assert_eq(r.shadow_before, [2])
}

///|
test "overlapping star paths do not multiply active positions" {
  let r = @orderlens.compare(["+*a*"], ["+*a*"], budget=8)
  assert_eq(r.status, "equivalent")
  assert_true(r.states <= 4)
  assert_eq(r.examples_before, ["a"])
}

///|
test "pending shortest differences survive budget exhaustion" {
  let r = @orderlens.compare(["+a", "+b"], [], budget=2)
  assert_eq(r.status, "different_partial")
  assert_eq(r.witness, "a")
}

///|
test "separate expansion, contraction and incomparable policies" {
  let r = @orderlens.compare(["+src/**"], ["+lib/**"])
  assert_eq(r.added, "lib/a")
  assert_eq(r.removed, "src/a")
  let expand = @orderlens.compare(["+*"], ["+**"])
  assert_eq(expand.added, "a/a")
  assert_eq(expand.removed, "")
  let narrow = @orderlens.compare(["+**"], ["+*"])
  assert_eq(narrow.removed, expand.added)
  assert_eq(narrow.added, "")
}

///|
test "manifest distinguishes affected paths and rejects unsupported suffixes" {
  let r = @orderlens.audit(["+src/**"], ["+doc/**"], [
    "src/a", "doc/b", "README",
  ]).unwrap()
  assert_eq(r.added, ["doc/b"])
  assert_eq(r.removed, ["src/a"])
  assert_eq(r.unchanged, 1)
  for path in ["", "/a", "a/", "a//b", "unmatched/file name"] {
    assert_true(@orderlens.audit(["+a"], [], [path]) is None)
  }
}

///|
test "inactive literals no longer exhaust work for a small active alphabet" {
  let rules = [
    "+**a?????????????", "+**a?????????????", "+zabcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-",
  ]
  let r = @orderlens.compare(rules, [])
  assert_eq(r.status, "different")
  assert_eq(r.removed.length(), 14)
  assert_eq(r.shadow_before, [1])
}

///|
test "individual deletion has a shortest witness independent of reachability" {
  let r = @orderlens.compare(["+a", "+**", "-b"], ["-a", "+a*", "-**"])
  assert_eq(r.deletion_before, ["", "b", ""])
  assert_eq(r.deletion_after, ["a", "aa", ""])
  assert_eq(r.examples_before[0], "a")
  assert_eq(@orderlens.compare(["+a", "+a"], []).deletion_before, ["", ""])
  assert_eq(@orderlens.compare(["+a", "+b"], [], budget=2).deletion_before, [])
}

///|
test "blockers distinguish joint coverage, partial overlap and impossible paths" {
  let r = @orderlens.compare(["+a", "+a", "-a*"], ["-a", "+a?*", "+a*", "+/b"])
  assert_eq(r.blockers_before, [[], [0], [0]])
  assert_eq(r.blockers_after, [[], [], [0, 1], []])
  assert_eq(r.shadow_after, [2, 3])
  assert_eq(r.shadow_before, [1])
  assert_eq(@orderlens.compare(["+a", "+b"], [], budget=2).blockers_before, [])
}

///|
test "per-rule impact counts respect duplicates and fallbacks on either side" {
  let r = @orderlens.audit(["+a", "+**"], ["-a", "+**"], [
    "a", "a", "b", "c", "x/y",
  ]).unwrap()
  assert_eq(r.deletion_counts_before, [0, 3])
  assert_eq(r.deletion_counts_after, [2, 3])
  assert_eq(r.removed, ["a", "a"])
  assert_eq(@orderlens.audit([], ["+**"], []).unwrap().deletion_counts_after, [
    0,
  ])
}

///|
test "joint reduction keeps one duplicate and a necessary exception" {
  let r = @orderlens.compare(["+src/**", "+src/**", "+docs/**"], [
    "-tmp/**", "-tmp/**", "+**", "-**",
  ])
  assert_eq(r.keep_before, ["src/a", "", "docs/a"])
  assert_eq(r.keep_after, ["tmp/a", "", "a", ""])
  assert_eq(r.deletion_before, ["", "", "docs/a"])
  let small = @orderlens.compare(["+a", "+b"], [], budget=2)
  assert_eq(small.status, "different_partial")
  assert_eq(small.keep_before, [])
  assert_eq(@orderlens.compare(["+***"], []).keep_before, [])
}

///|
test "reverse reduction uses the final suffix, not the next original match" {
  let r = @orderlens.compare(["+a", "+?", "-b", "+b"], ["-a", "+a", "-?"])
  assert_eq(r.keep_before, ["", "a", "", ""])
  assert_eq(r.keep_after, ["", "", ""])
  let shorter = @orderlens.compare(["+?", "+**"], [])
  assert_eq(shorter.keep_before, ["", "a"])
}

///|
test "shortest change per winner pair including both default edges" {
  let before = ["-build/**", "-tmp/**", "+docs/**", "+src/**"]
  let after = ["+build/**", "+tmp/**", "+lib/**", "+src/**"]
  let r = @orderlens.compare(before, after)
  assert_eq(r.changes.length(), 4)
  assert_eq(r.changes.map(c => c.path), ["lib/a", "tmp/a", "docs/a", "build/a"])
  assert_eq(r.changes.map(c => c.before), [-1, 1, 2, 0])
  assert_eq(r.changes.map(c => c.after), [2, 1, -1, 0])
  assert_eq(r.changes.map(c => c.included), [true, true, false, true])
  let m = @orderlens.audit(before, after, [
    "build/x", "build/x", "lib/a", "docs/a", "src/a", "other",
  ]).unwrap()
  assert_eq(m.changed_counts[1][1], 2)
  assert_eq(m.changed_counts[0][3], 1)
  assert_eq(m.changed_counts[3][0], 1)
  assert_eq(m.changed_counts[2][2], 0)
  assert_eq(m.unchanged, 2)
}

///|
test "different winners with identical actions are not changes" {
  let r = @orderlens.compare(["+a", "+**"], ["+**"])
  assert_eq(r.changes.length(), 0)
  let partial = @orderlens.compare(["+a", "+b"], [], budget=2)
  assert_eq(partial.status, "different_partial")
  assert_eq(partial.changes.map(c => c.path), ["a"])
}

///|
test "prefix cache survives backtracking, dead branches, duplicates and strict validation" {
  let paths = ["ab/c", "ab", "ab/d", "a", "a/b", "a/b", "ab/d/e", "x", "x/yz"]
  let rules = ["+ab", "+ab/d", "+a/*"]
  let m = @orderlens.audit(rules, [], paths).unwrap()
  assert_eq(m.removed, ["ab", "ab/d", "a/b", "a/b"])
  assert_eq(m.unchanged, 5)
  for bad in ["x/yz?", "x/yz馃悎", "ab/c//d", "ab/d/"] {
    assert_true(@orderlens.audit(rules, [], paths + [bad]) is None)
  }
  let long = String::from_array(Array::make(4096, 'a'))
  assert_eq(
    @orderlens.audit(["+*"], [], [long, long, "a"]).unwrap().removed.length(),
    3,
  )
}

///|
test "reverse inventory preserves row order and rejects invalid shared suffixes" {
  let rules = ["-private/**", "+**b??.zip"]
  let paths = ["private/b12.zip", "b12.zip", "x/b12.zip", "b12.zip", "a12.zip"]
  let m = @orderlens.audit([], rules, paths).unwrap()
  assert_eq(m.added, ["b12.zip", "x/b12.zip", "b12.zip"])
  assert_eq(m.deletion_counts_after, [1, 3])
  for bad in ["?a12.zip", "馃悎a12.zip", "a//a12.zip"] {
    assert_true(@orderlens.audit([], rules, paths + [bad]) is None)
  }
}

///|
test "minimum cover must rematch aa to cover the default and both old rules" {
  let r = @orderlens.compare(["+a?", "+ba"], ["-?a"])
  assert_eq(r.changes.length(), 3)
  let cases = r.cover.map(i => r.changes[i])
  assert_eq(cases.length(), 2)
  assert_true(cases.any(c => c.before == 0 && c.after == -1))
  assert_true(cases.any(c => c.before == 1 && c.after == 0))
  assert_eq(@orderlens.compare(["+**"], ["+**"]).cover, [])
  assert_eq(@orderlens.compare(["+a", "+b"], [], budget=2).cover, [])
}

///|
test "cover includes unmatched endpoints on either side and both directions" {
  let r = @orderlens.compare(["+a", "+b"], ["+c", "+d"])
  assert_eq(r.cover.map(i => r.changes[i].path), ["a", "b", "c", "d"])
}

///|
test "a shadowed rule can replace three earlier winners without reordering" {
  let a = [
    "+src/generated/public.mbt", "-src/generated/**", "-src/**_test.mbt", "+src/*.mbt",
    "+src/*/*.mbt", "+src/*/*/**.mbt", "+src/**.mbt", "+LICENSE",
  ]
  let b = [
    "+src/generated/public.mbt", "-src/generated/**", "-src/**_test.mbt", "+src/**.mbt",
    "+LICENSE",
  ]
  let r = @orderlens.compare(a, b)
  assert_eq(r.status, "equivalent")
  assert_eq(r.shadow_before, [6])
  assert_true(r.optimal_before && r.optimal_after)
  assert_eq(r.keep_before.map(x => x != ""), [
    true, true, true, false, false, false, true, true,
  ])
  let limited = @orderlens.compare(a, b, reduction_budget=1)
  assert_eq(limited.status, "equivalent")
  assert_true(!limited.optimal_before)
  assert_eq(limited.keep_before.map(x => x != ""), [
    true, true, true, true, true, true, false, true,
  ])
}

///|
test "reduction can use the high bit and never optimizes partial graphs" {
  let prefix = Array::make(61, "-/x")
  let r = @orderlens.compare(prefix, ["+a", "+a?*", "+a*"])
  assert_true(r.optimal_before && r.optimal_after)
  assert_eq(r.keep_after, ["", "", "a"])
  let small = @orderlens.compare(["+a", "+b"], [], budget=2)
  assert_true(!small.optimal_before && !small.optimal_after)
  assert_eq(small.keep_before, [])
}

///|
test "regression paths retain shadowed intersections and respect cutoffs" {
  let r = @orderlens.compare(["+**", "-a*"], ["+**", "-*b"])
  assert_eq(r.status, "equivalent")
  let paths = r.basis.unwrap()
  assert_eq(paths.length(), 4)
  assert_true(paths.contains("ab"))
  assert_true(@orderlens.compare(["+a", "+b"], [], budget=2).basis is None)
  let left = "abcdefghijklmnop".to_array().map(c => "+" + c.to_string() + "*")
  let right = "ABCDEFGHIJKLMNOP".to_array().map(c => "-*" + c.to_string())
  let big = @orderlens.compare(left, right)
  assert_true(big.optimal_before && big.basis is None)
}

///|
test "forced rollback includes shadowed rows and detects lost exceptions" {
  let before = ["+dist/public/**", "-dist/**", "+**"]
  let after = ["+dist/**", "-dist/public/**"] + before
  let repair = @orderlens.compare(before, after, reduction_budget=0).rollback.unwrap()
  assert_eq(repair.forced, [0, 1])
  assert_eq(repair.witnesses, ["dist/a", "dist/public/a"])
  assert_eq(repair.uncovered, "")
  assert_true(@orderlens.compare(before, after, budget=2).rollback is None)
  assert_true(@orderlens.compare([], ["+***"]).rollback is None)
}

///|
test "rollback retains redundant rules and visits bit 63 without shift wrap" {
  let redundant = Array::make(63, "-a")
  let r = @orderlens.compare([], redundant + ["+b"]).rollback.unwrap()
  assert_eq(r.forced, [63])
  assert_eq(r.witnesses, ["b"])
  assert_eq(r.uncovered, "")
  let empty = @orderlens.compare(redundant + ["+b"], []).rollback.unwrap()
  assert_eq(empty.uncovered, "b")
  let same = @orderlens.compare(["+a"], ["+a", "+a"]).rollback.unwrap()
  assert_eq(same.forced, [])
  assert_eq(same.uncovered, "")
}

///|
test "strict inventories are validated before filtering, in either order" {
  for
    paths in [
      ["src", "src.0", "src/a"],
      ["src/a/", "src"],
      ["src/", "src"],
      ["src/a", "src/a"],
      ["src/", "src/", "src/a"],
      ["src/a", "../"],
      ["src/a", "src//"],
      ["src/a", "src/.."],
      ["src/a", "x y/"],
      ["src/"],
      [],
    ] {
    assert_true(@orderlens.audit_tree([], [], paths) is Err(_))
    paths.rev_in_place()
    assert_true(@orderlens.audit_tree([], [], paths) is Err(_))
  }
  let files = ["src/z", "src/", "src.0", "src/inner/", "src/a"]
  guard @orderlens.audit_tree([], ["+src/**"], files) is Ok(r) else {
    fail("valid tree")
  }
  assert_eq(r.added, ["src/z", "src/a"])
  assert_eq(r.unchanged, 1)
  assert_eq(@orderlens.audit([], [], ["a", "a"]).unwrap().unchanged, 2)
}

///|
test "file witnesses can be replayed; dot segments never hide real changes" {
  for pattern in ["+.", "+..", "+./src", "+a/./b", "+**/../**", "+**/.."] {
    let report = @orderlens.compare([], [pattern], tree_domain=true)
    assert_eq(report.status, "equivalent")
    assert_eq(report.shadow_after, [0])
    assert_eq(report.keep_after, [""])
    assert_eq(report.rollback.unwrap().forced, [])
    assert_eq(report.basis, Some([]))
  }
  assert_eq(@orderlens.compare([], ["+.*"]).added, ".")
  for
    (pattern, n) in [
      ("+.*", 2),
      ("+..*", 3),
      ("+...", 3),
      ("+a/.*", 4),
      ("+src/.git/**", 10),
    ] {
    let report = @orderlens.compare([], [pattern], tree_domain=true)
    assert_eq(report.added.length(), n)
    guard @orderlens.audit_tree([], [pattern], [report.added]) is Ok(real) else {
      fail(pattern)
    }
    assert_eq(real.added, [report.added])
    assert_eq(report.rollback.unwrap().witnesses, [report.added])
  }
}

///|
test "file search separates dot from the remaining ordinary characters" {
  // Dot sorts before the remaining ordinary choices. Splitting it
  // out is necessary to find a usable one-character name.
  let all = "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ_"
  let before = all.to_array().map(c => "+" + c.to_string())
  let report = @orderlens.compare(before, ["+?"], tree_domain=true)
  assert_eq(report.added, "-")
  assert_eq(report.status, "different")
  assert_eq(@orderlens.compare(before, ["+?"]).added, ".")
  let capped = @orderlens.compare([], ["+.*"], tree_domain=true, budget=2)
  assert_eq(capped.status, "limit")
  assert_true(capped.rollback is None)
}

///|
test "duplicate patterns share transitions, never priority or polarity" {
  let allow = "+**a?????????????"
  let deny = "-**a?????????????"
  let a = [deny] + Array::make(31, allow)
  let b = Array::make(32, allow)
  let r = @orderlens.compare(a, b, tree_domain=true)
  assert_eq(r.status, "different")
  assert_eq(r.witness.length(), 14)
  assert_eq((r.before, r.after), (0, 0))
  assert_eq(r.blockers_before[31], [0])
  assert_eq(r.blockers_after[31], [0])
  assert_eq(r.rollback.unwrap().forced.length(), 32)
  assert_eq(r.basis.unwrap(), [r.witness])
  assert_eq(r.deletion_before[0], r.witness)
  assert_eq(r.deletion_after[0], "")
  assert_true(r.optimal_before && r.optimal_after)
  let m = @orderlens.audit(a, b, [r.witness]).unwrap()
  assert_eq(m.deletion_counts_before[0], 1)
  assert_eq(m.deletion_counts_after[0], 0)
  let left = @orderlens.compare(a + b, [], tree_domain=true)
  assert_eq(left.status, "equivalent")
  assert_eq(left.blockers_before[63], [0])
}

///|
test "partition names use literal percent and equals without URI decoding" {
  let old = ["-**/kind=*%*/*.parquet", "+**.parquet"]
  let new = ["+**.parquet"]
  let paths = [
    "data/kind=100%25/item.parquet", "data/kind=%2F/item.parquet", "data/kind=abc/item.parquet",
    "data/kind=/item.parquet",
  ]
  guard @orderlens.audit_tree(old, new, paths) is Ok(delta) else {
    fail("partition inventory must be accepted")
  }
  assert_eq(delta.added, paths[:2].to_owned())
  assert_eq(delta.unchanged, 2)
  let report = @orderlens.compare(old, new, tree_domain=true)
  assert_eq(report.added, "a/kind=%/.parquet")
  assert_eq(report.removed, "")
}

///|
test "file and directory errors identify the original row before sorting" {
  for bad in ["bad name", "bad name/", "x/caf茅", "x/?", "x/馃悎"] {
    guard @orderlens.audit_tree([], ["+**"], ["z", "dir/", bad, "a"]) is Err(e) else {
      fail("unsupported path accepted")
    }
    assert_eq(e.error, "path")
    assert_eq(e.row, 2)
    assert_eq(e.other, -1)
  }
}

///|
test "an unbounded tail absorbs redundant starts, a fixed tail does not" {
  for tree_domain in [false, true] {
    let r = @orderlens.compare(
      [],
      ["+**a????????????????*.zip"],
      tree_domain~,
      budget=256,
    )
    assert_eq(r.status, "different")
    assert_eq(r.added.length(), 21)
    let proof = @orderlens.compare(
      ["+**a????????????????*.zip"],
      ["+**a*????????????????.zip"],
      tree_domain~,
      budget=256,
    )
    assert_eq(proof.status, "equivalent")
  }
  let g = @orderlens.audit([], ["+**a??.zip"], [
    "aabb.zip", "abbb.zip", "a/bc.zip",
  ]).unwrap()
  assert_eq(g.added, ["aabb.zip"])
}

///|
test "impossible path segments cannot consume the search budget" {
  for bad in ["./x", "x/.", "../x", "x/..", "x/../file", "x/./file"] {
    assert_eq(@orderlens.compare([], ["+" + bad]).added, bad)
    assert_eq(
      @orderlens.compare([], ["+" + bad], tree_domain=true).status,
      "equivalent",
    )
  }
  for suffix in ["/../file", "/./index.js", "//file", "/", "/..", "/."] {
    let dead = "+**a????????????????" + suffix
    let r = @orderlens.compare([dead], [dead, "+x"], tree_domain=true, budget=8)
    assert_eq(r.status, "different")
    assert_eq(r.added, "x")
    assert_eq(r.after, 1)
    assert_eq(r.examples_after, ["", "x"])
    assert_eq(r.keep_after, ["", "x"])
  }
  for valid in ["+.env", "+a/...", "+a/..?", "+a/**./x"] {
    assert_eq(
      @orderlens.compare([], [valid], tree_domain=true).status,
      "different",
    )
  }
  for bad in ["+***//x", "+../x ", "+//***"] {
    assert_eq(@orderlens.compare([], [bad], tree_domain=true).status, "invalid")
  }
}

///|
test "suffix search restores forward proof paths in both domains" {
  let name = "+**b????????????????.zip"
  for tree_domain in [true, false] {
    let report = @orderlens.compare(
      ["+note"],
      ["+note", name, name],
      tree_domain~,
      budget=128,
    )
    assert_eq(report.status, "different")
    assert_true(report.states < 128)
    assert_eq(report.added, "baaaaaaaaaaaaaaaa.zip")
    assert_eq(report.examples_after, ["note", report.added, ""])
    assert_eq(report.shadow_after, [2])
    assert_eq(report.rollback.unwrap().witnesses, [report.added, report.added])
    assert_eq(report.keep_after.filter(x => x != ""), ["note", report.added])
    assert_eq(
      @orderlens.compare([name], [name, name], tree_domain~, budget=128).status,
      "equivalent",
    )
    let delta = @orderlens.audit(
      ["+note"],
      ["+note", name],
      report.basis.unwrap(),
    ).unwrap()
    assert_eq(delta.added, [report.added])
    assert_eq(delta.unchanged, 1)
  }
}

///|
test "mixed prefix and suffix preserve priority and deletion proofs" {
  let rule = "+src/?/**b????????????????.zip"
  let deny = "-src/?/**b????????????????.zip"
  for tree_domain in [false, true] {
    let r = @orderlens.compare(
      [deny, rule],
      [rule, deny],
      tree_domain~,
      budget=256,
    )
    assert_eq(r.status, "different")
    assert_eq(r.added, "src/a/baaaaaaaaaaaaaaaa.zip")
    assert_eq(r.before, 0)
    assert_eq(r.after, 0)
    assert_eq(r.shadow_before, [1])
    assert_eq(r.shadow_after, [1])
    assert_eq(r.deletion_before[0], r.added)
    assert_eq(r.rollback.unwrap().forced, [0])
    assert_eq(
      @orderlens.compare([rule], [rule, rule], tree_domain~, budget=256).status,
      "equivalent",
    )
  }
}

///|
test "internal wildcard directory keeps the shortest rollback proof" {
  for
    (rule, witness) in [
      ("+**b????????????????/file*", "baaaaaaaaaaaaaaaa/file"),
      ("+*elif/????????????????b**", "elif/aaaaaaaaaaaaaaaab"),
    ] {
    for tree_domain in [true, false] {
      let r = @orderlens.compare([], [rule], tree_domain~, budget=128)
      assert_eq(r.status, "different")
      assert_eq(r.added, witness)
      let rollback = r.rollback.unwrap()
      assert_eq(rollback.forced, [0])
      assert_eq(rollback.witnesses, [witness])
      assert_eq(@orderlens.audit([], [rule], [witness]).unwrap().added, [
        witness,
      ])
      assert_eq(
        @orderlens.compare([rule], [rule], tree_domain~, budget=128).status,
        "equivalent",
      )
    }
  }
}

///|
test "directory separator resets competing starts even after a tree star" {
  let rules = ["+**/b????????????????????.zip", "+????????????????c**"]
  for tree_domain in [true, false] {
    let r = @orderlens.compare([], rules, tree_domain~, budget=256)
    assert_eq(r.status, "different")
    assert_eq(r.added, "aaaaaaaaaaaaaaaac")
    assert_eq(r.rollback.unwrap().forced, [0, 1])
    assert_eq(
      @orderlens.compare(rules, rules, tree_domain~, budget=256).status,
      "equivalent",
    )
    assert_eq(
      @orderlens.compare(rules, [], tree_domain~, budget=256).removed,
      r.added,
    )
  }
}

///|
test "opposed anchors preserve intersections, priority and budget uncertainty" {
  for star in ["*", "**"] {
    let a = "+" + star + "a????????????????"
    let b = "+????????????????b" + star
    for tree_domain in [true, false] {
      let r = @orderlens.compare([a], [b], tree_domain~)
      assert_eq(r.status, "different")
      assert_eq(r.added.length(), 17)
      assert_eq(r.removed.length(), 17)
      let paths = r.basis.unwrap()
      assert_eq(paths.length(), 3)
      let check = @orderlens.audit([a], [b], paths).unwrap()
      assert_eq(check.added, [r.added])
      assert_eq(check.removed, [r.removed])
      assert_eq(check.unchanged, 1)
      assert_eq(
        @orderlens.compare([a, b], [b, a], tree_domain~).status,
        "equivalent",
      )
      assert_eq(
        @orderlens.compare([], [a, b], tree_domain~).rollback.unwrap().forced,
        [0, 1],
      )
      let small = @orderlens.compare([a], [b], tree_domain~, budget=5)
      assert_eq(small.status, "limit")
      assert_true(small.rollback is None)
    }
  }
}

///|
test "length layers keep exact rows, tree exclusions and partial proofs separate" {
  let fixed = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let rules = [
    "+*b????????????",
    "+?????????????c**",
    "+.",
    "+..",
    "+x/*",
    "+" + fixed,
  ]
  for tree_domain in [true, false] {
    let r = @orderlens.compare([], rules, tree_domain~)
    assert_eq(r.status, "different")
    assert_eq(r.examples_after[5], fixed)
    assert_eq(r.shadow_after, if tree_domain { [2, 3] } else { [] })
    assert_eq(r.added.length(), if tree_domain { 3 } else { 1 })
    let partial = @orderlens.compare(
      [],
      rules,
      tree_domain~,
      budget=r.states - 1,
    )
    assert_eq(partial.status, "different_partial")
    assert_eq(partial.added, r.added)
    assert_true(partial.basis is None && partial.rollback is None)
    assert_eq(
      @orderlens.compare([], rules, tree_domain~, budget=r.states).status,
      "different",
    )
  }
}

///|
test "split independent multi-star branches only after competing rows settle" {
  let body = "**a????????????????b**"
  let hit = "aaaaaaaaaaaaaaaaab"
  for tree_domain in [true, false] {
    let r = @orderlens.compare(
      ["-" + body, "+" + body],
      ["+" + body],
      tree_domain~,
      budget=512,
    )
    assert_eq(r.status, "different")
    assert_eq(r.added, hit)
    assert_eq(r.shadow_before, [1])
    assert_eq(r.rollback.unwrap().forced, [0])
    let pair = @orderlens.compare(
      ["+src/" + body],
      ["+lib/" + body],
      tree_domain~,
      budget=512,
    )
    assert_eq(pair.removed, "src/" + hit)
    assert_eq(pair.added, "lib/" + hit)
    let covered = @orderlens.compare(
      ["+**"],
      ["-" + body, "+**"],
      tree_domain~,
      budget=512,
    )
    assert_eq(covered.status, "different")
    assert_eq(covered.removed, hit)
    assert_eq(covered.basis.unwrap().length(), 2)
    assert_eq(covered.rollback.unwrap().forced, [0])
    assert_eq(
      @orderlens.compare(["+" + body], ["+" + body], tree_domain~, budget=512).status,
      "equivalent",
    )
  }
}

///|
test "floating fragments use shortest compatible overlap and forced containment" {
  let a = "**a????????????????b**"
  let b = "**c????????????????d**"
  for tree_domain in [true, false] {
    let r = @orderlens.compare(["+" + a], ["+" + b], tree_domain~, budget=128)
    assert_eq(r.status, "different")
    let paths = r.basis.unwrap()
    assert_eq(paths.map(x => x.length()), [18, 18, 19])
    let audit = @orderlens.audit(["+" + a], ["+" + b], paths).unwrap()
    assert_eq(audit.added, [r.added])
    assert_eq(audit.removed, [r.removed])
    assert_eq(audit.unchanged, 1)
    let nested = "**xa????????????????by**"
    let c = @orderlens.compare(
      ["+" + a],
      ["+" + nested],
      tree_domain~,
      budget=128,
    )
    assert_eq(c.added, "")
    assert_eq(c.removed.length(), 18)
    assert_eq(c.basis.unwrap().map(x => x.length()), [18, 20])
    let high = Array::make(63, "-" + a)
    let h = @orderlens.compare(high, ["+" + b], tree_domain~, budget=128)
    assert_eq(h.added.length(), 18)
    assert_eq(h.rollback.unwrap().forced, [0])
  }
}

///|
test "joint floating fragments preserve all masks, precedence and length bounds" {
  let rules = [
    "+**a????????????????b**", "-**c????????????????d**", "+**e????????????????f**",
    "-**g????????????????h**", "+**i????????????????j**", "-**k????????????????l**",
  ]
  for tree_domain in [true, false] {
    let r = @orderlens.compare(rules, rules.rev(), tree_domain~)
    assert_eq(r.status, "different")
    let paths = r.basis.unwrap()
    assert_eq(paths.length(), 63)
    assert_eq(paths.filter(x => x.length() == 18).length(), 6)
    assert_eq(paths.filter(x => x.length() == 19).length(), 15)
    assert_eq(paths.filter(x => x.length() == 23).length(), 1)
    assert_eq(r.added.length(), 19)
    assert_eq(r.removed.length(), 19)
    assert_eq(
      @orderlens.compare(rules, rules, tree_domain~).status,
      "equivalent",
    )
    let limited = @orderlens.compare(rules, [], tree_domain~, budget=16)
    assert_eq(limited.status, "limit")
    assert_true(limited.basis is None && limited.rollback is None)
  }
}

///|
test "forced subfragments cannot create impossible joint signatures" {
  let small = "**a????????????????b**"
  let big = "**xa????????????????by**"
  let other = "**c????????????????d**"
  let r = @orderlens.compare(
    ["+" + small],
    ["+" + big, "+" + other],
    tree_domain=true,
  )
  assert_eq(r.status, "different")
  assert_eq(r.basis.unwrap().length(), 5)
  assert_eq(r.added.length(), 18)
  assert_eq(r.removed.length(), 18)
  let shadow = @orderlens.compare([], ["-" + small, "+" + big, "+" + other])
  assert_eq(shadow.shadow_after, [1])
}

///|
test "prefix suffix and floating fragments compete at fixed endpoints" {
  let rows = [
    "+a????????????????b**", "-**c????????????????d", "+**e????????????????f**",
    "-**g????????????????h**",
  ]
  for tree_domain in [true, false] {
    let r = @orderlens.compare(rows, rows.rev(), tree_domain~)
    assert_eq(r.status, "different")
    let paths = r.basis.unwrap()
    assert_eq(paths.length(), 15)
    for width in 18..<=21 {
      assert_eq(
        paths.filter(p => p.length() == width).length(),
        [4, 6, 4, 1][width - 18],
      )
    }
    assert_eq(r.added.length(), 19)
    assert_eq(r.removed.length(), 19)
    let tight = @orderlens.compare(rows, rows.rev(), tree_domain~, budget=16)
    assert_eq(tight.status, "limit")
    assert_true(tight.basis is None)
    let clash = @orderlens.compare(
      [],
      rows + ["+z????????????????b**"],
      tree_domain~,
    )
    assert_eq(clash.basis.unwrap().length(), 23)
  }
}

///|
test "equal minimum prefix and floating witnesses do not prove equivalence" {
  let r = @orderlens.compare(["+a????????????????b**"], [
    "+**a????????????????b**",
  ])
  assert_eq(r.status, "different")
  assert_eq(r.added.length(), 19)
  assert_eq(r.removed, "")
  assert_eq(r.basis.unwrap().length(), 2)
}

///|
test "a shared fragment must sometimes move off an endpoint" {
  let part = "a????????????????b"
  for star in ["*", "**"] {
    let free = star + part + star
    for pin in [part + star, star + part] {
      let rules = [
        "+" + pin,
        "-" + free,
        "+" + star + "c????????????????d" + star,
      ]
      for tree_domain in [true, false] {
        let r = @orderlens.compare(rules, rules.rev(), tree_domain~)
        assert_eq(r.status, "different")
        assert_eq(r.basis.unwrap().length(), 5)
        assert_eq(r.added.length(), 19)
        assert_eq(r.removed.length(), 18)
      }
    }
  }
}

///|
test "each terminal word and every side split preserves the winning row" {
  for
    split in [0, 1, 63, 64, 65, 80, 127, 128, 129, 140, 191, 192, 193, 255, 256] {
    let left = Array::make(split, "-z")
    let right = Array::make(256 - split, "-z")
    if split > 0 {
      left[split - 1] = "+a"
    }
    if split < 256 {
      right[255 - split] = "+b"
    }
    let r = @orderlens.compare(left, right)
    assert_eq(r.status, "different")
    assert_true(r.optimal_before && r.optimal_after)
    guard @orderlens.audit_tree(left, right, ["a", "b", "z"]) is Ok(m) else {
      fail("audit failed")
    }
    if split > 0 {
      assert_eq(r.removed, "a")
      assert_eq(r.keep_before[split - 1], "a")
      assert_eq(m.removed, ["a"])
      assert_eq(m.deletion_counts_before[split - 1], 1)
    }
    if split < 256 {
      assert_eq(r.added, "b")
      assert_eq(r.keep_after[255 - split], "b")
      assert_eq(m.added, ["b"])
      assert_eq(m.deletion_counts_after[255 - split], 1)
      guard r.rollback is Some(plan) else { fail("missing rollback") }
      assert_eq(plan.forced, [255 - split])
    }
  }
  assert_true(
    @orderlens.audit_tree(Array::make(256, "+a"), ["+b"], ["a"]) is Err(_),
  )
}

///|
test "Git checks the directory before testing a negated child" {
  let before = ["build/", "!build/keep.txt"]
  let after = ["build/*", "!build/keep.txt"]
  guard @orderlens.audit_gitignore(before, after, [
      "build/keep.txt", "build/a", "src/f",
    ])
    is Ok(r) else {
    fail("ignore")
  }
  assert_eq(r.added, ["build/keep.txt"])
  assert_eq(r.unchanged, 2)
  assert_true(@orderlens.audit_gitignore([], ["[ab]"], ["a"]) is Err(_))
  assert_true(@orderlens.audit_gitignore([], [], ["a", "a/f"]) is Err(_))
}

///|
test "all four high bits participate in minimization and rollback" {
  let rows = Array::make(256, "-z")
  for i in [63, 64, 127, 128, 191, 192, 255] {
    rows[i] = "+x" + i.to_string()
  }
  let diff = @orderlens.compare([], rows)
  assert_eq(diff.status, "different")
  assert_true(diff.optimal_after)
  guard diff.rollback is Some(plan) else { fail("rollback") }
  assert_eq(plan.forced, [63, 64, 127, 128, 191, 192, 255])
  assert_eq(diff.keep_after.filter(v => v != "").length(), 7)
}
