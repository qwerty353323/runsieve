///|
/// Two histories with identical final source rows and forced-null flags.
/// Markers are filter events, not claims about raw data or external causes.
fn stage(flags : Array[Bool?]) -> @runsieve.SelectionPlan {
  @runsieve.prepare_rows(
    flags,
    mask_offset=0,
    length=flags.length(),
    mode=EmitNull,
  ).unwrap()
}

///|
fn main {
  let k = Some(true)
  let d = Some(false)
  let left = @runsieve.audit_pipeline([
    stage([k, None, d, k, None, k]),
    stage([k, k, None, d, k]),
  ]).unwrap()
  let right = @runsieve.audit_pipeline([
    stage([k, k, None, None, d, k]),
    stage([k, None, d, k, k]),
  ]).unwrap()
  let diff = left.compare(right).unwrap()
  let raw = @runsieve.Column::from_rows([
    Some(10),
    Some(20),
    Some(30),
    Some(40),
    Some(50),
    Some(60),
  ])
  let x = left.plan().apply(raw, data_offset=0).unwrap()
  let y = right.plan().apply(raw, data_offset=0).unwrap()
  let equal = x.values == y.values && x.ends == y.ends
  println("same output: \{equal}; same fused plan: \{diff.same_plan}")
  println(
    "changed histories: \{diff.changed_history}; first source: \{diff.first_change.unwrap()}",
  )
  // The two pipelines run the sensor and range checks in opposite order.
  let named = left
    .compare_by_rule(right, left=["sensor", "range"], right=["range", "sensor"])
    .unwrap()
  println(
    "changed by rule: \{named.changed_history}; first source: \{named.first_change.unwrap()}",
  )
  // Both pipelines have already removed these rows. Read from the input.
  let review = left
    .changed_sources_by_rule(right, left=["sensor", "range"], right=[
      "range", "sensor",
    ])
    .unwrap()
  let parts = review
    .trace(output_offset=0, length=review.output_length())
    .unwrap()
  let values = review.apply(raw, data_offset=0).unwrap().values
  println(
    "review original rows \{parts[0].source_start} and \{parts[1].source_start}: \{values[0].unwrap()}, \{values[1].unwrap()}",
  )
  for i, trail in [left, right] {
    let a = trail.output_page(output_offset=1, length=1).unwrap()[0]
    let b = trail.source_page(source_offset=2, length=1).unwrap()[0]
    let c = trail.source_page(source_offset=4, length=1).unwrap()[0]
    let name = if i == 0 { "left" } else { "right" }
    let before = c.first_forced_stage is Some(_)
    println(
      "\{name}: output 1 first forced at stage \{a.first_forced_stage.unwrap()}",
    )
    println("\{name}: source 2 dropped at stage \{b.dropped_stage.unwrap()}")
    println("\{name}: source 4 forced before drop: \{before}")
  }
}
