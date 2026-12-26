///|
test "bounded: no partial consumption when catching up changes the leading side" {
  let f = @stream.ChunkedFilter::bounded(@runsieve.EmitNull, max_pending=2).unwrap()
  let v = @runsieve.Column::from_rows([Some(9), Some(9)])
  f.push_data(v).unwrap()
  let before = f.progress()
  assert_true(
    before.data_rows == 2L && before.mask_rows == 0L && before.pending_runs == 1,
  )
  let mask = @runsieve.Column::from_rows([
    Some(true),
    None,
    Some(false),
    Some(true),
    None,
  ])
  assert_true(f.push_mask(mask) is Err(Backpressure))
  assert_true(f.progress() == before && f.output_length() == 0)
  f.push_mask(mask.slice(offset=0, length=4).unwrap()).unwrap()
  let after = f.progress()
  assert_true(
    after.matched_rows == 2L && after.mask_rows == 4L && after.pending_runs == 2,
  )
  assert_true(f.finish() is Err(LengthMismatch))
  f.push_data(v).unwrap()
  let out = f.finish().unwrap()
  assert_true(out.ends == [1, 2, 3] && out.values == [Some(9), None, Some(9)])
  assert_true(f.progress().pending_runs == 0 && f.progress().matched_rows == 4L)
}

///|
test "bounded: reject oversized data and malformed masks without losing queued flags" {
  for limit in [0, -1] {
    assert_true(
      @stream.ChunkedFilter::bounded(@runsieve.Drop, max_pending=limit)
      is Err(BadLimit),
    )
  }
  let f = @stream.ChunkedFilter::bounded(@runsieve.Drop, max_pending=1).unwrap()
  f.push_mask({ ends: [1], values: [Some(true)], }).unwrap()
  let p = f.progress()
  assert_true(
    f.push_data({ ends: [3], values: [Some(7)], }) is Err(Backpressure),
  )
  assert_true(f.push_mask({ ends: [0], values: [None], }) is Err(BadMaskChunk))
  assert_true(
    f.push_data({ ends: [1, 1], values: [None, None], }) is Err(BadDataChunk),
  )
  f.push_data({ ends: [], values: [], }).unwrap()
  assert_true(f.progress() == p)
  f.push_data({ ends: [1], values: [Some(8)], }).unwrap()
  assert_true(f.finish().unwrap().values == [Some(8)])
}

///|
test "bounded: limit counts logical rows rather than compressed runs" {
  let n = 2147483647
  let f = @stream.ChunkedFilter::bounded(@runsieve.Drop, max_pending=n - 1).unwrap()
  assert_true(f.push_data({ ends: [n], values: [None], }) is Err(Backpressure))
  f.push_mask({ ends: [1], values: [Some(false)], }).unwrap()
  f.push_data({ ends: [n], values: [Some(9)], }).unwrap()
  assert_true(f.push_data({ ends: [1], values: [None], }) is Err(TooLong))
  f.push_mask({ ends: [n - 1], values: [Some(true)], }).unwrap()
  assert_true(f.finish().unwrap().ends == [n - 1])
}
