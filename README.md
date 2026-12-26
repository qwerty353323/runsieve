# RunSieve · 直接筛选压缩列

同一个时间段的温度、转速、电流，共用一份有效性标记。RunSieve 是一个 MoonBit 实验库：不必先把重复的值摊成逐行数组，可以在压缩段上筛选，也可以先根据条件生成一份筛选计划，再用于多列。

[从六个样本到一亿个逻辑位置](GUIDE.md) · [分块输入与内存边界](stream/README.md) · [MIT 许可证](LICENSE)

## 跑起来

安装 MoonBit 和 Node.js 后，从源码运行。已在仓库根目录的读者可跳过前两行。

```sh
git clone https://github.com/qwerty353323/runsieve.git
cd runsieve
moon test --target js --deny-warn
moon run example --target js
```

看 [example/main.mbt](example/main.mbt)。六次采样的标记依次是“真、真、假、真、未知、真”。第三次温度异常，剔除后前后 21℃ 合并。电流第二次虽缺读数，但这一行的标记是真，所以两种模式都保留它。

| 模式 | 输出行数 | 温度（逐行示意） | 电流（逐行示意） |
|---|---:|---|---|
| Drop | 4 | 21、21、21、23 | 4、空、4、5 |
| EmitNull | 5 | 21、21、21、空、23 | 4、空、4、空、5 |

实际返回的温度列在 Drop 模式下为 `ends=[3,4], values=[21,23]`，不是四行数组。

## 两个空值合成了一段，怎样知道各自的来历？

运行 `moon run example/review --target js`。在[这个独立样例](example/review/main.mbt)中，第二次采样本来就缺读数，第四次采样有值但标记缺失。两轮筛选后它们相邻，输出只存了一个空值段。用组合计划回查，仍然能分清原因：

```text
output=1 source=1: missing reading
output=2 source=3: unknown flag
review OK: first=5 final=4 runs=3
```

下标从 0 开始。示例还将同一批数据和标记按不同边界送入，故意触发超限、重试、增量取出和末尾补齐，并断言拼接后与完整输入逐段一致。

## 接口与取舍

- 单列直接筛选可比较的类型（例如字符串、布尔值）：`data.filter(mask, data_offset=0, mask_offset=0, length=n, mode=Drop)`，输出保留原类型，不生成筛选计划。比较遵循元素类型的 Eq 语义。
- 一次筛选整数列：`select_runs`。输入数据与条件都是段尾编码的列，分别指定起点、相同窗口长度和空值模式。一次扫描计算结果，不另建计划。
- 同一条件反复使用：压缩条件传给 `prepare_runs`；逐行的 `Array[Bool?]` 直接传给 `prepare_rows`，不必先生成中间压缩列。两种方式生成不依赖原数组的 `SelectionPlan`。
- `plan.apply(data, data_offset=…)` 接受支持相等比较的值类型，每列可以有不同的起点，返回新列。对齐按窗口中的相对行号进行，不是按时间戳自动连接。`plan.output_length()` 是保留的逻辑行数，不是输出段数。计划构造与应用返回 Result。还可以用 `p.compose(q)` 合并连续筛选，用 `plan.trace(...)` 回查指定区间的来源。
- 列的 `ends` 是从 0 起、不含终点的累计段尾，严格递增且为正，须与 `values` 等长。空列用两个空数组。起点允许在末尾，此时窗口必须为空。段尾、窗口与行数上限是 2,147,483,647。
- 条件为真保留原数据，包括空值；假则跳过；未知时 Drop 略过该行，EmitNull 保留一行但强制置空。相邻相等输出合并。无效数据、条件、切片分别返回 BadValues、BadMask、BadSlice。即使全部剔除，也检查整列结构和整个窗口。

数据、条件分别有 D、M 个段，窗口有 N 行，计划存储 S 个保留区间，输出有 R 个段。按相等比较为常数时间计：单次直接筛选 O(D+M)，额外游标 O(1)；准备压缩条件 O(M)，逐行条件 O(N)，计划占 O(S)；应用每列含校验 O(D+S)，输出占 O(R)。密集交替条件可能产生很多区间，重复使用也未必更快。没有自动切换阈值。

## 验证范围

基础用例、短窗口逐行对照、非法范围、极长单段、跨列复用与输入隔离见测试文件。安装 PyArrow 后，还可以运行 `python checks/check_arrow.py`。它在临时目录运行原有单列对照和两轮筛选对照，覆盖分批输入、输出归并、组合计划及源位置，不会向当前仓库写入测试数据。使用 `--target all` 需要本机同时具备 JS 和 Wasm-GC 运行环境。测试范围见[验证说明](GUIDE.md)。

参考 [Arrow REE 布局](https://arrow.apache.org/docs/format/Columnar.html#run-end-encoded-layout) 与 [PyArrow 过滤语义](https://arrow.apache.org/docs/python/generated/pyarrow.compute.filter.html)。这里只对照行为，不是 Arrow 文件解析器、二进制兼容层或零拷贝接口。这里提供 GitHub 源码，示例不依赖 Mooncakes 上的发布版本。
