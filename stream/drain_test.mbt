///|
test "drain: move matched output even while one side is ahead" {
  let f = @stream.ChunkedFilter::bounded(@runsieve.EmitNull, max_pending=6).unwrap()
  f.push_data({ ends: [2, 4, 6], values: [Some(9), None, Some(4)], }).unwrap()
  f
  .push_mask({ ends: [1, 2, 3], values: [Some(true), Some(false), None], })
  .unwrap()
  assert_true(f.finish() is Err(LengthMismatch))
  let snapshot = f.progress()
  let first = f.drain()
  assert_true(first.ends == [1, 2] && first.values == [Some(9), None])
  assert_true(f.progress() == snapshot && f.output_length() == 2)
  assert_true(f.drain().ends.is_empty())
  first.ends[0] = 999
  first.values[1] = Some(777)
  f.push_mask({ ends: [3], values: [Some(true)], }).unwrap()
  let tail = f.finish().unwrap()
  assert_true(tail.ends == [1, 3] && tail.values == [None, Some(4)])
  tail.values[0] = Some(5)
  let last = f.drain()
  assert_true(last.ends == [1, 3] && last.values == [None, Some(4)])
  assert_true(f.finish().unwrap().ends.is_empty() && f.output_length() == 5)
}

///|
test "drain: output with no retained rows and an independent mask backlog" {
  let f = @stream.ChunkedFilter::new(@runsieve.Drop)
  f.push_mask({ ends: [2, 4], values: [None, Some(true)], }).unwrap()
  f.push_data({ ends: [2], values: [Some(8)], }).unwrap()
  assert_true(f.drain().values.is_empty())
  for _ in 0..<2 {
    f.push_data({ ends: [1], values: [Some(7)], }).unwrap()
    let batch = f.drain()
    assert_true(batch.ends == [1] && batch.values == [Some(7)])
  }
  assert_true(f.output_length() == 2 && f.finish().unwrap().ends.is_empty())
}

///|
test "drain: rebased ends do not reset lifetime length guards" {
  let n = 2147483647
  let f = @stream.ChunkedFilter::new(@runsieve.Drop)
  f.push_data({ ends: [n - 1], values: [Some(2)], }).unwrap()
  f.push_mask({ ends: [n - 1], values: [Some(true)], }).unwrap()
  assert_true(f.drain().ends == [n - 1])
  f.push_data({ ends: [1], values: [Some(2)], }).unwrap()
  f.push_mask({ ends: [1], values: [Some(true)], }).unwrap()
  assert_true(f.output_length() == n && f.finish().unwrap().ends == [1])
  assert_true(f.push_mask({ ends: [1], values: [Some(true)], }) is Err(TooLong))
  assert_true(f.drain().ends == [1])
}
