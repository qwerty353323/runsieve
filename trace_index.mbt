///|
/// Zero-based positions within the plan's source window and final output.
/// forced_null is a property of the selection, not of the source value.
#derive(Eq)
pub(all) struct RowLink {
  source_row : Int32
  output_row : Int32
  forced_null : Bool
}

///|
/// The plan owns the spans. For S spans only the S-1 internal output
/// boundaries are candidates for storage. No table for unit widths.
struct TraceIndex {
  plan : SelectionPlan
  output_ends : FixedArray[Int32]
}

///|
/// In general O(S) time and additional space. If each surviving span
/// has width one, the output rank of span i is just i, even with holes
/// in the input. That case needs only O(1) construction and space.
pub fn SelectionPlan::index(self : SelectionPlan) -> TraceIndex {
  let n = self.spans.length()
  if n <= 1 || n == self.selected {
    return { plan: self, output_ends: [], }
  }
  // The final end is self.selected and is known without a probe.
  let output_ends = FixedArray::make(n - 1, 0)
  let mut end = 0
  for i in 0..<(n - 1) {
    let (lo, hi, _) = self.spans[i]
    end += hi - lo
    output_ends[i] = end
  }
  { plan: self, output_ends, }
}

///|
/// Precondition: 0 <= row < selected. The matching span must exist,
/// so the last span is an inclusive upper bound. An end at index i is
/// at least i+1 and at most i+1 + (selected - n). When all spans are
/// units, the interval collapses to [row, row] with no table access.
fn TraceIndex::from_output(self : TraceIndex, row : Int32) -> Int32 {
  let n = self.plan.spans.length()
  let mut lo = (row - (self.plan.selected - n)).max(0)
  let mut hi = row.min(n - 1)
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    if row < self.output_ends[mid] {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
/// Source ends are also strictly increasing. A trailing gap can
/// return n, so here the last span itself is not an upper bound.
fn TraceIndex::from_source(self : TraceIndex, row : Int32) -> Int32 {
  let n = self.plan.spans.length()
  let mut lo = (row - (self.plan.length - n)).max(0)
  let mut hi = (row + 1).min(n)
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    let (_, stop, _) = self.plan.spans[mid]
    if row < stop {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
fn TraceIndex::base(self : TraceIndex, i : Int32) -> Int32 {
  if i == 0 || self.output_ends.length() == 0 {
    i
  } else {
    self.output_ends[i - 1]
  }
}

///|
/// Find the original position of an output row in O(log(S+1)).
pub fn TraceIndex::source_for(
  self : TraceIndex,
  output_row~ : Int32,
) -> Result[RowLink, InputError] {
  if output_row < 0 || output_row >= self.plan.selected {
    return Err(BadSlice)
  }
  let i = self.from_output(output_row)
  let (lo, _, forced_null) = self.plan.spans[i]
  let source_row = lo + (output_row - self.base(i))
  Ok({ source_row, output_row, forced_null, })
}

///|
/// Find where an input row went in O(log(S+1)). Ok(None) means the row
/// was filtered out. An out-of-window position is an error, not a drop.
pub fn TraceIndex::output_for(
  self : TraceIndex,
  source_row~ : Int32,
) -> Result[RowLink?, InputError] {
  if source_row < 0 || source_row >= self.plan.length {
    return Err(BadSlice)
  }
  let i = self.from_source(source_row)
  if i == self.plan.spans.length() {
    return Ok(None)
  }
  let (lo, _, forced_null) = self.plan.spans[i]
  if source_row < lo {
    return Ok(None)
  }
  let output_row = self.base(i) + (source_row - lo)
  Ok(Some({ source_row, output_row, forced_null, }))
}

///|
/// Same coordinates and errors as SelectionPlan::trace. Seek to the
/// first overlapping span, then visit only the K returned spans.
pub fn TraceIndex::trace(
  self : TraceIndex,
  output_offset~ : Int32,
  length~ : Int32,
) -> Result[Array[SourceSpan], InputError] {
  if !self.plan.valid_range(output_offset, length) {
    return Err(BadSlice)
  }
  if length == 0 {
    return Ok([])
  }
  let first = self.from_output(output_offset)
  Ok(self.plan.trace_from(first, self.base(first), output_offset, length))
}
