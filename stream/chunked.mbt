///|
/// Two asynchronous, ordered streams. Each push first validates the whole
/// column, then matches runs; only unmatched spans are retained.
#derive(Eq, Debug)
pub enum ChunkError {
  BadDataChunk
  BadMaskChunk
  TooLong
  LengthMismatch
  CoreError
  BadLimit
  Backpressure
}

///|
/// Each pending run owns its remaining width and a copied scalar. No references
/// to caller-owned arrays survive push_*. Only the leading side can have a
/// backlog. Capacity grows with the high-water mark of unmatched runs.
priv struct Pending[T] {
  mut widths : Array[Int32]
  mut values : Array[T?]
  mut head : Int32
  mut count : Int32
}

///|
fn[T] Pending::new() -> Pending[T] {
  {
    widths: Array::make(8, 0),
    values: Array::make(8, None),
    head: 0,
    count: 0,
  }
}

///|
/// Map an offset from the front to a slot without overflowing head + offset.
fn[T] Pending::slot(self : Pending[T], offset : Int32) -> Int32 {
  let span = self.widths.length() - self.head
  if offset >= span {
    offset - span
  } else {
    self.head + offset
  }
}

///|
fn[T : Eq] Pending::enqueue(self : Pending[T], value : T?, n : Int32) -> Unit {
  if self.count > 0 {
    let last = self.slot(self.count - 1)
    if self.values[last] == value {
      self.widths[last] += n
      return
    }
  }
  if self.count == self.widths.length() {
    let cap = if self.count > 1073741823 { 2147483647 } else { self.count * 2 }
    let ws = Array::make(cap, 0)
    let vs : Array[T?] = Array::make(cap, None)
    for j in 0..<self.count {
      let i = self.slot(j)
      ws[j] = self.widths[i]
      vs[j] = self.values[i]
    }
    self.widths = ws
    self.values = vs
    self.head = 0
  }
  let pos = self.slot(self.count)
  self.widths[pos] = n
  self.values[pos] = value
  self.count += 1
}

///|
/// Called only for a positive width no larger than the front run.
fn[T] Pending::advance(self : Pending[T], n : Int32) -> Unit {
  let i = self.head
  let left = self.widths[i] - n
  self.widths[i] = left
  if left == 0 {
    self.values[i] = None
    self.head = self.slot(1)
    self.count -= 1
  }
}

///|
struct ChunkedFilter {
  mode : @runsieve.NullMode
  data : Pending[Int32]
  mask : Pending[Bool]
  max_pending : Int64
  mut data_total : Int64
  mut mask_total : Int64
  mut kept : Int32
  mut drained : Int32
  mut out_ends : Array[Int32]
  mut out_vals : Array[Int32?]
}

///|
fn[T] chunk_extent(c : @runsieve.Column[T]) -> Int32 {
  if c.ends.length() != c.values.length() {
    return -1
  }
  let mut last = 0
  for end in c.ends {
    if end <= last {
      return -1
    }
    last = end
  }
  last
}

///|
/// Construct a filter; the condition's null policy cannot change midstream.
pub fn ChunkedFilter::new(mode : @runsieve.NullMode) -> ChunkedFilter {
  new_filter(mode, 2147483647L)
}

///|
fn new_filter(mode : @runsieve.NullMode, max_pending : Int64) -> ChunkedFilter {
  {
    mode,
    max_pending,
    data: Pending::new(),
    mask: Pending::new(),
    data_total: 0L,
    mask_total: 0L,
    kept: 0,
    drained: 0,
    out_ends: [],
    out_vals: [],
  }
}

///|
fn ChunkedFilter::emit(self : ChunkedFilter, v : Int32?, width : Int32) -> Unit {
  self.kept += width
  let batch_end = self.kept - self.drained
  let count = self.out_ends.length()
  if count > 0 && self.out_vals[count - 1] == v {
    self.out_ends[count - 1] = batch_end
  } else {
    self.out_ends.push(batch_end)
    self.out_vals.push(v)
  }
}

///|
/// A match consumes a prefix of each stream, independent of arrival order.
fn ChunkedFilter::apply_span(
  self : ChunkedFilter,
  value : Int32?,
  flag : Bool?,
  n : Int32,
) -> Unit {
  if flag == Some(true) {
    self.emit(value, n)
  } else if flag == None && self.mode == @runsieve.EmitNull {
    self.emit(None, n)
  }
}

///|
/// Data buffers may be reused by the caller as soon as this call returns.
/// Invalid blocks do not consume any previously accepted data or condition.
pub fn ChunkedFilter::push_data(
  self : ChunkedFilter,
  chunk : @runsieve.Column[Int32],
) -> Result[Unit, ChunkError] {
  let n = chunk_extent(chunk)
  if n < 0 {
    return Err(BadDataChunk)
  }
  if self.data_total + n.to_int64() > 2147483647L {
    return Err(TooLong)
  }
  if self.data_total + n.to_int64() - self.mask_total > self.max_pending {
    return Err(Backpressure)
  }
  self.data_total += n.to_int64()
  let q = self.mask
  let mut pos = 0
  for i in 0..<chunk.ends.length() {
    let v = chunk.values[i]
    let end = chunk.ends[i]
    while pos < end && q.count > 0 {
      let w = (end - pos).min(q.widths[q.head])
      self.apply_span(v, q.values[q.head], w)
      q.advance(w)
      pos += w
    }
    if pos < end {
      self.data.enqueue(v, end - pos)
    }
    pos = end
  }
  Ok(())
}

///|
/// Supply a compressed condition block independently of the data boundaries.
pub fn ChunkedFilter::push_mask(
  self : ChunkedFilter,
  chunk : @runsieve.Column[Bool],
) -> Result[Unit, ChunkError] {
  let n = chunk_extent(chunk)
  if n < 0 {
    return Err(BadMaskChunk)
  }
  if self.mask_total + n.to_int64() > 2147483647L {
    return Err(TooLong)
  }
  if self.mask_total + n.to_int64() - self.data_total > self.max_pending {
    return Err(Backpressure)
  }
  self.mask_total += n.to_int64()
  let q = self.data
  let mut pos = 0
  for i in 0..<chunk.ends.length() {
    let v = chunk.values[i]
    let end = chunk.ends[i]
    while pos < end && q.count > 0 {
      let w = (end - pos).min(q.widths[q.head])
      self.apply_span(q.values[q.head], v, w)
      q.advance(w)
      pos += w
    }
    if pos < end {
      self.mask.enqueue(v, end - pos)
    }
    pos = end
  }
  Ok(())
}

///|
/// Lifetime retained row count for the matched prefix, including drained batches.
pub fn ChunkedFilter::output_length(self : ChunkedFilter) -> Int32 {
  self.kept
}

///|
/// Return a detached snapshot of undrained output at equal input lengths.
/// A length mismatch is recoverable: supply the missing rows, then retry.
pub fn ChunkedFilter::finish(
  self : ChunkedFilter,
) -> Result[@runsieve.Column[Int32], ChunkError] {
  if self.data_total != self.mask_total {
    return Err(LengthMismatch)
  }
  if self.data.count != 0 || self.mask.count != 0 {
    return Err(CoreError)
  }
  Ok({ ends: self.out_ends.copy(), values: self.out_vals.copy(), })
}
