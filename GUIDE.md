# RunSieve · 从六个样本到一亿个逻辑位置

这不是文件解析库。适合手头**已经能用连续段表达数值**，或多列共用一套保留条件的场景。它只按行号对齐，不能替你按时间戳关联两张表。是否比逐行快，取决于输入、输出、段密度和重复使用次数。

## 1. 六个样本：未知并不等于假

在模块根目录，用 MoonBit 及 Node.js 执行：

```sh
moon run example --target js
```

[六次采样](example/main.mbt)共用一个条件。第三次的 98 ℃ 被标记为不可信，应删除；第五次的标记丢失。Drop 会去掉第五次，EmitNull 仍给第五次留位置，但对应数据为空。第二次的电流读数本来就缺失，它在两种结果中都应该保留为空。具体返回值见[主说明](README.md)。

## 2. 一亿个逻辑位置：看输出，不拿示例当测速

```sh
moon run example/scale --target js --release
```

[可运行源码](example/scale/main.mbt)把每一百万个相同位置记成一个计量单位，数值则用 4 个连续段表示，条件只有 5 段：

|逻辑区间（百万行，左闭右开）|温度|标记|怎么处理|
|---|---|---|---|
|0–30|21|真|保留|
|30–40|98|假|删除|
|40–70|21|真|与第一段合并|
|70–75 / 75–80|21 / 23|未知|Drop 删除；EmitNull 合为一个空段|
|80–100|23|真|保留|

- Drop：8,000 万个位置，温度的累计段尾为 6,000 万、8,000 万，值为 21、23。
- EmitNull：9,000 万个位置，温度多出中间的 1,000 万个空值，累计段尾为 6,000 万、7,000 万、9,000 万。
- 一份计划也用于带有两行校准前缀的字符串标签列。示例检查每个段尾和段值，区分原始空值和条件产生的空值。
- 把数值按 25、50、25 分批，条件按 40、60 分批。第一次两边到达数不同，`finish()` 返回 `LengthMismatch`；继续补齐后，结果必须与整列直接筛选及计划筛选完全相同。见[分块接口和保留内存的边界](stream/README.md)。

这里没有逐行分配一亿个元素，也没有读入一亿条实际记录。该例验证的是表示方式、长度和语义，并非吞吐量或内存基准。

## 3. 已有行数组或只要一个窗口

从普通数组接入时，`Column::from_rows([Some(4), Some(4), None])` 会生成段尾 `[2,3]`、值 `[4,空]`。如果已有压缩列，直接用 `column.slice(offset=1, length=2)`，结果的段尾从零重新计算为 `[1,2]`。整个原列都要合法，越界不截断。切片按原列段数扫描，不按逻辑行展开。返回的是独立数组，数组中的可变对象不深拷贝。

独立编号的多批压缩列可用 `Column::concat([a, b, c])` 还原为一列。跨空批的同值段也会合并；先校验长度再拼接，不展开各行。参见[切分再还原的验证](concat_test.mbt)。

掩码中紧挨的多个真段按一个连续选择区间处理，切开真段本身不会切开数据。比如一个宽度为 2 的 `NaN` 数据段配两个宽度为 1 的真段，直接筛选和计划筛选都只输出一个段尾 `[2]`。这不改变元素的相等规则：两份独立的 `NaN` 数据段，或同一段被拒绝行隔开的两次选择，仍会分别输出；相邻输出值比较相等时保留最先出现的代表。见[掩码切分测试](filter_boundary_test.mbt)。

## 4. 两轮条件不必生成中间列

先去掉停机时段，再只保留第一轮结果中通过复核的行。第二份条件要按**第一轮的输出**编号，长度必须等于 `p.output_length()`，否则 `p.compose(q)` 返回 `BadSlice`。合成后的计划仍用于最初的列和起点。两轮有任一轮把保留下来的行强制置空，最终它就仍为空。合成按两份计划的区间数量线性扫描，不解码成逐行标记，也不针对每个数据列产生中间结果。参见[顺序执行对照](compose_test.mbt)。

## 5. 追查筛选结果的来源

两个相邻的空值合并成一个输出段后，怎么知道哪个读数本来就缺失，哪个是质量标记未知？调用 `plan.trace(output_offset=1, length=3)` 获取一段输出对应的原始区间。每个 `SourceSpan` 给出输出起点、源窗口起点、长度和 `forced_null`。为真表示条件要求置空，为假表示读取原值（原值也可能为空）。偏移从 0 开始，源位置相对计划的原始窗口，查具体列时再加那一列的 `data_offset`。按区间扫描，不为每行分配映射；范围不合法返回 `BadSlice`。参见[来源回查例子](trace_test.mbt)。

## 6. 把分批接入和来源回查串起来

[完整程序](example/review/main.mbt)对比两条路线。第一条将质检和复核条件合成一份计划；第二条在两行积压上限下，先将原数据分为 2、3、1 行，条件分为 3、3 行，取走已匹配的前缀，补齐剩余记录，拼接后再做复核。两条路线都必须得到段尾 `[1, 3, 4]` 和值 `[21, 空, 21]`。末尾的 `review OK` 只有在断言全部通过后才出现。

## 7. 独立复现

```sh
moon run example/review --target js --release
moon fmt --check
moon check --target js --deny-warn
moon test --target js --deny-warn
moon test --target wasm-gc --deny-warn
python checks/test_package.py
```

最后一步需要 Python 3.10+。脚本重新打包，在全新的临时工作区解开本地归档，仅把示例调用方放入另一个模块，再用其公开接口运行。不会登录、发布或从 Mooncakes 安装本库。直接运行 Wasm-GC 测试需要相容的本机运行器；只生成文件不能算运行成功。

