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
/// An opt-in index for repeated provenance lookups. It shares the immutable
/// plan and stores one cumulative output end per selected span, not per row.
struct TraceIndex {
  plan : SelectionPlan
  output_ends : Array[Int32]
}

///|
/// Build in O(S) time and O(S) additional space for S selected spans.
/// No data column or original mask is needed.
pub fn SelectionPlan::index(self : SelectionPlan) -> TraceIndex {
  let output_ends = []
  let mut end = 0
  for s in self.spans {
    let (lo, hi, _) = s
    end += hi - lo
    output_ends.push(end)
  }
  { plan: self, output_ends, }
}

///|
/// Find the first span whose exclusive end is greater than row. Source
/// space may have gaps; output space is dense and starts at zero.
fn TraceIndex::find(self : TraceIndex, row : Int32, by_output~ : Bool) -> Int32 {
  let mut lo = 0
  let mut hi = self.output_ends.length()
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    let end = if by_output {
      self.output_ends[mid]
    } else {
      let (_, stop, _) = self.plan.spans[mid]
      stop
    }
    if row < end {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
fn TraceIndex::base(self : TraceIndex, i : Int32) -> Int32 {
  if i == 0 {
    0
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
  let i = self.find(output_row, by_output=true)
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
  let i = self.find(source_row, by_output=false)
  if i == self.output_ends.length() {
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
  let first = self.find(output_offset, by_output=true)
  Ok(self.plan.trace_from(first, self.base(first), output_offset, length))
}
