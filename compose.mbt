///|
/// Selecting every row is not enough: a null flag still changes provenance.
fn SelectionPlan::passes_through(self : SelectionPlan) -> Bool {
  if self.spans.length() != 1 || self.selected != self.length {
    return false
  }
  let (_, _, forced) = self.spans[0]
  !forced
}

///|
/// Return a safe scan start and its output rank. The offset is a valid
/// position in this plan's output, not in the original source window.
fn SelectionPlan::compose_start(
  self : SelectionPlan,
  offset : Int32,
) -> (Int32, Int32) {
  let n = self.spans.length()
  if self.selected == n {
    // Each span contributes exactly one row.
    return (offset, offset)
  }
  // Each span in the required suffix has at least one output row.
  // Only walk backwards when this visits at most half the spans.
  if self.selected - offset > n / 2 {
    return (0, 0)
  }
  let mut i = n
  let mut rank = self.selected
  while rank > offset {
    i -= 1
    let (lo, hi, _) = self.spans[i]
    rank -= hi - lo
  }
  (i, rank)
}

///|
/// Fuse a second filter defined on this plan's *output* into a plan over
/// the original window. A surviving row is forced null if either stage
/// emitted null. No intermediate data column or row mask is allocated.
pub fn SelectionPlan::compose(
  self : SelectionPlan,
  next : SelectionPlan,
) -> Result[SelectionPlan, InputError] {
  if self.selected != next.length {
    return Err(BadSlice)
  }
  // Completed plans are immutable; sharing one avoids rebuilding its spans.
  if next.passes_through() {
    return Ok(self)
  }
  if self.passes_through() {
    return Ok(next)
  }
  if next.selected == 0 {
    return Ok({ length: self.length, selected: 0, spans: [], })
  }
  let (offset, _, fill) = next.spans[0]
  // A single plain window of unit spans is already canonical.
  // A forced null could merge adjacent spans, so it still needs the scan.
  if next.spans.length() == 1 && !fill && self.spans.length() == self.selected {
    let spans = Array::makei(next.selected, i => self.spans[offset + i])
    return Ok({ length: self.length, selected: next.selected, spans, })
  }
  let (first, initial_rank) = self.compose_start(offset)
  let spans = []
  let mut j = 0
  let mut base = initial_rank
  for i in first..<self.spans.length() {
    if j == next.spans.length() {
      break
    }
    let (lo, hi, forced) = self.spans[i]
    let limit = base + (hi - lo)
    while j < next.spans.length() {
      let (a, b, force_next) = next.spans[j]
      if a >= limit {
        break
      }
      // Subtract before adding to keep each intermediate in Int32.
      let left = lo + (a.max(base) - base)
      let right = lo + (b.min(limit) - base)
      let flag = if forced || force_next { None } else { Some(true) }
      ignore(keep_span(spans, left, right, flag, EmitNull))
      if b > limit {
        break
      }
      j += 1
    }
    base = limit
  }
  Ok({ length: self.length, selected: next.selected, spans, })
}