## 8. 用 PyArrow 作外部对照（可选）

安装 PyArrow 后运行 `python checks/check_arrow.py`，只用 JS。若还具备可直接运行 Wasm-GC 的 MoonBit 工具链，使用 `python checks/check_arrow.py --target all`。生成文件全部放在一次性目录；默认 CI 和库本身不需要 PyArrow。

- [单列对照](checks/make_cases.py)：128 组数据和偏移窗口，每组两种空值规则，共 256 个用例。
- [两轮与分批对照](checks/check_arrow.py)：32 组长度为 0 到 31 的样本，每组交叉两轮空值规则，生成 128 个用例。先用 PyArrow 独立过滤并重新编码，将第一轮和第二轮分别与错位分批收集、计划组合的结果比较；回查位置则另用逐行编号计算，不把它说成 PyArrow 的功能。

测试包含空输入、全部舍弃、未知标记、原始空值和不同切分边界。两轮用例还会从 PyArrow 取真实布尔缓冲区，比较位图计划，并检查双向映射。用例数量不代表生产数据量或速度。

## 9. 位图和双向行号查询

[示例](example/packed/main.mbt)中，值位图是十六进制的 `75 f7`，有效位图是 `ff fe`，两者从同一位开始，每字节低位在先。只看第 5 位开始的 7 位，得到“真、真、假、未知、真、真、假”。未知位下方的值位即使为 1 也不代表真。

```mbt
let first = @runsieve.prepare_bitmap(
  b"\x75\xf7",
  validity=Some(b"\xff\xfe"),
  bit_offset=5,
  length=7,
  mode=@runsieve.EmitNull,
).unwrap()
let review = @runsieve.prepare_bitmap(
  b"\x17", validity=None, bit_offset=0, length=5, mode=@runsieve.Drop,
).unwrap()
let idx = first.compose(review).unwrap().index()
```

| 要查什么 | 调用 | 结果 |
|---|---|---|
| 源行 2 去哪了 | `idx.output_for(source_row=2)` | `Ok(None)`，被剔除 |
| 源行 5 去哪了 | `idx.output_for(source_row=5)` | 输出行 3，未强制置空 |
| 输出行 2 来自哪 | `idx.source_for(output_row=2)` | 源行 3，强制置空 |
| 源行 7 呢 | `idx.output_for(source_row=7)` | `Err(BadSlice)`，在窗口外，不是被剔除 |
| 只看几行 | `idx.trace(output_offset=1, length=2)` | 两个区间，输出编号仍是 1、2 |

行号相对于选取的窗口。若具体列从 `data_offset=1` 开始，源行 3 对应底层数据列下标 4，不是 3，更不是位图的位号 8。`forced_null` 只描述筛选条件，不储存原值；只有知道结果为空且没有强制置空时，才能据此判断原值就为空。

- `validity=None` 表示全部有效。位偏移或长度为负、两者相加超出 Int32，返回 `BadSlice`。提供的每个缓冲区都须覆盖前 `bit_offset + length` 位，短缺返回 `BadMask`。空窗口也检查起点；尾部填充位不会被选中。
- 实现把“复制原值”和“强制置空”分为互斥的两组位，用相邻位的变化确定区间边界。设窗口涉及 B 个字节、T 次状态变化、S 个保留区间，准备成本 O(B + T)，计划占 O(S)。交替标记可使 S 接近行数。
- 索引共享计划。对 S 个保留区间，最后一个输出段尾就是已知的输出长度，只需储存内部的 S−1 个段尾，构建时间和额外空间一般为 O(S)。若 S≤1 或所有保留区间都只有一行，无须另存段尾，构建时间与额外空间为 O(1)。单行查询 O(log(S+1))；截取 K 个区间的页面为 O(log(S+1) + K)。只做一次顺序查询或区间很少时，直接调用原来的 `plan.trace`。

## 10. Arrow IPC：从物理子列和位图接入

需要 Python 3.10+、PyArrow（实测 27.0.0）、MoonBit 和 Node.js（实测 24）。从仓库根目录运行：

```sh
python checks/arrow_ipc.py
```

不带参数时，[脚本](checks/arrow_ipc.py)在内存创建并重读 16 份合成 IPC 流，分别尝试整批和偏移窗口、两种空值模式，共 64 次对照。每次都用 PyArrow 解码并过滤作为行级预期，另按相邻相等规则计算应有的段尾和段值。**行值相同不一定代表物理段完全一样**，例如相邻的空值可能被写为多个段。RunSieve 要求它们合并。

已有合适的本地流时，换成自己的输入文件和一个尚不存在的输出路径：

```sh
python checks/arrow_ipc.py --input in.arrows --output out.arrows --mode EmitNull
```

- 输入是 Arrow **IPC stream**，不是 IPC file、Parquet 或 CSV。恰好两列，依次为 `signal: run_end_encoded<int16 或 int32, int32>`、`quality: bool`。只用可信的小型本地样例，最多 256 批、合计 100 万逻辑行。
- Python 负责 IPC，向 Node 传物理段尾和段值及位图；[MoonBit 适配器](example/arrow/main.mbt)用和库调用者相同的接口完成筛选。普通转换路径不把输入值摊成逐行数组；对照测试才解码。进程间使用 JSON 和 Base64，有复制和批量缓冲开销，**不是零拷贝，也不是大文件流式引擎**。
- 输出每个输入批次对应一个批次，只含 `signal: run_end_encoded<int32, int32>`，保留空批。段尾从每批的零点重新计算。不会把质量列、元数据或行号索引写入输出，已有路径不会覆盖。若要同时取回来源，请像第 9 节那样保留计划。
