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
  let spans = []
  let mut j = 0
  let mut base = 0
  for s in self.spans {
    if j == next.spans.length() {
      break
    }
    let (lo, hi, forced) = s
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
