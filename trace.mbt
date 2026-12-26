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
  if output_offset < 0 ||
    length < 0 ||
    output_offset > self.selected ||
    length > self.selected - output_offset {
    return Err(BadSlice)
  }
  let out = []
  if length == 0 {
    return Ok(out)
  }
  let end = output_offset + length
  let mut base = 0
  for span in self.spans {
    let (lo, hi, forced_null) = span
    let limit = base + (hi - lo)
    if limit > output_offset {
      let output_start = base.max(output_offset)
      out.push({
        output_start,
        source_start: lo + (output_start - base),
        length: limit.min(end) - output_start,
        forced_null,
      })
    }
    if limit >= end {
      break
    }
    base = limit
  }
  Ok(out)
}
