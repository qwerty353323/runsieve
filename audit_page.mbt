///|
/// First exclusive end strictly beyond row. In output order, even a
/// long sequence of different drops costs no extra steps per page.
fn AuditTrail::locate(
  self : AuditTrail,
  row : Int32,
  by_output : Bool,
) -> Int32 {
  let mut lo = 0
  let mut hi = if by_output {
    self.visible.length()
  } else {
    self.ends.length()
  }
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    let stop = if by_output {
      self.ends[self.visible[mid]].output
    } else {
      self.ends[mid].source
    }
    if row < stop {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
fn audit_stage(stage : Int32) -> Int32? {
  if stage == 0 {
    None
  } else {
    Some(stage)
  }
}

///|
/// A kept interval has equal width in both spaces. Translate using
/// its right endpoints, not the sum of two potentially large starts.
fn AuditTrail::clip_audit(
  self : AuditTrail,
  i : Int32,
  start : Int32,
  stop : Int32,
  by_output : Bool,
) -> AuditSpan {
  let p = self.ends[if by_output { self.visible[i] } else { i }]
  let edge = if by_output { p.output } else { p.source }
  let tail = edge - start
  {
    source_start: p.source - tail,
    output_start: if p.dropped == 0 {
      Some(p.output - tail)
    } else {
      None
    },
    length: stop.min(edge) - start,
    first_forced_stage: audit_stage(p.forced),
    dropped_stage: audit_stage(p.dropped),
  }
}

///|
fn AuditTrail::point(
  self : AuditTrail,
  row : Int32,
  by_output : Bool,
) -> Result[AuditSpan, InputError] {
  let capacity = if by_output { self.selected } else { self.length }
  if row < 0 || row >= capacity {
    return Err(BadSlice)
  }
  // Now row + 1 is representable, including the last valid Int32 rank.
  Ok(self.clip_audit(self.locate(row, by_output), row, row + 1, by_output))
}

///|
/// Lookup by original row without constructing a page array. Returns a
/// length-one span even when that row has subsequently been discarded.
pub fn AuditTrail::source_at(
  self : AuditTrail,
  source_row~ : Int32,
) -> Result[AuditSpan, InputError] {
  self.point(source_row, false)
}

///|
/// Lookup by final rank. The answer has length one and absolute offsets
/// within both windows; an empty output has no valid ranks.
pub fn AuditTrail::output_at(
  self : AuditTrail,
  output_row~ : Int32,
) -> Result[AuditSpan, InputError] {
  self.point(output_row, true)
}

///|
fn AuditTrail::page(
  self : AuditTrail,
  start : Int32,
  count : Int32,
  by_output : Bool,
) -> Result[Array[AuditSpan], InputError] {
  let capacity = if by_output { self.selected } else { self.length }
  if start < 0 || count < 0 || start > capacity || count > capacity - start {
    return Err(BadSlice)
  }
  let result = []
  if count == 0 {
    return Ok(result)
  }
  let stop = start + count
  let mut row = start
  let mut i = self.locate(row, by_output)
  while row < stop {
    let span = self.clip_audit(i, row, stop, by_output)
    result.push(span)
    row += span.length
    i += 1
  }
  Ok(result)
}

///|
/// Page original rows, including rows removed by any stage.
/// A length-one request is a point lookup. Both coordinates stay absolute
/// within the pipeline's windows. Out-of-range requests are not empty pages.
pub fn AuditTrail::source_page(
  self : AuditTrail,
  source_offset~ : Int32,
  length~ : Int32,
) -> Result[Array[AuditSpan], InputError] {
  self.page(source_offset, length, false)
}

///|
/// Page surviving rows in final order, retaining first-force boundaries
/// even when their values or their projected plan spans coalesce.
pub fn AuditTrail::output_page(
  self : AuditTrail,
  output_offset~ : Int32,
  length~ : Int32,
) -> Result[Array[AuditSpan], InputError] {
  self.page(output_offset, length, true)
}

///|
fn stage_totals(
  totals : Map[Int32, StageImpact],
  order : Array[Int32],
  stage : Int32,
) -> StageImpact {
  match totals.get(stage) {
    Some(v) => v
    None => {
      order.push(stage)
      {
        stage,
        dropped: 0,
        first_forced: 0,
        forced_survivors: 0,
        dropped_after_force: 0,
      }
    }
  }
}

///|
/// Count each first force once, even if a later filter also forces it.
/// Drops are charged to the removing stage. The returned array is detached.
pub fn AuditTrail::summary(self : AuditTrail) -> AuditSummary {
  let totals : Map[Int32, StageImpact] = Map([])
  let order = []
  let mut cursor = 0
  for p in self.ends {
    let width = p.source - cursor
    cursor = p.source
    if p.forced != 0 {
      let v = stage_totals(totals, order, p.forced)
      totals[p.forced] = {
        ..v,
        first_forced: v.first_forced + width,
        forced_survivors: v.forced_survivors +
        (if p.dropped == 0 { width } else { 0 }),
      }
    }
    if p.dropped != 0 {
      let v = stage_totals(totals, order, p.dropped)
      totals[p.dropped] = {
        ..v,
        dropped: v.dropped + width,
        dropped_after_force: v.dropped_after_force +
        (if p.forced == 0 { 0 } else { width }),
      }
    }
  }
  order.sort()
  {
    input_rows: self.length,
    output_rows: self.selected,
    stage_count: self.stages,
    span_count: self.ends.length(),
    impacts: order.map(i => totals[i]),
  }
}
