///|
/// One contiguous piece of the requested output. Positions are zero-based
/// within the complete plan output and its original input window respectively.
/// A forced null describes the condition, not the underlying data value.
#derive(Eq)
pub(all) struct SourceSpan {
  output_start : Int32
  source_start : Int32
  length : Int32
  forced_null : Bool
}

///|
/// Explain a range without consulting the data column or expanding runs.
/// The returned array is detached. Add data_offset to source_start when
/// looking up an independently offset data column.
pub fn SelectionPlan::trace(
  self : SelectionPlan,
  output_offset~ : Int32,
  length~ : Int32,
) -> Result[Array[SourceSpan], InputError] {
  if !self.valid_range(output_offset, length) {
    return Err(BadSlice)
  }
  Ok(self.trace_from(0, 0, output_offset, length))
}

///|
fn SelectionPlan::valid_range(
  self : SelectionPlan,
  start : Int32,
  length : Int32,
) -> Bool {
  start >= 0 &&
  length >= 0 &&
  start <= self.selected &&
  length <= self.selected - start
}

///|
/// Both sequential and indexed traces clip the same spans. Callers
/// validate the range before seeking; base is the rank of the first span.
fn SelectionPlan::trace_from(
  self : SelectionPlan,
  first : Int32,
  base : Int32,
  output_offset : Int32,
  length : Int32,
) -> Array[SourceSpan] {
  let out = []
  if length == 0 {
    return out
  }
  let end = output_offset + length
  let mut rank = base
  let mut i = first
  while i < self.spans.length() && rank < end {
    let (lo, hi, forced_null) = self.spans[i]
    let limit = rank + (hi - lo)
    if limit > output_offset {
      let output_start = rank.max(output_offset)
      out.push({
        output_start,
        source_start: lo + (output_start - rank),
        length: limit.min(end) - output_start,
        forced_null,
      })
    }
    rank = limit
    i += 1
  }
  out
}
