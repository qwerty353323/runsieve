///|
/// Compare positions in the same original window, not data values.
/// changed_history counts a different first-force or drop event, once
/// per row. shifted_survivors can change due to deletion elsewhere.
/// Events match by stage position in compare and by ID in compare_by_rule.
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
/// Compare by stage position. Inserting a stage before an event changes
/// its position even when exactly the same rule caused the event.
pub fn AuditTrail::compare(
  self : AuditTrail,
  other : AuditTrail,
) -> Result[AuditComparison, InputError] {
  if self.length != other.length {
    return Err(BadSlice)
  }
  Ok(self.compare_events(other, None, None))
}

///|
/// Compare the first forced-null and drop events by rule ID rather
/// than position. Supply one ID per stage on each side, in execution
/// order, including stages with no events. The two pipelines can use
/// different rules and have different stage counts. IDs are compared
/// as exact strings; callers are responsible for their meanings.
/// BadSlice: different source lengths or a list of the wrong length.
/// BadValues: an empty ID or a duplicate ID within either list.
pub fn AuditTrail::compare_by_rule(
  self : AuditTrail,
  other : AuditTrail,
  left~ : Array[String],
  right~ : Array[String],
) -> Result[AuditComparison, InputError] {
  self.rule_delta(other, left, right, None)
}

///|
/// Select original rows whose first force or drop differs after rule
/// alignment. The plan applies to any column on the shared input window,
/// not to a filtered output. Both sides can already have dropped a row.
/// This plan never forces nulls. ID validation is as in compare_by_rule.
pub fn AuditTrail::changed_sources_by_rule(
  self : AuditTrail,
  other : AuditTrail,
  left~ : Array[String],
  right~ : Array[String],
) -> Result[SelectionPlan, InputError] {
  let spans = []
  match self.rule_delta(other, left, right, Some(spans)) {
    Err(e) => Err(e)
    Ok(diff) =>
      Ok({ length: self.length, selected: diff.changed_history, spans, })
  }
}

///|
fn AuditTrail::rule_delta(
  self : AuditTrail,
  other : AuditTrail,
  left : Array[String],
  right : Array[String],
  collect : Array[(Int32, Int32, Bool)]?,
) -> Result[AuditComparison, InputError] {
  if self.length != other.length ||
    left.length() != self.stages ||
    right.length() != other.stages {
    return Err(BadSlice)
  }
  // Resolve strings once per stage, never once per span. Left stages
  // are positive, so zero can mark an ID already consumed on the right.
  let ids : Map[String, Int32] = Map([])
  for i, name in left {
    if name == "" || ids.contains(name) {
      return Err(BadValues)
    }
    ids[name] = i + 1
  }
  let aligned : Array[Int32] = []
  for name in right {
    if name == "" {
      return Err(BadValues)
    }
    match ids.get(name) {
      Some(0) => return Err(BadValues)
      Some(stage) => aligned.push(stage)
      // A right-only event matches neither a left event nor "no event".
      None => aligned.push(-1)
    }
    ids[name] = 0
  }
  Ok(self.compare_events(other, Some(aligned), collect))
}

///|
fn left_stage(stage : Int32, aligned : Array[Int32]) -> Int32 {
  if stage == 0 {
    0
  } else {
    aligned[stage - 1]
  }
}

///|
// Both public comparisons use the same source intervals. Changing
// rule names cannot affect survival, force flags or output positions.
fn AuditTrail::compare_events(
  self : AuditTrail,
  other : AuditTrail,
  aligned : Array[Int32]?,
  collect : Array[(Int32, Int32, Bool)]?,
) -> AuditComparison {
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
    let changed = match aligned {
      None => a.forced != b.forced || a.dropped != b.dropped
      Some(ids) =>
        a.forced != left_stage(b.forced, ids) ||
        a.dropped != left_stage(b.dropped, ids)
    }
    if changed {
      if first_change is None {
        first_change = Some(row)
      }
      changed_history += width
      // The review window is the original source. Merge across event
      // boundaries, but never across a gap of unchanged source rows.
      if collect is Some(spans) {
        ignore(keep_span(spans, row, stop, Some(true), Drop))
      }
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
  {
    same_plan: changed_survival == 0 && changed_force_flag == 0,
    changed_history,
    changed_survival,
    changed_force_flag,
    shifted_survivors,
    first_change,
  }
}
