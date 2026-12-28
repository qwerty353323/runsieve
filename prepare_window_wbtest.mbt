///|
test "physical cuts of one flag behave like a single logical span" {
  let n = 16384
  let ends = Array::makei(n, i => i + 1)
  for flag in [Some(true), None, Some(false)] {
    let values = Array::make(n, flag)
    let mask : Column[Bool] = { ends, values, }
    for mode in [Drop, EmitNull] {
      let p = prepare_runs(mask, mask_offset=3, length=n - 4, mode~).unwrap()
      let q = prepare_rows(values, mask_offset=3, length=n - 4, mode~).unwrap()
      let selected = flag == Some(true) || (mode == EmitNull && flag == None)
      let expected = if selected { [(0, n - 4, flag == None)] } else { [] }
      assert_true(p.spans == expected && q.spans == expected)
      assert_true(p.output_length() == q.output_length())
      assert_true(p.output_length() == (if selected { n - 4 } else { 0 }))
    }
  }
}

///|
test "copy, force and reject have the same boundaries at every window cut" {
  // Keep redundant cuts in the input. A rejected gap must not disappear
  // even if the two sides of it have the same state.
  let values = [
    Some(false),
    Some(true),
    Some(true),
    None,
    None,
    Some(true),
    Some(false),
    None,
    Some(false),
    Some(true),
    Some(true),
  ]
  let ends = [1, 3, 4, 6, 7, 8, 9, 10, 12, 13, 15]
  let m : Column[Bool] = { ends, values, }
  let rows : Array[Bool?] = []
  for i, stop in ends {
    while rows.length() < stop {
      rows.push(values[i])
    }
  }
  for mode in [Drop, EmitNull] {
    for start in 0..<=rows.length() {
      for stop in start..<=rows.length() {
        let p = prepare_runs(m, mask_offset=start, length=stop - start, mode~).unwrap()
        let q = prepare_rows(
          rows,
          mask_offset=start,
          length=stop - start,
          mode~,
        ).unwrap()
        let want = []
        let mut kept = 0
        let mut cursor = start
        while cursor < stop {
          let begin = cursor
          let flag = rows[begin]
          while cursor < stop && rows[cursor] == flag {
            cursor += 1
          }
          if flag == Some(true) || (flag == None && mode == EmitNull) {
            want.push((begin - start, cursor - start, flag == None))
            kept += cursor - begin
          }
        }
        assert_true(p.spans == want && q.spans == want)
        assert_true(p.selected == kept && q.selected == kept)
      }
    }
  }
}

///|
test "late slices use original exclusive ends and local span offsets" {
  let n = 2147483647
  let mask : Column[Bool] = {
    ends: [1, 2, n - 8, n - 3, n - 1, n],
    values: [Some(false), None, Some(false), Some(true), Some(true), None],
  }
  let suffix = prepare_runs(mask, mask_offset=n - 8, length=8, mode=EmitNull).unwrap()
  assert_true(suffix.spans == [(0, 7, false), (7, 8, true)])
  assert_true(suffix.output_length() == 8)
  let last = prepare_runs(mask, mask_offset=n - 1, length=1, mode=Drop).unwrap()
  assert_true(last.spans.is_empty())
  assert_true(
    prepare_runs(mask, mask_offset=n, length=0, mode=Drop).unwrap().spans.is_empty(),
  )
  assert_true(
    prepare_runs(mask, mask_offset=n - 1, length=2, mode=Drop) is Err(BadSlice),
  )
}

///|
test "full validation precedes a window seek, even when nothing is selected" {
  let broken : Column[Bool] = {
    ends: [1, 4, 5, 5],
    values: [Some(false), Some(true), None, None],
  }
  for mode in [Drop, EmitNull] {
    assert_true(
      prepare_runs(broken, mask_offset=0, length=1, mode~) is Err(BadMask),
    )
    assert_true(
      prepare_runs(broken, mask_offset=0, length=0, mode~) is Err(BadMask),
    )
    assert_true(
      prepare_runs(broken, mask_offset=-1, length=0, mode~) is Err(BadMask),
    )
    let empty : Column[Bool] = { ends: [], values: [], }
    let plan = prepare_runs(empty, mask_offset=0, length=0, mode~).unwrap()
    assert_true(plan.spans.is_empty() && plan.selected == 0)
  }
}
