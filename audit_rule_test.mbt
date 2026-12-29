///|
test "ID matching removes a positional change and finds a hidden one" {
  let keep = Some(true)
  let drop = Some(false)
  let a = @runsieve.audit_pipeline([
    event_plan([drop, keep, None, keep]),
    event_plan([keep, drop, None]),
  ]).unwrap()
  let b = @runsieve.audit_pipeline([
    event_plan([keep, keep, None, None]),
    event_plan([drop, keep, drop, keep]),
  ]).unwrap()
  let positional = a.compare(b).unwrap()
  assert_true(
    positional.changed_history == 2 && positional.first_change == Some(0),
  )
  let ids = ["range", "sensor"]
  let delta = a.compare_by_rule(b, left=["sensor", "range"], right=ids).unwrap()
  // Row 0: same rule, different stage. Row 2: same stage numbers, different rules.
  assert_true(
    delta == { ..positional, changed_history: 1, first_change: Some(2), },
  )
  assert_true(
    b.compare_by_rule(a, left=ids, right=["sensor", "range"]) == Ok(delta),
  )
  assert_true(ids == ["range", "sensor"])
  ids[0] = "other"
  assert_true(a.compare(b) == Ok(positional))
  assert_true(delta.changed_history == 1)
}

///|
test "a new rule has an event, not a missing event" {
  let k = Some(true)
  let d = Some(false)
  let a = event_plan([k, k, k, k, d]).audit()
  let b = event_plan([k, None, d, k, k]).audit()
  let delta = a.compare_by_rule(b, left=["a"], right=["A"]).unwrap()
  assert_true(delta == a.compare(b).unwrap())
  assert_true(!delta.same_plan && delta.first_change == Some(1))
  assert_true(delta.changed_history == 3 && delta.changed_survival == 2)
  assert_true(delta.changed_force_flag == 1 && delta.shifted_survivors == 1)
  let renamed = b.compare_by_rule(b, left=["a"], right=["A"]).unwrap()
  assert_true(renamed.same_plan && renamed.changed_history == 2)
}

///|
test "match IDs across a harmless insertion and ignore repeated forces" {
  let k = Some(true)
  let d = Some(false)
  let a = event_plan([None, d, k]).audit()
  let b = @runsieve.audit_pipeline([
    event_plan([k, k, k]),
    event_plan([None, d, k]),
    event_plan([None, k]),
  ]).unwrap()
  let delta = a
    .compare_by_rule(b, left=["温度"], right=["前置", "温度", "后置"])
    .unwrap()
  assert_true(delta == a.compare(a).unwrap())
  assert_true(a.compare(b).unwrap().changed_history == 2)
  assert_true(
    b.compare_by_rule(a, left=["前置", "温度", "后置"], right=["温度"]) ==
    Ok(delta),
  )
}

///|
test "an event before a drop still counts, and two mismatches count once" {
  let a = @runsieve.audit_pipeline([
    event_plan([None, None]),
    event_plan([Some(false), Some(false)]),
  ]).unwrap()
  let left = ["first", "last"]
  for right in [["replaced", "last"], ["first", "end"], ["last", "first"]] {
    let delta = a.compare_by_rule(a, left~, right~).unwrap()
    assert_true(delta.same_plan && delta.first_change == Some(0))
    assert_true(delta.changed_history == 2)
  }
}

///|
test "validate even empty stages and check lengths before IDs" {
  let a = event_plan([Some(false)]).audit()
  let empty = event_plan([]).audit()
  let b = a.compose(empty).unwrap()
  assert_true(a.compare_by_rule(empty, left=[""], right=[""]) is Err(BadSlice))
  assert_true(
    b.compare_by_rule(b, left=[""], right=["x", "x"]) is Err(BadSlice),
  )
  assert_true(b.compare_by_rule(a, left=["x", "x"], right=[]) is Err(BadSlice))
  let good = ["x", "y"]
  for bad in [["x", "x"], ["z", "z"], ["x", ""], ["", "x"]] {
    assert_true(b.compare_by_rule(b, left=bad, right=good) is Err(BadValues))
    assert_true(b.compare_by_rule(b, left=good, right=bad) is Err(BadValues))
  }
  assert_true(a.compare_by_rule(b, left=["x"], right=good) == a.compare(a))
  assert_true(
    empty.compare_by_rule(empty, left=["a"], right=["b"]) ==
    empty.compare(empty),
  )
}

///|
test "one long run can change at the last source or across the entire input" {
  let n = 2147483647
  let mask : @runsieve.Column[Bool] = {
    ends: [n - 1, n],
    values: [Some(true), None],
  }
  let one = @runsieve.prepare_runs(mask, mask_offset=0, length=n, mode=EmitNull)
    .unwrap()
    .audit()
  let tail = one.compare_by_rule(one, left=["a"], right=["b"]).unwrap()
  assert_true(
    tail.same_plan &&
    tail.changed_history == 1 &&
    tail.first_change == Some(n - 1),
  )
  let drops : @runsieve.Column[Bool] = { ends: [n], values: [Some(false)], }
  let all = @runsieve.prepare_runs(drops, mask_offset=0, length=n, mode=Drop)
    .unwrap()
    .audit()
  let changed = all.compare_by_rule(all, left=["a"], right=["b"]).unwrap()
  assert_true(
    changed.same_plan &&
    changed.changed_history == n &&
    changed.first_change == Some(0),
  )
}
