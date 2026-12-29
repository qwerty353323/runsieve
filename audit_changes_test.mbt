///|
test "both versions drop a row but its first force changes" {
  let k = Some(true)
  let d = Some(false)
  let a = @runsieve.audit_pipeline([
    event_plan([k, None, d, k, None, k]),
    event_plan([k, k, None, d, k]),
  ]).unwrap()
  let b = @runsieve.audit_pipeline([
    event_plan([k, k, None, None, d, k]),
    event_plan([k, None, d, k, k]),
  ]).unwrap()
  let left = ["sensor", "range"]
  let right = ["range", "sensor"]
  let diff = a.compare_by_rule(b, left~, right~).unwrap()
  let rows = a.changed_sources_by_rule(b, left~, right~).unwrap()
  assert_true(diff.same_plan && diff.changed_history == 2)
  assert_true(rows.output_length() == diff.changed_history)
  let back = b.changed_sources_by_rule(a, left=right, right=left).unwrap()
  left[0] = "changed after selection"
  let raw = @runsieve.Column::from_rows([
    Some(0),
    Some(1),
    Some(2),
    Some(3),
    Some(4),
    Some(5),
  ])
  for plan in [rows, back] {
    let out = plan.apply(raw, data_offset=0).unwrap()
    assert_true(out.ends == [1, 2] && out.values == [Some(2), Some(4)])
    let second = plan.compose(event_plan([d, k])).unwrap()
    assert_true(
      second.index().source_for(output_row=0).unwrap().source_row == 4,
    )
  }
}

///|
test "merge adjacent differences, skip pure shifts and preserve raw nulls" {
  let k = Some(true)
  let d = Some(false)
  let a = event_plan([k, d, None, k, k, d, k]).audit()
  let b = event_plan([k, k, k, k, None, k, k]).audit()
  let plan = a.changed_sources_by_rule(b, left=["x"], right=["x"]).unwrap()
  let parts = plan.trace(output_offset=0, length=4).unwrap()
  assert_true(
    parts ==
    [
      { source_start: 1, output_start: 0, length: 2, forced_null: false, },
      { source_start: 4, output_start: 2, length: 2, forced_null: false, },
    ],
  )
  let raw = @runsieve.Column::from_rows([
    Some("pad"),
    Some("A"),
    Some("B"),
    None,
    Some("X"),
    None,
    Some("Y"),
    Some("Z"),
  ])
  let out = plan.apply(raw, data_offset=1).unwrap()
  assert_true(
    out.ends == [1, 3, 4] && out.values == [Some("B"), None, Some("Y")],
  )
  assert_true(plan.index().output_for(source_row=3) == Ok(None))
  assert_true(plan.index().output_for(source_row=6) == Ok(None))
}

///|
test "inserted no-op, renamed event, and repeats without a new first event" {
  let k = Some(true)
  let d = Some(false)
  let effect = event_plan([d, k, None, k])
  let a = effect.audit()
  let b = @runsieve.audit_pipeline([
    event_plan([k, k, k, k]),
    effect,
    event_plan([k, None, k]),
  ]).unwrap()
  let same = a
    .changed_sources_by_rule(b, left=["x"], right=["before", "x", "repeat"])
    .unwrap()
  assert_true(same.output_length() == 0)
  assert_true(same.trace(output_offset=0, length=0) == Ok([]))
  let short = @runsieve.Column::from_rows([Some(1)])
  assert_true(same.apply(short, data_offset=0) is Err(BadSlice))
  let changed = a
    .changed_sources_by_rule(b, left=["x"], right=["before", "X", "repeat"])
    .unwrap()
  assert_true(changed.output_length() == 2)
  let index = changed.index()
  assert_true(index.source_for(output_row=0).unwrap().source_row == 0)
  assert_true(index.source_for(output_row=1).unwrap().source_row == 2)
}

