# RunSieve / stream · 错位分块筛选（实验接口）

当数据和筛选条件由两端分批到达时，可以一边读一边匹配。两侧各自按原始行序送入，一次提交的行数不必相同。它不按时间戳排序，也不会猜测错行或重复传输。

**怎么选**：已拿到完整整数列和条件，先用根包 `select_runs`；多列共享一份条件，考虑根包 `prepare_runs` / `prepare_rows`。只有不方便等整列到齐，才需要本包。频繁提交极小的块仍有代价。不要把数据切成逐行小块来追求速度。

## 一个能运行的例子

在外部 MoonBit 项目的 `moon.pkg` 中导入（模块依赖须另行配置）：

```moonbit
import {
  "qwerty353323/runsieve" @runsieve,
  "qwerty353323/runsieve/stream" @stream,
}
```

```moonbit
fn main {
  let f = @stream.ChunkedFilter::new(@runsieve.EmitNull)
  f.push_data({ ends: [2, 3], values: [Some(21), Some(98)] }).unwrap()
  f.push_mask({ ends: [2], values: [Some(true)] }).unwrap()
  println(f.output_length())
  f.push_data({ ends: [2], values: [Some(21)] }).unwrap()
  f.push_mask({ ends: [1, 2, 3], values: [Some(false), Some(true), None] }).unwrap()
  let result = f.finish().unwrap()
  for i in 0..<result.ends.length() {
    let end = result.ends[i]
    match result.values[i] {
      Some(value) => println("end=\{end} value=\{value}")
      None => println("end=\{end} null")
    }
  }
}
```

数据是 21、21、98、21、21；条件为真、真、假、真、未知。第一次输出长度是 2。最后 98 被剔除，前后 21 合并，未知行输出空，得到段尾 `[3, 4]`、值 `[21, 空]`。切到 `Drop` 则只剩一个长度为 3 的段。示例为已知合法输入，业务代码应处理 `Err`。

## 控制两侧的积压

如果数据先发了 2 行，条件一次发来 5 行，在最多允许领先 2 行的情况下，要先把条件拆成 4 行和 1 行。使用 `ChunkedFilter::bounded(mode, max_pending=2)` 构造；预算必须为正，否则返回 `BadLimit`。推入后若任一侧将领先超过预算，返回 `Backpressure`，**整块未消费**。可以先补另一侧，或用 `Column::slice` 将过大的块拆小再发。`progress()` 提供两侧累计行数、已匹配行数和未配对段数。

限制的是尚未配对的逻辑行数，不是字节或输出长度；默认构造函数保留原行为。见[赶超、重试及最大行数](bounds_test.mbt)。

## 增量取走输出

不需要反复复制历史结果时，调用 `filter.drain()` 直接接管已匹配部分的输出数组。即使两侧尚未到齐，也能取走已确定的前缀；尚未配对的队列不受影响。每批段尾重新从零计，两个批次交界可能是同值段。若下游需要整列，调用根包的 `Column::concat(batches)` 一次拼接：会重算段尾、合并边界上相邻的同值段，跳过空批。坏块返回 `BadValues`，总长度溢出返回 `BadSlice`。不要把截至目前的全部批次反复拼接。空结果可重复取，已取走的数据不再出现在 `finish()` 中。`output_length()` 始终统计累计保留行数，不因取走而清零。

如果不调用 `drain()`，末尾 `finish()` 的行为与原来一致。不要把同一批次的快照和取走的结果相加。见[重置、错位、极长列测试](drain_test.mbt)。

## 边界

- 段尾从每个块自己的第 0 行算起，是不含右端点的正整数，严格递增；段尾和值的个数相同。空块合法。每侧累计最多 2,147,483,647 行。
- 接受块后即可复用原数组。坏块返回 `BadDataChunk` / `BadMaskChunk`，超长返回 `TooLong`；均不吞掉原有进度。
- `output_length()` 只统计已对齐部分。两侧总行数不同，`finish()` 返回 `LengthMismatch`，可补齐后重试。成功时返回独立快照，之后仍可继续推入。频繁取快照会重复复制所有尚未取走的输出段。
- 只支持 Int32 数据和可空布尔条件。当前实现只排队保存尚未配对的段，在环形队列中合并相邻同值段。匹配每一步至少消耗一侧的一段或剩余部分。按摊还计，整体计算量随输入段数、块数和输出段数线性增长。内存包括输出段和未匹配段的峰值容量，**并非常量内存**。若一侧长期缺席，可用上述有界构造器限制领先量。

测试见 [公开接口](stream_test.mbt)、[缓存复用与顺序](retention_wbtest.mbt)、[分块等价性](chunked_wbtest.mbt)。在模块根目录运行 `moon test --target js --deny-warn`。
