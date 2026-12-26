///|
test "index: every ternary mask, both directions, and all output slices" {
  for code in 0..<729 {
    let flags = ternary_flags(6, code)
    for mode in [@runsieve.Drop, @runsieve.EmitNull] {
      let plan = @runsieve.prepare_rows(flags, mask_offset=0, length=6, mode~).unwrap()
      let index = plan.index()
      let mut output_row = 0
      for source_row, flag in flags {
        let found = index.output_for(source_row~).unwrap()
        if flag == Some(true) || (flag == None && mode == @runsieve.EmitNull) {
          let expected : @runsieve.RowLink = {
            output_row,
            source_row,
            forced_null: flag == None,
          }
          assert_true(found == Some(expected))
          assert_true(index.source_for(output_row~).unwrap() == expected)
          output_row += 1
        } else {
          assert_true(found == None)
        }
      }
      assert_true(plan.output_length() == output_row)
      for start in 0..<(output_row + 1) {
        for length in 0..<(output_row - start + 1) {
          assert_true(
            index.trace(output_offset=start, length~).unwrap() ==
            plan.trace(output_offset=start, length~).unwrap(),
          )
        }
      }
    }
  }
}

///|
test "index: composition retains forced nulls from either stage and rejects dropped origins" {
  let flags = [
    Some(false),
    Some(true),
    None,
    None,
    Some(false),
    Some(true),
    Some(true),
  ]
  let p = @runsieve.prepare_rows(
    flags,
    mask_offset=1,
    length=6,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let q = @runsieve.prepare_rows(
    [None, Some(true), Some(false), Some(true), Some(true)],
    mask_offset=0,
    length=5,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let combo = p.compose(q).unwrap()
  let index = combo.index()
  // An index neither holds mutable caller flags nor exposes its own state.
  flags.clear()
  let origins = index.trace(output_offset=0, length=4).unwrap()
  assert_true(origins.length() == 2)
  assert_true(origins[0].forced_null && origins[0].length == 2)
  origins.clear()
  assert_true(index.trace(output_offset=0, length=4).unwrap().length() == 2)
  for i, row in [0, 1, 4, 5] {
    let link = index.source_for(output_row=i).unwrap()
    assert_true(link.source_row == row && link.forced_null == (i < 2))
    assert_true(index.output_for(source_row=row).unwrap() == Some(link))
  }
  assert_true(index.output_for(source_row=2).unwrap() == None)
  assert_true(index.output_for(source_row=3).unwrap() == None)
}

///|
test "index: empty, all dropped, and out of range are different" {
  for n in [0, 2] {
    let plan = @runsieve.prepare_rows(
      [Some(false), None],
      mask_offset=0,
      length=n,
      mode=@runsieve.Drop,
    ).unwrap()
    let index = plan.index()
    assert_true(index.trace(output_offset=0, length=0).unwrap().is_empty())
    for i in 0..<n {
      assert_true(index.output_for(source_row=i).unwrap() == None)
    }
    assert_true(index.output_for(source_row=n) is Err(@runsieve.BadSlice))
    assert_true(index.output_for(source_row=-1) is Err(@runsieve.BadSlice))
    assert_true(index.source_for(output_row=0) is Err(@runsieve.BadSlice))
    assert_true(index.source_for(output_row=-1) is Err(@runsieve.BadSlice))
    assert_true(
      index.trace(output_offset=0, length=1) is Err(@runsieve.BadSlice),
    )
    assert_true(
      index.trace(output_offset=1, length=0) is Err(@runsieve.BadSlice),
    )
    assert_true(
      index.trace(output_offset=0, length=-1) is Err(@runsieve.BadSlice),
    )
    assert_true(
      index.trace(output_offset=-1, length=0) is Err(@runsieve.BadSlice),
    )
  }
}

///|
test "index: terminal Int32 positions are exact without expanding rows" {
  let hi = 2147483647
  let mask : @runsieve.Column[Bool] = {
    ends: [1, hi - 2, hi - 1, hi],
    values: [Some(false), Some(true), None, Some(true)],
  }
  let index = @runsieve.prepare_runs(
      mask,
      mask_offset=0,
      length=hi,
      mode=@runsieve.EmitNull,
    )
    .unwrap()
    .index()
  let last = index.source_for(output_row=hi - 2).unwrap()
  assert_true(last.source_row == hi - 1 && !last.forced_null)
  assert_true(index.output_for(source_row=hi - 1).unwrap() == Some(last))
  assert_true(index.output_for(source_row=0).unwrap() == None)
  let page = index.trace(output_offset=hi - 4, length=3).unwrap()
  assert_true(page.length() == 3 && page[1].forced_null)
  assert_true(page[1].source_start == hi - 2 && page[1].output_start == hi - 3)
  assert_true(index.trace(output_offset=hi - 1, length=0).unwrap().is_empty())
  assert_true(
    index.trace(output_offset=hi - 1, length=hi) is Err(@runsieve.BadSlice),
  )
  assert_true(index.source_for(output_row=hi - 1) is Err(@runsieve.BadSlice))
  assert_true(index.output_for(source_row=hi) is Err(@runsieve.BadSlice))
}
