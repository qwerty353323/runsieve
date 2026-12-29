///|
// The demo edits six equal-width source blocks. Its second control row
// is aligned to the source for display only: omit all blocks that did
// not reach the second stage before constructing the second plan.
fn flags(text : String) -> Array[Bool?]? {
  if text.length() != 6 {
    return None
  }
  let rows = []
  for c in text {
    match c {
      'K' => rows.push(Some(true))
      'D' => rows.push(Some(false))
      'N' => rows.push(None)
      _ => return None
    }
  }
  Some(rows)
}

///|
fn scaled_plan(rows : Array[Bool?], width : Int32) -> @runsieve.SelectionPlan {
  let short = @runsieve.Column::from_rows(rows)
  let mask = { ..short, ends: short.ends.map(end => end * width), }
  @runsieve.prepare_runs(
    mask,
    mask_offset=0,
    length=rows.length() * width,
    mode=EmitNull,
  ).unwrap()
}

///|
fn pipeline(
  first : String,
  second : String,
  width : Int32,
) -> @runsieve.AuditTrail? {
  guard flags(first) is Some(a) else { return None }
  guard flags(second) is Some(b) else { return None }
  let remaining = []
  for i, value in a {
    if value != Some(false) {
      remaining.push(b[i])
    }
  }
  let plans = [scaled_plan(a, width), scaled_plan(remaining, width)]
  Some(@runsieve.audit_pipeline(plans).unwrap())
}

///|
// Expose an optional coordinate as a JSON number or null, not a singleton array.
fn nullable(n : Int32?) -> Json {
  match n {
    Some(x) => @json.to_json(x)
    None => @json.to_json(n)
  }
}

///|
fn interval(s : @runsieve.AuditSpan) -> Json {
  {
    "source": @json.to_json(s.source_start),
    "output": nullable(s.output_start),
    "length": @json.to_json(s.length),
    "forced": nullable(s.first_forced_stage),
    "dropped": nullable(s.dropped_stage),
  }
}

///|
fn describe(
  trail : @runsieve.AuditTrail,
  offset : Int32,
  by_output : Bool,
) -> Json {
  let summary = trail.summary()
  let output = trail
    .output_page(output_offset=0, length=summary.output_rows)
    .unwrap()
  let point = if by_output {
    trail.output_page(output_offset=offset, length=1)
  } else {
    trail.source_page(source_offset=offset, length=1)
  }
  let hit = match point {
    Ok(spans) => interval(spans[0])
    Err(_) => nullable(None)
  }
  {
    "rows": @json.to_json(summary.output_rows),
    "pieces": @json.to_json(summary.span_count),
    "output": @json.to_json(output.map(interval)),
    "point": hit,
  }
}

///|
/// A small, synthetic, two-stage comparison. K = keep, D = drop, N = force
/// null. A point beyond one side's final output is null on that side only.
/// This is a demo adapter, not a general wire format.
#export_name("compare_blocks")
pub fn compare_blocks(
  first_a : String,
  second_a : String,
  first_b : String,
  second_b : String,
  width : Int32,
  offset : Int32,
  by_output : Bool,
) -> String {
  if width <= 0 || width > 2147483647 / 6 || offset < 0 || offset >= 6 * width {
    return "{\"error\":\"BadSlice\"}"
  }
  guard pipeline(first_a, second_a, width) is Some(a) else {
    return "{\"error\":\"BadMask\"}"
  }
  guard pipeline(first_b, second_b, width) is Some(b) else {
    return "{\"error\":\"BadMask\"}"
  }
  let diff = a.compare(b).unwrap()
  let answer : Json = {
    "left": describe(a, offset, by_output),
    "right": describe(b, offset, by_output),
    "same": @json.to_json(diff.same_plan),
    "changed": @json.to_json(diff.changed_history),
    "survival": @json.to_json(diff.changed_survival),
    "flag": @json.to_json(diff.changed_force_flag),
    "shifted": @json.to_json(diff.shifted_survivors),
    "first": nullable(diff.first_change),
  }
  answer.stringify()
}
