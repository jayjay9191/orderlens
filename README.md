# OrderLens · 有序路径规则差异分析

**Find shortest counterexamples and generate regression fixtures for ordered glob filters.** 用于打包清单、构建产物筛选和 CI 规则重构。即使仓库暂时没有触发差异的文件，也能构造一条反例。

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

命令行读取 JSONL，一行一个请求。PowerShell 示例为 `Get-Content example.jsonl | node cli.cjs`，POSIX 终端用 `node cli.cjs < example.jsonl`。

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

每个模式编译成带空转移的有限自动机。组合状态记录所有模式的有序活动位置集合以及是否在段首。到达同一状态后，未来所有后缀的行为相同，只需保留首次到达它的父节点。按单位字符进行广度优先搜索，在每个合法结束位置分别选择两边最早的命中行。第一次发现结果不同，沿父链回溯得到字符数最短的路径。所有未在模式中作为字面量出现的非斜杠字符可共用一个代表。相同长度的反例不保证按字典序最小。

若探索 S 个状态、每个状态平均有 P 个活动位置、字符分类数 K，转移开销约 O(SKP)，状态存储约 O(SP)。最坏情况可能指数增长。状态预算可选 1–50000；另设 1200 万次活动位置扫描估算和 150 万个累计存储位置上限。触顶保留已发现的反例，不推断等价或未命中。

## 验证与来源

`verify.py` 使用独立 Python 正则全匹配，穷举字符 a、b、c、/ 下长度 1–6 的 2640 条合法路径，对照 600 组固定种子的规则对。逐条重放所有输出反例、样例并检查有界范围内没有更短的路径，另查 5 个 CLI 退出码。有限测试不能替代对任意输入的证明。回归用例包括重复星号状态增长、联合遮挡、深路径、限额及非法模式。

背景参考 [正规语言与自动机判定](https://soumadip.github.io/courses/toc-theory/content/materials/lecture-04/slide-set-4.pdf)。规则是本项目定义的子集，独立实现。AI 辅助代码、测试与文档撰写。Apache-2.0，详见 LICENSE。
