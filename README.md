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

## 接口与取舍

- 单列直接筛选可比较的类型（例如字符串、布尔值）：`data.filter(mask, data_offset=0, mask_offset=0, length=n, mode=Drop)`，输出保留原类型，不生成筛选计划。比较遵循元素类型的 Eq 语义。
- 一次筛选整数列：`select_runs`。输入数据与条件都是段尾编码的列，分别指定起点、相同窗口长度和空值模式。一次扫描计算结果，不另建计划。
- 同一条件反复使用：压缩条件传给 `prepare_runs`；逐行的 `Array[Bool?]` 直接传给 `prepare_rows`，不必先生成中间压缩列。两种方式生成不依赖原数组的 `SelectionPlan`。
- `plan.apply(data, data_offset=…)` 接受支持相等比较的值类型，每列可以有不同的起点，返回新列。对齐按窗口中的相对行号进行，不是按时间戳自动连接。`plan.output_length()` 是保留的逻辑行数，不是输出段数。所有入口均返回 Result（长度查询除外）。
- 列的 `ends` 是从 0 起、不含终点的累计段尾，严格递增且为正，须与 `values` 等长。空列用两个空数组。起点允许在末尾，此时窗口必须为空。段尾、窗口与行数上限是 2,147,483,647。
- 条件为真保留原数据，包括空值；假则跳过；未知时 Drop 略过该行，EmitNull 保留一行但强制置空。相邻相等输出合并。无效数据、条件、切片分别返回 BadValues、BadMask、BadSlice。即使全部剔除，也检查整列结构和整个窗口。

数据、条件分别有 D、M 个段，窗口有 N 行，计划存储 S 个保留区间，输出有 R 个段。按相等比较为常数时间计：单次直接筛选 O(D+M)，额外游标 O(1)；准备压缩条件 O(M)，逐行条件 O(N)，计划占 O(S)；应用每列含校验 O(D+S)，输出占 O(R)。密集交替条件可能产生很多区间，重复使用也未必更快。没有自动切换阈值。

## 验证范围

基础用例、短窗口逐行对照、非法范围、极长单段、跨列复用与输入隔离见测试文件。另可在装有 PyArrow 的**干净副本**运行 `python checks/make_cases.py`，再执行 JS 测试；它会额外生成 256 个对照原有 `select_runs` 的用例，不覆盖已有文件。新接口与旧接口的覆盖范围不要混算。

参考 [Arrow REE 布局](https://arrow.apache.org/docs/format/Columnar.html#run-end-encoded-layout) 与 [PyArrow 过滤语义](https://arrow.apache.org/docs/python/generated/pyarrow.compute.filter.html)。这里只对照行为，不是 Arrow 文件解析器、二进制兼容层或零拷贝接口。这里提供 GitHub 源码，示例不依赖 Mooncakes 上的发布版本。
