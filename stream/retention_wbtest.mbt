///|
test "retained data must not alias a producer reusing its buffer" {
  let f = ChunkedFilter::new(@runsieve.Drop)
  let data : @runsieve.Column[Int32] = { ends: [2], values: [Some(7)], }
  f.push_data(data).unwrap()
  data.values[0] = Some(33)
  f.push_mask({ ends: [2], values: [Some(true)], }).unwrap()
  let out = f.finish().unwrap()
  assert_true(out.ends == [2] && out.values == [Some(7)])
}

///|
test "mask snapshot survives both end and value mutations" {
  let f = ChunkedFilter::new(@runsieve.EmitNull)
  let mask : @runsieve.Column[Bool] = {
    ends: [1, 2],
    values: [Some(true), None],
  }
  f.push_mask(mask).unwrap()
  mask.ends[0] = 2
  mask.values[1] = Some(true)
  f.push_data({ ends: [2], values: [Some(7)], }).unwrap()
  let r = f.finish().unwrap()
  assert_true(r.ends == [1, 2] && r.values == [Some(7), None])
}

///|
test "partial drain is insensitive to the next input batch" {
  let f = ChunkedFilter::new(@runsieve.Drop)
  let data : @runsieve.Column[Int32] = {
    ends: [2, 3],
    values: [Some(2), Some(3)],
  }
  f.push_data(data).unwrap()
  f.push_mask({ ends: [1], values: [Some(true)], }).unwrap()
  data.values[0] = Some(9)
  data.values[1] = None
  f.push_mask({ ends: [2], values: [Some(true)], }).unwrap()
  let r = f.finish().unwrap()
  assert_true(r.ends == [2, 3] && r.values == [Some(2), Some(3)])
}

///|
test "FIFO with one thousand queued chunks and both arrival orders" {
  for mask_first in [false, true] {
    let f = ChunkedFilter::new(@runsieve.EmitNull)
    for side in [mask_first, !mask_first] {
      for i in 0..<1000 {
        if side {
          let bit = if i % 3 == 0 { None } else { Some(i % 3 == 1) }
          f.push_mask({ ends: [1], values: [bit], }).unwrap()
        } else {
          f.push_data({ ends: [1], values: [Some(i)], }).unwrap()
        }
      }
    }
    let a = f.finish().unwrap()
    assert_true(a.ends.length() == 667 && f.output_length() == 667)
    for i in 0..<667 {
      assert_true(a.ends[i] == i + 1)
      if i % 2 == 0 {
        assert_true(a.values[i] == None)
      } else {
        assert_true(a.values[i] == Some(i / 2 * 3 + 1))
      }
    }
    a.values[0] = Some(5)
    assert_true(f.finish().unwrap().values[0] == None)
  }
}
