///|
/// One interval of original rows with the same filter history. Stages start at
/// 1. A raw null is not a filter event. A removed row may have been forced
/// null earlier; it has no final output coordinate.
#derive(Eq)
pub(all) struct AuditSpan {
  source_start : Int32
  output_start : Int32?
  length : Int32
  first_forced_stage : Int32?
  dropped_stage : Int32?
}

///|
/// Counts per stage, not per data column. First forces count only once.
/// forced_survivors are attributed to the first force, not the last mask.
#derive(Eq)
pub(all) struct StageImpact {
  stage : Int32
  dropped : Int32
  first_forced : Int32
  forced_survivors : Int32
  dropped_after_force : Int32
}

///|
/// Sparse, in stage order. Stages with neither a first force nor a drop
/// are omitted, even if they repeat an earlier force.
#derive(Eq)
pub(all) struct AuditSummary {
  input_rows : Int32
  output_rows : Int32
  stage_count : Int32
  span_count : Int32
  impacts : Array[StageImpact]
}

///|
/// Source ends strictly increase. Output ends may plateau across drops.
/// Zero is a private "no event" sentinel for the two one-based stage IDs.
priv struct AuditEnd {
  source : Int32
  output : Int32
  forced : Int32
  dropped : Int32
}

///|
/// A complete partition of the original input, not just surviving rows.
/// No per-row table, intermediate column or copy of the stage masks.
struct AuditTrail {
  length : Int32
  selected : Int32
  stages : Int32
  ends : Array[AuditEnd]
  // Indices of surviving pieces, not a second copy of their labels.
  visible : Array[Int32]
}

///|
/// Append a nonempty piece. Adjacent pieces with identical labels are
/// interchangeable for all future selections and for both query directions.
fn close_audit(
  ends : Array[AuditEnd],
  visible : Array[Int32],
  source : Int32,
  forced : Int32,
  dropped : Int32,
) -> Unit {
  let k = ends.length()
  let mut output = 0
  let mut start = 0
  let mut merge = false
  if k > 0 {
    let last = ends[k - 1]
    start = last.source
    output = last.output
    merge = last.forced == forced && last.dropped == dropped
  }
  if dropped == 0 {
    output += source - start
  }
  let end = { source, output, forced, dropped, }
  if merge {
    ends[k - 1] = end
  } else {
    if dropped == 0 {
      visible.push(k)
    }
    ends.push(end)
  }
}

///|
/// Start a history with one stage. Gaps between kept spans are the rows
/// removed by this stage. Use the original plans, not an already fused plan.
pub fn SelectionPlan::audit(self : SelectionPlan) -> AuditTrail {
  let ends = []
  let visible = []
  let mut cursor = 0
  for part in self.spans {
    let (lo, hi, fill) = part
    if cursor < lo {
      close_audit(ends, visible, lo, 0, 1)
    }
    close_audit(ends, visible, hi, if fill { 1 } else { 0 }, 0)
    cursor = hi
  }
  if cursor < self.length {
    close_audit(ends, visible, self.length, 0, 1)
  }
  { length: self.length, selected: self.selected, stages: 1, ends, visible, }
}

///|
/// Compose two consecutive histories. Only survivors of the left side
/// consume input on the right. Stage IDs on the right are local until here.
/// Two monotone cursors take O(left spans + right spans) time.
pub fn AuditTrail::compose(
  self : AuditTrail,
  next : AuditTrail,
) -> Result[AuditTrail, InputError] {
  if self.selected != next.length || self.stages > 2147483647 - next.stages {
    return Err(BadSlice)
  }
  let stages = self.stages + next.stages
  if next.ends.is_empty() ||
    (
      next.ends.length() == 1 &&
      next.ends[0].forced == 0 &&
      next.ends[0].dropped == 0
    ) {
    return Ok({ ..self, stages, })
  }
  let ends = []
  let visible = []
  let mut origin = 0
  let mut rank = 0
  let mut j = 0
  for left in self.ends {
    if left.dropped != 0 {
      close_audit(ends, visible, left.source, left.forced, left.dropped)
      origin = left.source
      continue
    }
    while rank < left.output {
      let right = next.ends[j]
      let boundary = left.output.min(right.source)
      // Subtract first, even when both endpoints are near Int32.max.
      origin += boundary - rank
      let forced = if left.forced != 0 || right.forced == 0 {
        left.forced
      } else {
        self.stages + right.forced
      }
      let dropped = if right.dropped == 0 {
        0
      } else {
        self.stages + right.dropped
      }
      close_audit(ends, visible, origin, forced, dropped)
      rank = boundary
      if rank == right.source {
        j += 1
      }
    }
  }
  Ok({ length: self.length, selected: next.selected, stages, ends, visible, })
}

///|
fn join_audits(
  plans : Array[SelectionPlan],
  lo : Int32,
  hi : Int32,
) -> AuditTrail {
  if hi - lo == 1 {
    return plans[lo].audit()
  }
  let mid = lo + ((hi - lo) >> 1)
  let left = join_audits(plans, lo, mid)
  let right = join_audits(plans, mid, hi)
  // Window adjacency has already been checked. The sum of stage counts
  // in this subtree is hi - lo, which fits in an array index.
  left.compose(right).unwrap()
}

///|
/// Compile a nonempty pipeline in balanced order. An empty list has no
/// source extent. One level visits at most the sum of its children's
/// partition sizes. No step expands a run into its logical rows.
pub fn audit_pipeline(
  plans : Array[SelectionPlan],
) -> Result[AuditTrail, InputError] {
  if plans.is_empty() {
    return Err(BadSlice)
  }
  for i in 1..<plans.length() {
    if plans[i - 1].selected != plans[i].length {
      return Err(BadSlice)
    }
  }
  Ok(join_audits(plans, 0, plans.length()))
}

///|
/// Forget stage IDs. Canonicalize anew: two different first-force stages
/// may become a single forced span after projection.
pub fn AuditTrail::plan(self : AuditTrail) -> SelectionPlan {
  let spans = []
  let mut start = 0
  for part in self.ends {
    if part.dropped == 0 {
      let flag = if part.forced == 0 { Some(true) } else { None }
      ignore(keep_span(spans, start, part.source, flag, EmitNull))
    }
    start = part.source
  }
  { length: self.length, selected: self.selected, spans, }
}
