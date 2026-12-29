///|
/// Compare positions in the same original window, not data values.
/// changed_history counts a different first-force or drop stage, once
/// per row. shifted_survivors can change due to deletion elsewhere.
/// These counts can overlap. first_change is in source coordinates.
#derive(Eq)
pub(all) struct AuditComparison {
  same_plan : Bool
  changed_history : Int32
  changed_survival : Int32
  changed_force_flag : Int32
  shifted_survivors : Int32
  first_change : Int32?
}

///|
/// Compare two pipelines with a common input length in one linear pass.
/// Stage numbers are literal. Extra stages without an observable event
/// do not by themselves count as a difference. changed_force_flag only
/// counts shared survivors whose final forced-null flags disagree.
pub fn AuditTrail::compare(
  self : AuditTrail,
  other : AuditTrail,
) -> Result[AuditComparison, InputError] {
  if self.length != other.length {
    return Err(BadSlice)
  }
  let mut i = 0
  let mut j = 0
  let mut row = 0
  let mut changed_history = 0
  let mut changed_survival = 0
  let mut changed_force_flag = 0
  let mut shifted_survivors = 0
  let mut first_change = None
  while row < self.length {
    let a = self.ends[i]
    let b = other.ends[j]
    let stop = a.source.min(b.source)
    let width = stop - row
    if a.forced != b.forced || a.dropped != b.dropped {
      if first_change is None {
        first_change = Some(row)
      }
      changed_history += width
    }
    if (a.dropped == 0) != (b.dropped == 0) {
      changed_survival += width
    } else if a.dropped == 0 {
      if (a.forced == 0) != (b.forced == 0) {
        changed_force_flag += width
      }
      // Output position minus source position is constant on a survivor.
      if a.output - a.source != b.output - b.source {
        shifted_survivors += width
      }
    }
    row = stop
    if row == a.source {
      i += 1
    }
    if row == b.source {
      j += 1
    }
  }
  Ok({
    same_plan: changed_survival == 0 && changed_force_flag == 0,
    changed_history,
    changed_survival,
    changed_force_flag,
    shifted_survivors,
    first_change,
  })
}
