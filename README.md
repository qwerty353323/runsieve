# RunSieve · 直接筛选压缩列

同一个时间段的温度、转速、电流，共用一份有效性标记。RunSieve 是一个 MoonBit 实验库：不必先把重复的值摊成逐行数组，可以在压缩段上筛选，也可以先根据条件生成一份筛选计划，再用于多列。

[Mooncakes 0.0.1](https://mooncakes.io/docs/qwerty353323/runsieve@0.0.1) · [对应源码](https://github.com/qwerty353323/runsieve/tree/43cc51c2d07d232a4175b86f9dcb18b914a3f683) · [从六个样本到一亿个逻辑位置](GUIDE.md) · [分块输入](stream/README.md) · [MIT](LICENSE)

**选择版本**：段筛选、计划复用与组合、来源区间和分批输入，使用已发布的 `qwerty353323/runsieve@0.0.1` 即可。要直接读取布尔位图、按行号双向查询、比较筛选历史或试用 Arrow IPC 示例，请使用本仓库源码（0.0.2 开发版）。

## 不装工具链，直接比较两条路径

打开 [Actions](https://github.com/qwerty353323/runsieve/actions/workflows/ci.yml) 最近一次成功的 `main` 构建，登录 GitHub 后下载 **RunSieve-offline**（保留 30 天），解压后双击 `index.html`。也可以在本仓库用 `moon build --target js --release` 和 `node demo/build.mjs` 生成 `_build/demo/index.html`。

- 先看「同结果，不同路径」：两边输出行 1 都是空值，一边第一轮被置空，另一边第二轮才被置空。
- 点「删行引起错位」再查源行 1：即便这一行本身的处理没变，它在输出中的位置也可能改变。
- 点格子改条件，或把 6 个块放大到 2,147,483,646 **逻辑行**。只改变段长，不生成几十亿条记录；这是压缩边界演示，不是吞吐量测试。计算来自本地编译的 MoonBit 库，页面不依赖 CDN。

## 跑起来

本仓库的 CI 使用 `moonc v1.0.0-rc3+59b6157b9` 和 Node.js 24。请安装对应版本的 MoonBit 工具链和 core，用 `moonc -v` 核对编译器版本。已在仓库根目录的读者可跳过前两行。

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

## 把已发布的 0.0.1 接进自己的项目

在一个新建的 MoonBit 模块中执行 `moon add qwerty353323/runsieve@0.0.1`。下面是最小可运行示例：把中间的 98 剔除，检查两端的 21 是否合成一个段。

<details>
<summary>展开查看可运行的 moon.pkg 和 main.mbt</summary>

示例使用一个空的可执行包。在自己的项目里只需把依赖加入现有的 import，不要覆盖原文件。

`moon.pkg`：

```mbt
import {
  "qwerty353323/runsieve",
}

pkgtype(kind: "executable")
```

`main.mbt`：

```mbt
///|
fn main {
  let c = @runsieve.Column::from_rows([Some(21), Some(98), Some(21)])
  let keep = @runsieve.Column::from_rows([Some(true), Some(false), Some(true)])
  let out = @runsieve.select_runs(
    c,
    keep,
    data_offset=0,
    mask_offset=0,
    length=3,
    mode=@runsieve.Drop,
  ).unwrap()
  guard out.ends == [2] && out.values == [Some(21)] else { abort("wrong run") }
  println("rows=\{out.ends[0]}, runs=\{out.values.length()}")
}
```

在这个包里运行 `moon run . --target js --deny-warn`，应输出 `rows=2, runs=1`。例子用小数组构造输入；如果已有段尾和段值，可以直接构造 `Column`。

</details>

## 两个空值合成了一段，怎样知道各自的来历？

运行 `moon run example/review --target js`。在[这个独立样例](example/review/main.mbt)中，第二次采样本来就缺读数，第四次采样有值但标记缺失。两轮筛选后它们相邻，输出只存了一个空值段。用组合计划回查，仍然能分清原因：

```text
output=1 source=1: missing reading
output=2 source=3: unknown flag
review OK: first=5 final=4 runs=3
```

下标从 0 开始。示例还将同一批数据和标记按不同边界送入，故意触发超限、重试、增量取出和末尾补齐，并断言拼接后与完整输入逐段一致。

### 输出完全相同，为什么处置措施却不同？

同一条命令的第二部分读两份合成文件：A 的 101–103 行和 B 的 5–8 行。两个案例最终都得到 `[21, null, null, 33, null]`，压缩后的段尾也都是 `[1, 3, 4, 5]`。仅看最终列，无法判断该查传感器还是查质量标记。

| 原文件行 | 案例 1 | 案例 2 |
|---|---|---|
| A:102 | 输出 1，原读数缺失 | 输出 1，质量标记缺失 |
| B:5 | 输出 2，质量标记缺失 | 输出 2，原读数缺失 |
| A:103 / B:6 | 分别在初筛、复核时被删除 | 同左 |
| B:8 | 输出 4，原读数和两轮标记均缺失 | 同左 |

[查看 `audit` 示例](example/review/main.mbt)。原文件行号从 1 开始，输出位置从 0 开始。示例用第一轮的输出位置查询第二轮，再用组合索引反查原行。单看组合结果的 `forced_null` 无法分清是哪一轮置空；这个例子分别保留两轮索引和原始空值信息。此处只演示内存中的查询，不是持久化回执或真实性证明。

### 不保留每一轮索引，也能追查删除和首次置空吗？

开发版可用 `audit_pipeline([p, q, …])` 把各轮计划编译为一份分段历史。运行 `moon run example/history --target js` 复现[两条链](example/history/main.mbt)：

```text
same output: true; same fused plan: true
changed histories: 4; first source: 1
changed by rule: 2; first source: 2
review original rows 2 and 4: 30, 50
left: output 1 first forced at stage 1
left: source 2 dropped at stage 1
left: source 4 forced before drop: true
right: output 1 first forced at stage 2
right: source 2 dropped at stage 2
right: source 4 forced before drop: false
```

**第 1 行真的换了规则吗？** 左边先做 `sensor`，右边先做 `range`。按轮次比较，源行 1、2、3、4 都变了。按同一套规则 ID 对齐后，差异只剩两行：源行 2 左侧直接删除、右侧先置空再删除；源行 4 正好相反。源行 1 和 3 虽然轮次变了，首次置空的规则却没变。用 `left.compare_by_rule(right, left=["sensor", "range"], right=["range", "sensor"])` 比较，ID 须与每边实际执行顺序对应。它们由调用者提供，不从数据或计划猜测。

**怎样把这两行找回来？** `changed_sources_by_rule` 返回一份可复用的筛选计划。上例中源行 2、4 在两边都已删除，不能到最终输出里找。对原始列应用计划，读到 30 和 50；换成原始行号列或设备列也能复用。[查看用法](GUIDE.md#取回归因不同的原始行)。

查单行用 `source_at(source_row=...)` 或 `output_at(output_row=...)`，返回长度为 1 的 `AuditSpan`，无需创建分页数组。`source_page` 能查已删除的行，`output_page` 能反查最终位置，`summary` 按轮统计，`compare` 对齐源行比较两份历史，`plan()` 投影回普通筛选计划。只记录**首次**置空和删除，不记录重复置空或原值。先合成再调用 `audit()` 只会得到一轮，不能恢复被丢弃的信息。详见[坐标和复杂度](GUIDE.md#11-筛选历史与差异)。

## 从布尔位图定位被删掉的原始行

采集端常把 8 个质量标记存进一个字节，并另外标记哪些值未知。运行 `moon run example/packed --target js`，看[七条样本](example/packed/main.mbt)从第 5 位开始取值，跨过字节边界，再接受第二次筛选。无需先展开为布尔数组：

```text
bitmap: 7 source rows -> 5 outputs -> 4 after review
output=1 <- source=1: missing reading
output=2 <- source=3: unknown flag
source=2 -> dropped; source=5 -> output=3
```

`plan.index()` 只按保留区间建索引。正查：原窗口第 2 行被删，第 5 行留在结果第 3 行；反查：相邻两个空值的来源和原因不同。以上均从 0 编号。只看一段结果时可直接用 `plan.trace`，不必付建索引的代价。

有 PyArrow 的读者可运行 `python checks/arrow_ipc.py`。它读入带有段尾编码列和布尔列的 IPC 流，交给 MoonBit 筛选，再写回 IPC 并独立校验。[接入要求与边界](GUIDE.md#9-位图和双向行号查询)。

## 接口与取舍

- 单列直接筛选可比较的类型（例如字符串、布尔值）：`data.filter(mask, data_offset=0, mask_offset=0, length=n, mode=Drop)`，输出保留原类型，不生成筛选计划。比较遵循元素类型的 Eq 语义。
- 一次筛选整数列：`select_runs`。输入数据与条件都是段尾编码的列，分别指定起点、相同窗口长度和空值模式。一次扫描计算结果，不另建计划。
- 同一条件反复使用：压缩条件传给 `prepare_runs`；逐行的 `Array[Bool?]` 直接传给 `prepare_rows`，不必先生成中间压缩列。位图交给 `prepare_bitmap`，无需中间行数组。三种方式都生成不依赖原数组的 `SelectionPlan`。
- `plan.apply(data, data_offset=…)` 接受支持相等比较的值类型，每列可以有不同的起点，返回新列。对齐按窗口中的相对行号进行，不是按时间戳自动连接。`plan.output_length()` 是保留的逻辑行数，不是输出段数。计划构造与应用返回 Result。还可以用 `p.compose(q)` 合并连续筛选，用 `plan.trace(...)` 回查指定区间的来源。
- 列的 `ends` 是从 0 起、不含终点的累计段尾，严格递增且为正，须与 `values` 等长。空列用两个空数组。起点允许在末尾，此时窗口必须为空。段尾、窗口与行数上限是 2,147,483,647。
- 条件为真保留原数据，包括空值；假则跳过；未知时 Drop 略过该行，EmitNull 保留一行但强制置空。相邻相等输出合并。无效数据、条件、切片分别返回 BadValues、BadMask、BadSlice。即使全部剔除，也检查整列结构和整个窗口。

数据、条件分别有 D、M 个段，窗口有 N 行，计划存储 S 个保留区间，输出有 R 个段。按相等比较为常数时间计：单次直接筛选 O(D+M)，额外游标 O(1)；准备压缩条件 O(M)，逐行条件 O(N)，计划占 O(S)；应用每列含校验 O(D+S)，输出占 O(R)。密集交替条件可能产生很多区间，重复使用也未必更快。没有自动切换阈值。

## 验证范围

[三轮穷举](audit_history_test.mbt)覆盖最多三行的 3,616 种历史；[边界用例](audit_test.mbt)覆盖空窗口、位图、位置变化与 Int32 上限。离线演示构建另用按块解释器核对 1,944 次查询。基础用例、短窗口逐行对照、非法范围、极长单段、跨列复用与输入隔离见测试文件。安装 PyArrow 后，还可以运行 `python checks/check_arrow.py`。它在临时目录运行原有单列对照和两轮筛选对照，覆盖分批输入、输出归并、组合计划及源位置，不会向当前仓库写入测试数据。使用 `--target all` 需要本机同时具备 JS 和 Wasm-GC 运行环境。测试范围见[验证说明](GUIDE.md)。

参考 [Arrow REE 布局](https://arrow.apache.org/docs/format/Columnar.html#run-end-encoded-layout) 与 [PyArrow 过滤语义](https://arrow.apache.org/docs/python/generated/pyarrow.compute.filter.html)。核心库不依赖 Python；可选示例由 PyArrow 负责 IPC 读写，不能当作通用 Arrow 解析器或零拷贝接口。
