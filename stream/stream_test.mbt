///|
/// The first five rows are consumed while two runs are pending. The next
/// inputs wrap the queue's head before growth, on both sides of the join.
test "interleaved streams grow through a wrapped queue; reused buffers are safe" {
  for mask_leads in [false, true] {
    let f = @stream.ChunkedFilter::new(@runsieve.EmitNull)
    let data : @runsieve.Column[Int32] = { ends: [1], values: [None], }
    let mask : @runsieve.Column[Bool] = { ends: [1], values: [None], }
    let add = fn(is_mask : Bool, i : Int32) {
      if is_mask {
        mask.values[0] = if i % 3 == 0 { None } else { Some(i % 3 == 1) }
        f.push_mask(mask).unwrap()
        mask.values[0] = Some(false)
      } else {
        data.values[0] = Some(i)
        f.push_data(data).unwrap()
        data.values[0] = Some(-1)
      }
    }
    for i in 0..<7 {
      add(mask_leads, i)
    }
    for i in 0..<5 {
      add(!mask_leads, i)
    }
    assert_true(f.output_length() == 4)
    assert_true(f.finish() is Err(LengthMismatch))
    for i in 7..<98 {
      add(mask_leads, i)
    }
    for i in 5..<98 {
      add(!mask_leads, i)
    }
    let out = f.finish().unwrap()
    assert_true(out.values.length() == 66)
    for j in 0..<33 {
      assert_true(
        out.ends[2 * j] == 2 * j + 1 && out.ends[2 * j + 1] == 2 * j + 2,
      )
      assert_true(
        out.values[2 * j] == None && out.values[2 * j + 1] == Some(3 * j + 1),
      )
    }
  }
}

///|
/// No huge input array is allocated: three source runs denote 2^31-1 rows.
test "coalesced backlog up to Int32.max and retry after rejected pushes" {
  let f = @stream.ChunkedFilter::new(@runsieve.Drop)
  let n = 2147483647
  f.push_data({ ends: [n - 1], values: [Some(4)], }).unwrap()
  f.push_data({ ends: [1], values: [Some(4)], }).unwrap()
  assert_true(f.push_data({ ends: [1], values: [Some(0)], }) is Err(TooLong))
  assert_true(
    f.push_mask({ ends: [1, 1], values: [Some(false), None], })
    is Err(BadMaskChunk),
  )
  f.push_mask({ ends: [n], values: [Some(true)], }).unwrap()
  let out = f.finish().unwrap()
  assert_true(
    f.output_length() == n && out.ends == [n] && out.values == [Some(4)],
  )
  assert_true(f.push_mask({ ends: [1], values: [Some(true)], }) is Err(TooLong))
  f.push_data({ ends: [], values: [], }).unwrap()
  assert_true(f.finish().unwrap().ends == [n])
}

///|
test "a successful finish is a detached prefix and does not seal the stream" {
  let f = @stream.ChunkedFilter::new(@runsieve.EmitNull)
  f.push_mask({ ends: [2], values: [Some(true)], }).unwrap()
  f.push_data({ ends: [2], values: [None], }).unwrap()
  let first = f.finish().unwrap()
  f.push_data({ ends: [2], values: [Some(9)], }).unwrap()
  assert_true(
    f.push_mask({ ends: [1, 0], values: [Some(false), Some(true)], })
    is Err(BadMaskChunk),
  )
  assert_true(f.output_length() == 2)
  f.push_mask({ ends: [1, 2], values: [None, Some(true)], }).unwrap()
  let out = f.finish().unwrap()
  assert_true(first.ends == [2] && first.values == [None])
  assert_true(out.ends == [3, 4] && out.values == [None, Some(9)])
}
