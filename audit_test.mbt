///|
fn event_plan(rows : Array[Bool?]) -> @runsieve.SelectionPlan {
  @runsieve.prepare_rows(
    rows,
    mask_offset=0,
    length=rows.length(),
    mode=EmitNull,
  ).unwrap()
}

///|
test "a fused flag cannot tell when a survivor was forced or why a row disappeared" {
  let k = Some(true)
  let d = Some(false)
  let a = event_plan([k, None, d, k, None, k])
  let b = event_plan([k, k, None, d, k])
  let c = event_plan([k, k, None, None, d, k])
  let e = event_plan([k, None, d, k, k])
  let x = @runsieve.audit_pipeline([a, b]).unwrap()
  let y = @runsieve.audit_pipeline([c, e]).unwrap()
  let diff = x.compare(y).unwrap()
  assert_true(diff.same_plan && diff.first_change == Some(1))
  assert_true(diff.changed_history == 4 && diff.changed_survival == 0)
  assert_true(diff.changed_force_flag == 0 && diff.shifted_survivors == 0)
  assert_true(
    x.plan().trace(output_offset=0, length=4) ==
    y.plan().trace(output_offset=0, length=4),
  )
  let data : @runsieve.Column[Int32] = { ends: [6], values: [None], }
  let result = x.plan().apply(data, data_offset=0).unwrap()
  assert_true(result.values == [None] && result.ends == [4])
  let picked = x.output_page(output_offset=0, length=4).unwrap()
  assert_true(picked.map(s => s.source_start) == [0, 1, 3, 5])
  assert_true(
    picked.map(s => s.first_forced_stage) == [None, Some(1), Some(2), None],
  )
  let row = x.source_page(source_offset=4, length=1).unwrap()[0]
  assert_true(
    row.output_start == None &&
    row.first_forced_stage == Some(1) &&
    row.dropped_stage == Some(2),
  )
  let counts = x.summary()
  assert_true(
    counts.input_rows == 6 && counts.output_rows == 4 && counts.stage_count == 2,
  )
  assert_true(
    counts.impacts ==
    [
      {
        stage: 1,
        dropped: 1,
        first_forced: 2,
        forced_survivors: 1,
        dropped_after_force: 0,
      },
      {
        stage: 2,
        dropped: 1,
        first_forced: 1,
        forced_survivors: 1,
        dropped_after_force: 1,
      },
    ],
  )
  counts.impacts.clear()
  picked.clear()
  assert_true(x.summary().impacts.length() == 2)
  assert_true(x.output_page(output_offset=0, length=4).unwrap().length() == 4)
}

///|
test "output ranks move independently of changes to the individual row" {
  let keep = Some(true)
  let a = event_plan([keep, None, keep, keep, keep]).audit()
  let b = event_plan([Some(false), keep, keep, keep, keep]).audit()
  let change = a.compare(b).unwrap()
  assert_false(change.same_plan)
  assert_true(change.changed_survival == 1 && change.changed_force_flag == 1)
  assert_true(change.shifted_survivors == 4 && change.changed_history == 2)
  assert_true(change == b.compare(a).unwrap())
  let identity = event_plan([keep, keep, keep, keep])
  assert_true(
    b.compare(b.compose(identity.audit()).unwrap()).unwrap().first_change ==
    None,
  )
  assert_true(b.compare(identity.audit()) is Err(BadSlice))
}

///|
test "bitmap and run input: bridge a gap, clip both sides and coalesce only equal causes" {
  // From bit 2, read T T F ? T T. The next filter forces both middle survivors.
  let first = @runsieve.prepare_bitmap(
    b"\xcc",
    validity=Some(b"\xdf"),
    bit_offset=2,
    length=6,
    mode=EmitNull,
  ).unwrap()
  let second = @runsieve.prepare_runs(
    { ends: [1, 3, 5], values: [Some(true), None, Some(true)], },
    mask_offset=0,
    length=5,
    mode=EmitNull,
  ).unwrap()
  let t = @runsieve.audit_pipeline([first, second]).unwrap()
  assert_true(
    t.output_page(output_offset=1, length=3).unwrap() ==
    [
      {
        source_start: 1,
        output_start: Some(1),
        length: 1,
        first_forced_stage: Some(2),
        dropped_stage: None,
      },
      {
        source_start: 3,
        output_start: Some(2),
        length: 1,
        first_forced_stage: Some(1),
        dropped_stage: None,
      },
      {
        source_start: 4,
        output_start: Some(3),
        length: 1,
        first_forced_stage: None,
        dropped_stage: None,
      },
    ],
  )
  let paired = @runsieve.audit_pipeline([
    event_plan([None, Some(true)]),
    event_plan([None, None]),
  ]).unwrap()
  assert_true(
    paired.summary().span_count == 2 &&
    paired.plan().trace(output_offset=0, length=2).unwrap().length() == 1,
  )
}

