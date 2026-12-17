# 一次发布回滚

在项目根目录执行 `moon test -f 'quickstart*'`。示例只用公共库。整数下标从 0 开始，图形界面行号从 1 开始。

最初只允许公开产物进入发布包，其他 dist 路径排除。两条新规则插在最前面。第一条误收文件，删除它后，第二条又会漏掉公开文件。用每次的路径证据确认问题，最后重新编译并比较保留下来的策略。

```mbt check
///|
test "quickstart rollback and recompile" {
  let before = ["+dist/public/**", "-dist/**", "+**"]
  let after = ["+dist/**", "-dist/public/**"] + before
  let plan = @orderlens.compare(before, after).rollback.unwrap()
  assert_eq(plan.uncovered, "")
  assert_eq(plan.forced, [0, 1])
  assert_eq(plan.witnesses, ["dist/a", "dist/public/a"])
  let kept = []
  for i, rule in after {
    if !plan.forced.contains(i) {
      kept.push(rule)
    }
  }
  assert_eq(@orderlens.compare(before, kept).status, "equivalent")
}
```

如果原来只收文档，现在只有一条全收规则，保留和删除都会出错。没有只靠删行的修复方法。

```mbt check
///|
test "quickstart cannot recover missing rule" {
  let plan = @orderlens.compare(["+docs/**"], ["+**"]).rollback.unwrap()
  assert_eq(plan.forced, [0])
  assert_eq(plan.witnesses, ["a"])
  assert_eq(plan.uncovered, "docs/a")
}
```

## 相同的路径清单也可能无法落盘

普通列表可以记录重复项。发布包里，文件不能同时作为目录。即使策略排除了冲突路径，也要在筛选前查出问题。

```mbt check
///|
test "quickstart tree conflict before filtering" {
  let paths = ["assets", "assets.0", "assets/logo.svg"]
  guard @orderlens.audit_tree([], [], paths) is Err(e) else {
    fail("a file cannot contain a child")
  }
  assert_eq(e.error, "file_directory")
  assert_eq((e.row, e.other), (0, 2))
  paths[0] = "assets/"
  guard @orderlens.audit_tree([], ["+**"], paths) is Ok(r) else {
    fail("valid directory")
  }
  assert_eq(r.added, ["assets.0", "assets/logo.svg"])
}
```

## 隐藏文件和点段

在发布文件范围内比较两个规则，得到可直接放入树清单的例子。旧规则误写成了仅能匹配单点段的模式。它不会选中任何实际文件。

```mbt check
///|
test "quickstart replay a hidden file" {
  let old = ["+src/."]
  let new = ["+src/.*"]
  let report = @orderlens.compare(old, new, tree_domain=true)
  assert_eq(report.added, "src/.a")
  guard @orderlens.audit_tree(old, new, [report.added]) is Ok(diff) else {
    fail("invalid witness")
  }
  assert_eq(diff.added, ["src/.a"])
}
```

## 发布前检查带哈希的前端资源

假设构建工具只应收录根目录的 asset 文件。把规则改成允许任意前缀后，当前清单仍然相同，下一次构建却可能误收预览目录的脚本。问号在这里接受任意单个非斜杠字符，并不验证十六进制格式。

```mbt check
///|
test "quickstart asset expansion before a preview file exists" {
  let old = ["+asset-????????????????.js"]
  let new = ["+**asset-????????????????.js"]
  let asset = "asset-0123456789abcdef.js"
  guard @orderlens.audit_tree(old, new, [asset]) is Ok(now) else {
    fail("invalid manifest")
  }
  assert_true(now.added.is_empty())
  let report = @orderlens.compare(old, new, tree_domain=true)
  assert_eq(report.status, "different")
  assert_eq(report.added.length(), asset.length() + 1)
  let preview = "preview/" + asset
  guard @orderlens.audit_tree(old, new, [asset, preview]) is Ok(next) else {
    fail("invalid preview path")
  }
  assert_eq(next.added, [preview])
}
```
