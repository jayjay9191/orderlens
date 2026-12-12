# OrderLens · 有序路径规则差异分析

**Find shortest counterexamples and generate regression fixtures for ordered glob filters.** 用于打包清单、构建产物筛选和 CI 规则重构。即使仓库暂时没有触发差异的文件，也能构造一条反例。

[![verify](https://github.com/jayjay9191/orderlens/actions/workflows/verify.yml/badge.svg)](https://github.com/jayjay9191/orderlens/actions/workflows/verify.yml)

## 0.6.0 · 用几条路径测到每条受影响的规则

在离线演示里选“最少回归样例”。原规则允许 assets、fonts、icons 三个目录，新规则先拦截 SVG 和 PNG 图片。共有 3 × 2 = 6 种命中组合。点“只看最少样例”，只需 3 条路径即可分别触发三个目录规则，并同时触发两条图片规则。

![离线演示](demo/preview.png)

点“导出 3 例 · JSONL”后，把文件放在仓库根目录。构建 JS 后，可在 Bash 中直接回放。

```sh
moon build --target js --release
node cli.cjs --check-manifest < orderlens-cover.jsonl
```

本例会列出 3 个移除项并返回 1，表示修改确实改变了这些路径的结果。要检验所有命中组合，请使用完整报告的 `changes`。清单和搜索结果分别计算，搜索触顶时仍可核对现有文件，但不生成精简样例。

**为什么是最少的**　把受影响的原规则和新规则分别放在二分图的两侧，默认动作命中时也算一个顶点。每个发生行为变化的首命中组合是一条边，附带该组合的一条最短路径。先求最大匹配，再为尚未覆盖的顶点各选一条边。最大匹配不会留下相邻的两个未匹配顶点。结果达到最小边覆盖的下界，即参与变化的顶点数减最大匹配数。只复用现有搜索结果，最小化的是样例数量。

完整搜索返回的 `cover` 是 `changes` 的零基下标数组。未完成搜索时为空，请先判断 `status`。独立测试枚举子集核验 1,841 组报告，其中包含全部 512 种 3 × 3 的组合图。

### 检查实际发行包是否漏文件

```sh
moon package
git ls-files > source.txt
python check_zip.py release.rules _build/publish/*.zip --source source.txt
```

`--source` 读取每行一条的 UTF-8 路径清单，用 MoonBit 规则选出应有文件并和 ZIP 逐名比较。即使总数没变，也能同时发现缺少的 `LICENSE` 和意外的 `extra.mbt`。匹配退出 0，差异退出 1，无效或空清单退出 2。无此参数时仅检查是否出现规则不允许的文件。生成文件需要列入来源清单，两个模式都不校验文件内容。

## 0.5.0 · 解释每一类变更，拦住误打包文件

打开离线演示，选“发布清单审查”。旧规则排除构建目录和临时目录，新规则把它们都纳入了。只看最短新增路径 `lib/a` 很容易漏掉这两项。现在同一次搜索给出四个最短示例，分别是 `lib/a`、`tmp/a`、`docs/a` 和 `build/a`。即便当前清单中没有临时文件，也能看到将来可能误收的路径。

`changes` 按新旧首个命中行的组合保留一条最短路径。`before` 和 `after` 从 0 编号，-1 表示默认排除，`included` 表示新决定。`different_partial` 只列出搜索已发现的组合。清单的 `changed_counts[i+1][j+1]` 统计这一组合实际改变的条目数，重复条目分别计数。

```sh
moon build --target js --release
moon package
python check_zip.py release.rules _build/publish/*.zip
node bench.cjs
```

在 Bash 下运行以上命令。检查器逐行读取允许清单，直接核对 ZIP 中的文件名。放入额外的 `demo/debug.log` 后会列出该路径并返回 1。它不检查文件内容和缺失项。也可向 `node cli.cjs --check-manifest` 逐行输入带 `before`、`after`、`paths` 数组的 JSON。清单无增减返回 0，有增减返回 1，输入无效或清单为空返回 2。

清单扫描复用相邻路径的公共前缀状态，不重排输入。用 `node bench.cjs /path/to/previous-bridge.cjs` 可在同一进程对比两版 JS 桥，分别测量 16,000 条共享前缀与混合路径、30 条规则的耗时中位数。性能取决于路径分布。

## 0.4.0 · 哪些规则能一起删

演示中点“批量精简”。原策略先排除构建目录，再纳入源码和其他文件。只保留第 1、5 条就能产生相同结果。继续删掉第 1 条会误收 `build/a`，删掉第 5 条则漏收 `a`。导出 JSON 的 `simplified` 给出两侧精简列表。

用 `node cli.cjs` 输入一行就能重现：

```json
{"before":["-build/**","-build/**","+src/**","+src/**","+**"],"after":["-build/**","+**"]}
```

结果为 `equivalent`。完整报告中，`keep_before` 是 `["build/a","","","","a"]`。非空位置标出保留行，值是从**精简后的列表**再删这一行会改变结果的最短路径。`keep_after` 对应新规则。在搜索未完成或输入无效时不提供方案。

**为什么能合并删除**　先按原来的首个命中行将可接受路径的终态分组，按行号从后向前选择。某组路径只要有一条在已保留的后续规则中会改变决定，就保留该行。更前面的行都不能匹配这条路径，因而不能取代它。最后重扫同一批广度优先状态，找出删去前缀后可能变短的反例。每侧每个状态只进一组，无需重建自动机。

结果保持相对顺序，剩余行均不可单独删除。它不保证全局条数最少，例如 `["+a","+a?*","+a*"]` 会留下前两条，而另一种方案可只留最后一条。

`python verify.py` 用独立正则逐条尝试精简 1458 组有限模型，核对保留行和最短反例，再通过 CLI 重查 1200 组包含通配符的原始与精简策略。`python field.py` 对三个仓库的文件清单另做共 30 次批量精简核对。

**0.3.0 更新**　单趟搜索计算每条规则的删除影响与遮挡关系。支持按文件统计、限制意外扩大的 CI 检查和实际发行包回放。

## 哪条规则能删

打开演示，选择“能删哪一条？”。两条相同的 `+src/**` 中，第一条可以命中，第二条完全被挡住。单独删除任意一条都不改变结果，但一起删除会丢掉源码。批量修改后需要再比较一次。

对任一路径，只有删掉首条命中规则才可能改变结果。此时由同侧第二条命中规则接替，无匹配时默认排除。在同一次广度优先搜索里，对照这两个动作，第一次分歧就给出该行单删的最短反例。无需为每一行重新建立自动机。

| 输出 | 如何解读 |
|---|---|
| `deletion_before / deletion_after` | 每行单独删除的最短反例，完整搜索中的空字符串代表单删不影响纳入结果 |
| `blockers_before / blockers_after` | 该行可匹配的路径上，曾抢先胜出的规则索引集合。没有命中样例且集合为空表示无合法路径 |
| `deletion_counts_before / deletion_counts_after` | 清单中逐行单删会改变决定的文件项数，重复项重复计数。清单计数为零不证明所有未来路径安全 |

索引从 0 开始，界面按 1 起算。搜索不完整时前两组数组为空，不对任何规则下删除结论。

`node cli.cjs --no-expand` 可用于仅禁止扩大纳入范围的流水线。仅缩小或等价时退出 0，发现新增路径退出 1，无法证明、非法请求或空批次退出 2。混合批次以错误优先。

**0.2.0 更新**　新增双向最短反例与文件清单 API，修复预算耗尽时漏报队列内反例，加入实仓回放。

## 从源代码复跑

使用 MoonBit 工具链，命令行桥接和演示构建另需 Node.js 20+。核心库只依赖 MoonBit 标准库。已在 Windows 的 moon 0.1.20261117、moonc 0.10.21、Node.js 24 下验证。原生目标需要本机 C 工具链。

```sh
moon run cmd/main
moon test --target wasm,wasm-gc,js
moon test --target native
moon build --target js --release
node demo/build.cjs
python verify.py
```

双击生成的 `demo.html`，无需服务器。源模板 `demo/index.html` 需要经过构建。只用库时，将本地模块接入 MoonBit workspace，按 `cmd/main/moon.pkg` 导入，示例调用见 `cmd/main/main.mbt`。

命令行读取 JSONL，一行一个请求。未知字段、重复键和额外命令行参数均按错误处理。PowerShell 示例为 `Get-Content example.jsonl | node cli.cjs`，POSIX 终端用 `node cli.cjs < example.jsonl`。

独立对照仅使用 Python 3.10+ 标准库。示例输入如下。

```json
{"before":["-build/**","+**"],"after":["+**","-build/**"]}
```

输出最短反例 `build/a`。原规则排除它，新规则纳入它，新规则下标 1 永远不能成为首个命中项。演示页用从 1 开始的行号，JSON 索引从 0 开始，-1 表示默认动作。

## 语义与输出

- `compare(before, after, budget=20000)` 对两个列表同时搜索。首条命中项决定结果，+ 纳入、- 排除，默认排除。比较的是最终纳入行为。即便命中不同的行，行为也可以相同。
- 非空相对路径，每段至少一字符，大小写敏感。段内仅 ASCII 字母、数字和 `._-`；点按普通字符处理，无目录归一化。斜杠为字面分隔符。? 匹配一个非斜杠字符，* 匹配零或多个非斜杠字符，** 可跨斜杠。例 `a/**/b` 必须有中间段。没有隐式根目录、转义、字符组、否定扩展或 Git 忽略文件语义。不要直接套用 .gitignore 或 GitHub Actions 配置。
- 总计至多 64 条，每个模式 1–128 字符。连续三个星号、空模式及未知字符判 invalid。API 状态为 equivalent（穷尽无差异）、different（有最短反例）、different_partial（有反例但未完成可达性检查）、limit（未知）、invalid（输入无效）。只在完整搜索后解释 shadow 和 examples。空样例表示该项无法首个命中，可能是模式无合法路径或被多条规则联合遮住。
- CLI 添加 `--check` 后，等价退出 0，发现差异退出 1，输入错误或结论未知退出 2，混合批次优先错误。无标志时，差异本身不影响退出码。空流退出 2。

## 为什么能给出最短反例

每个模式编译成带空转移的有限自动机。组合状态记录所有模式的有序活动位置集合以及是否在段首。到达同一状态后，未来所有后缀的行为相同，只需保留首次到达它的父节点。按单位字符进行广度优先搜索，在每个合法结束位置分别选择两边最早的命中行。第一次发现结果不同，沿父链回溯得到字符数最短的路径。按当前状态分组，所有未作为当前活动字面量出现的非斜杠字符共用一个代表。相同长度的反例不保证按字典序最小。

若探索 S 个状态、每个状态平均有 P 个活动位置、字符分类数 K，转移开销约 O(SKP)，状态存储约 O(SP)，另有至多 64 × 64 的遮挡矩阵。最坏情况可能指数增长。状态预算可选 1–50000；另设 1200 万次活动位置扫描估算和 150 万个累计存储位置上限。触顶保留已发现的反例，不推断等价或未命中。

## 可复现的实测

在上述 JS 构建后运行 `python field.py`，需要已登录的 GitHub CLI 与网络。CI 使用相同入口。测试数据固定到公开提交，不会上传用户文件。

- 数据来自 [MoonBit core](https://github.com/moonbitlang/core/tree/f736627fa0d19fb2e91a69995220095c75ee1490)、[Requests](https://github.com/psf/requests/tree/76dfda3dbbe33933fa68700320ad889a3b97aa6a) 和 [Hackathon2026](https://github.com/moonbitlang/Hackathon2026/tree/7d21879969c2b321d3f5deb37d631028272ef935) 的文件树，分别为 2233、130、39 条路径。规则为本项目设计的实验条件。
- 五组变更共 12010 次文件判断，逐项对照独立正则实现。取消测试过滤后 core 多纳入 893 个文件。把兜底规则提前后 Requests 多纳入 68 个文件。另有 16000 条合成路径检验共享前缀场景。
- `audit(before, after, paths)` 通过相同的状态转移与首命中逻辑核对实际清单。JSONL 增加 paths 字符串数组并运行 `node cli.cjs --manifest`。结果按输入顺序和重复次数列出 added、removed 并统计 unchanged。最多 100000 项，每项 4096 字符。遇到非法路径或超限整行输出 null，退出 2。缓存最多 20 万条边和 150 万个位置，处理预算 2000 万字符及未缓存活动位置。清单没有变化时，仍应使用 compare 检查未来新文件。
- compare 的 added 和 removed 现在分别提供两个方向的最短反例。在完整搜索中，两者都非空表示两组纳入集互不包含。部分搜索时，空值表示未找到，不能断言不存在。

- `moon package` 后执行 `python field.py --archive <生成的ZIP路径>`。对真实包内文件模拟将通配纳入行提前，校验误纳的测试文件及每行影响计数。
- `verify.py` 另对含字面量和问号的有限规则集逐条删除并重新计算，核对 4374 组单删结果和遮挡集合。深通配用例中，旧版在 16400 个状态停止，新版在同一预算下访问全部 16452 个状态。见 `orderlens_test.mbt`。

## 验证与来源

`verify.py` 使用独立 Python 正则全匹配，穷举字符 a、b、c、/ 下长度 1–6 的 2640 条合法路径，对照 600 组固定种子的规则对。逐条重放所有输出反例、样例并检查有界范围内没有更短的路径，另查 5 个 CLI 退出码。有限测试不能替代对任意输入的证明。回归用例包括重复星号状态增长、联合遮挡、深路径、限额及非法模式。

背景参考 [正规语言与自动机判定](https://soumadip.github.io/courses/toc-theory/content/materials/lecture-04/slide-set-4.pdf)。规则是本项目定义的子集，独立实现。AI 辅助代码、测试与文档撰写。Apache-2.0，详见 LICENSE。