///|
test "empty and invalid audit windows never silently truncate" {
  let empty = event_plan([])
  let none = event_plan([Some(false), Some(false)])
  assert_true(@runsieve.audit_pipeline([]) is Err(BadSlice))
  assert_true(@runsieve.audit_pipeline([none, empty, none]) is Err(BadSlice))
  assert_true(none.audit().compose(none.audit()) is Err(BadSlice))
  let t = @runsieve.audit_pipeline([none, empty, empty]).unwrap()
  assert_true(t.summary().stage_count == 3 && t.summary().span_count == 1)
  assert_true(t.source_page(source_offset=2, length=0) == Ok([]))
  assert_true(t.output_page(output_offset=0, length=0) == Ok([]))
  assert_true(t.source_page(source_offset=3, length=0) is Err(BadSlice))
  assert_true(t.source_page(source_offset=-1, length=1) is Err(BadSlice))
  assert_true(
    t.source_page(source_offset=1, length=2147483647) is Err(BadSlice),
  )
  assert_true(t.output_page(output_offset=0, length=1) is Err(BadSlice))
  assert_true(t.output_page(output_offset=0, length=-1) is Err(BadSlice))
  assert_true(t.output_page(output_offset=1, length=0) is Err(BadSlice))
  assert_true(
    empty.audit().compare(empty.audit()).unwrap().first_change == None,
  )
}

///|
test "Int32 limits: source, output, stage index and stage overflow" {
  let n = 2147483647
  let full = @runsieve.prepare_runs(
    { ends: [n], values: [Some(true)], },
    mask_offset=0,
    length=n,
    mode=EmitNull,
  ).unwrap()
  let mut prefix = full.audit()
  for _ in 0..<30 {
    prefix = prefix.compose(prefix).unwrap()
  }
  assert_true(prefix.compose(prefix) is Err(BadSlice))
  assert_true(
    prefix.summary().stage_count == 1073741824 &&
    prefix.summary().impacts.is_empty(),
  )
  let last = @runsieve.prepare_runs(
    { ends: [n - 2, n], values: [Some(false), None], },
    mask_offset=0,
    length=n,
    mode=EmitNull,
  ).unwrap()
  let t = prefix.compose(last.audit()).unwrap()
  let one = t.output_page(output_offset=1, length=1).unwrap()
  assert_true(
    one[0].source_start == n - 1 &&
    one[0].first_forced_stage == Some(1073741825),
  )
  assert_true(t.source_page(source_offset=n - 1, length=1).unwrap() == one)
  assert_true(t.source_at(source_row=n - 1) == Ok(one[0]))
  assert_true(t.output_at(output_row=1) == Ok(one[0]))
  assert_true(t.source_at(source_row=n) is Err(BadSlice))
  assert_true(prefix.output_at(output_row=n) is Err(BadSlice))
  assert_true(prefix.output_at(output_row=n - 1).unwrap().source_start == n - 1)
  assert_true(
    t.summary().span_count == 2 && t.summary().impacts[0].dropped == n - 2,
  )
  let change = prefix.compare(t).unwrap()
  assert_true(change.changed_history == n && change.shifted_survivors == 2)
  assert_true(
    prefix.output_page(output_offset=n - 1, length=2) is Err(BadSlice),
  )
  assert_true(
    prefix.output_page(output_offset=n - 1, length=1).unwrap()[0].source_start ==
    n - 1,
  )
}

///|
test "changed boundaries alone do not move rows; equal output ends can hide a shift" {
  let k = Some(true)
  let d = Some(false)
  // The right end of the first piece changes but no row moves.
  let base = event_plan([k, k, k, k]).audit()
  let split = event_plan([k, None, k, k]).audit()
  let a = base.compare(split).unwrap()
  assert_true(a.changed_force_flag == 1 && a.shifted_survivors == 0)
  // Both survivor pieces end at output position 3. Shared source rows
  // 1 and 2 nevertheless have different output ranks.
  let left = event_plan([d, k, k, k]).audit()
  let right = event_plan([k, k, k, d]).audit()
  let b = left.compare(right).unwrap()
  assert_true(b.shifted_survivors == 2 && b.changed_survival == 2)
  assert_true(b.changed_history == 2 && b.first_change == Some(0))
}

///|
test "point queries reject endpoints even when an empty page is legal" {
  let empty = event_plan([]).audit()
  assert_true(empty.source_at(source_row=0) is Err(BadSlice))
  assert_true(empty.output_at(output_row=0) is Err(BadSlice))
  let a = event_plan([None, Some(true), None, Some(false)])
  let b = event_plan([Some(false), Some(true), Some(false)])
  let t = a.audit().compose(b.audit()).unwrap()
  assert_true(t.source_at(source_row=-1) is Err(BadSlice))
  assert_true(t.source_at(source_row=4) is Err(BadSlice))
  assert_true(t.source_page(source_offset=4, length=0) == Ok([]))
  assert_true(t.output_at(output_row=-1) is Err(BadSlice))
  assert_true(t.output_at(output_row=1) is Err(BadSlice))
  assert_true(t.output_page(output_offset=1, length=0) == Ok([]))
  assert_true(t.source_at(source_row=1) == t.output_at(output_row=0))
  let lost = t.source_at(source_row=2).unwrap()
  assert_true(
    lost.length == 1 && lost.source_start == 2 && lost.output_start == None,
  )
  assert_true(
    lost.first_forced_stage == Some(1) && lost.dropped_stage == Some(2),
  )
}

///|
test "point coordinates stay absolute within a long run on either side of gaps" {
  let k = Some(true)
  let d = Some(false)
  let t = event_plan([d, k, k, k, d, d, None, None, None, d]).audit()
  for i in 0..<6 {
    let p = t.output_at(output_row=i).unwrap()
    let src = if i < 3 { i + 1 } else { i + 3 }
    assert_true(
      p.length == 1 && p.output_start == Some(i) && p.source_start == src,
    )
    assert_true(t.source_at(source_row=src) == Ok(p))
    assert_true(p.first_forced_stage == (if i < 3 { None } else { Some(1) }))
  }
}
