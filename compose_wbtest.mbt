///|
test "compose validates sizes and distinguishes pass-through from forced null" {
  let same = prepare_rows(
    [Some(true), Some(true), Some(true)],
    mask_offset=0,
    length=3,
    mode=Drop,
  ).unwrap()
  let force = prepare_rows(
    [None, None, None],
    mask_offset=0,
    length=3,
    mode=EmitNull,
  ).unwrap()
  let sparse = prepare_rows(
    [Some(true), Some(false), None],
    mask_offset=0,
    length=3,
    mode=EmitNull,
  ).unwrap()
  assert_true(same.passes_through() && !force.passes_through())
  assert_true(sparse.compose(same) is Err(BadSlice))
  assert_true(same.compose(sparse).unwrap().spans == sparse.spans)
  assert_true(
    force.compose(sparse).unwrap().spans == [(0, 1, true), (2, 3, true)],
  )
  let last = prepare_rows(
    [Some(true), Some(true)],
    mask_offset=0,
    length=2,
    mode=EmitNull,
  ).unwrap()
  assert_true(sparse.compose(last).unwrap().spans == sparse.spans)
  let missing = prepare_rows(
    [None, None],
    mask_offset=0,
    length=2,
    mode=EmitNull,
  ).unwrap()
  assert_true(
    sparse.compose(missing).unwrap().spans == [(0, 1, true), (2, 3, true)],
  )
  let empty = prepare_rows([None, None], mask_offset=0, length=2, mode=Drop).unwrap()
  let v = sparse.compose(empty).unwrap()
  assert_true(v.length == 3 && v.selected == 0 && v.spans.is_empty())
}

///|
test "compose seeks by rank across separated unit spans" {
  let n = 65536
  let flags : Array[Bool?] = Array::makei(n, i => Some(i % 2 == 0))
  let a = prepare_rows(flags, mask_offset=0, length=n, mode=Drop).unwrap()
  let k = a.output_length()
  let b = prepare_runs(
    { ends: [k - 3, k - 2, k], values: [Some(false), None, Some(true)], },
    mask_offset=0,
    length=k,
    mode=EmitNull,
  ).unwrap()
  assert_true(a.compose_start(k - 3) == (k - 3, k - 3))
  let c = a.compose(b).unwrap()
  assert_true(
    c.spans ==
    [(n - 6, n - 5, true), (n - 4, n - 3, false), (n - 2, n - 1, false)],
  )
  assert_true(c.index().source_for(output_row=2).unwrap().source_row == n - 2)
}

///|
test "compose seeks inside a wide last span and at its start near Int32.max" {
  let n = 2147483647
  let a = prepare_runs(
    {
      ends: [n - 5, n - 4, n - 3, n - 2, n],
      values: [Some(true), None, Some(false), None, Some(true)],
    },
    mask_offset=0,
    length=n,
    mode=EmitNull,
  ).unwrap()
  let k = n - 1
  assert_true(a.output_length() == k)
  assert_true(a.compose_start(k - 2) == (3, k - 2))
  assert_true(a.compose_start(k - 1) == (3, k - 2))
  for width in [1, 2, 3, 4] {
    let b = prepare_runs(
      { ends: [k - width, k], values: [Some(false), Some(true)], },
      mask_offset=0,
      length=k,
      mode=Drop,
    ).unwrap()
    let c = a.compose(b).unwrap()
    assert_true(
      c.trace(output_offset=0, length=width).unwrap().length() ==
      (if width <= 2 { 1 } else if width == 3 { 2 } else { 3 }),
    )
    for j in 0..<width {
      let got = c.index().source_for(output_row=j).unwrap()
      let want = a.index().source_for(output_row=k - width + j).unwrap()
      assert_true(
        got.source_row == want.source_row && got.forced_null == want.forced_null,
      )
    }
  }
}

///|
test "compose copies a plain unit window but coalesces forced neighbors" {
  let p = prepare_rows(
    [Some(true), None, Some(true), None, Some(true)],
    mask_offset=0,
    length=5,
    mode=EmitNull,
  ).unwrap()
  let middle = prepare_rows(
    [Some(false), Some(true), Some(true), Some(true), Some(false)],
    mask_offset=0,
    length=5,
    mode=EmitNull,
  ).unwrap()
  let forced = prepare_rows(
    [Some(false), None, None, None, Some(false)],
    mask_offset=0,
    length=5,
    mode=EmitNull,
  ).unwrap()
  let a = p.compose(middle).unwrap()
  assert_true(a.spans == [(1, 2, true), (2, 3, false), (3, 4, true)])
  assert_true(p.compose(forced).unwrap().spans == [(1, 4, true)])
  let q = a.index().source_for(output_row=1).unwrap()
  assert_true(q.source_row == 2 && !q.forced_null)
}