///|
test "count a double change once and include a dropped-only difference" {
  let d = Some(false)
  let k = Some(true)
  let a = @runsieve.audit_pipeline([
    event_plan([None, None, k]),
    event_plan([d, d, k]),
  ]).unwrap()
  let b = @runsieve.audit_pipeline([
    event_plan([None, None, k]),
    event_plan([d, k, k]),
  ]).unwrap()
  let changed = a
    .changed_sources_by_rule(b, left=["x", "y"], right=["u", "v"])
    .unwrap()
  assert_true(changed.output_length() == 2)
  let raw = @runsieve.Column::from_rows([Some(1), Some(2), Some(3)])
  assert_true(
    changed.apply(raw, data_offset=0).unwrap().values == [Some(1), Some(2)],
  )
  let drop = a
    .changed_sources_by_rule(b, left=["x", "y"], right=["x", "y"])
    .unwrap()
  assert_true(drop.output_length() == 1)
  assert_true(drop.apply(raw, data_offset=0).unwrap().values == [Some(2)])
}

///|
test "validate both ID lists even on an empty input; shape errors first" {
  let a = event_plan([]).audit()
  let b = @runsieve.audit_pipeline([event_plan([]), event_plan([])]).unwrap()
  let valid = ["a", "b"]
  assert_true(
    a
    .changed_sources_by_rule(b, left=["a"], right=valid)
    .unwrap()
    .output_length() ==
    0,
  )
  assert_true(
    a.changed_sources_by_rule(b, left=[""], right=[]) is Err(BadSlice),
  )
  assert_true(
    b.changed_sources_by_rule(a, left=[], right=[""]) is Err(BadSlice),
  )
  for bad in [["a", ""], ["", "a"], ["a", "a"], ["z", "z"]] {
    assert_true(
      b.changed_sources_by_rule(b, left=bad, right=valid) is Err(BadValues),
    )
    assert_true(
      b.changed_sources_by_rule(b, left=valid, right=bad) is Err(BadValues),
    )
  }
  let other = event_plan([Some(true)]).audit()
  assert_true(
    a.changed_sources_by_rule(other, left=[""], right=[""]) is Err(BadSlice),
  )
}

///|
test "review the last row or all rows at Int32.max without expanding" {
  let n = 2147483647
  let flags : @runsieve.Column[Bool] = {
    ends: [n - 1, n],
    values: [Some(true), None],
  }
  let a = @runsieve.prepare_runs(flags, mask_offset=0, length=n, mode=EmitNull)
    .unwrap()
    .audit()
  let tail = a.changed_sources_by_rule(a, left=["x"], right=["y"]).unwrap()
  assert_true(tail.output_length() == 1)
  assert_true(
    tail.index().source_for(output_row=0).unwrap().source_row == n - 1,
  )
  let all : @runsieve.Column[Bool] = { ends: [n], values: [Some(false)], }
  let b = @runsieve.prepare_runs(all, mask_offset=0, length=n, mode=Drop)
    .unwrap()
    .audit()
  let plan = a.changed_sources_by_rule(b, left=["x"], right=["x"]).unwrap()
  assert_true(plan.output_length() == n)
  assert_true(
    plan.trace(output_offset=0, length=n).unwrap() ==
    [{ source_start: 0, output_start: 0, length: n, forced_null: false, }],
  )
  assert_true(plan.apply(flags, data_offset=0).unwrap().values == flags.values)
}

///|
test "a different deleting rule can matter even when every output is empty" {
  let d = Some(false)
  let k = Some(true)
  let p = @runsieve.audit_pipeline([
    event_plan([d, k, d, k]),
    event_plan([d, d]),
  ]).unwrap()
  let q = @runsieve.audit_pipeline([
    event_plan([d, d, k, k]),
    event_plan([d, d]),
  ]).unwrap()
  let review = p
    .changed_sources_by_rule(q, left=["a", "b"], right=["b", "a"])
    .unwrap()
  // Rows 1 and 2 change stage but not rule. Rows 0 and 3 change rule but not stage.
  assert_true(review.output_length() == 2)
  let raw = @runsieve.Column::from_rows([Some(4), Some(2), Some(3), Some(4)])
  let out = review.apply(raw, data_offset=0).unwrap()
  assert_true(out.ends == [2] && out.values == [Some(4)])
  let before = review.trace(output_offset=0, length=2).unwrap()
  assert_true(
    before.length() == 2 &&
    before[0].source_start == 0 &&
    before[1].source_start == 3,
  )
  before.clear()
  assert_true(review.trace(output_offset=0, length=2).unwrap().length() == 2)
}
