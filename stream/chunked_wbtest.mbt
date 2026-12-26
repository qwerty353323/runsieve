///|
fn ck_encode_int(rows : Array[Int32?]) -> @runsieve.Column[Int32] {
  let ends : Array[Int32] = []
  let vals : Array[Int32?] = []
  for i, v in rows {
    if vals.length() > 0 && vals[vals.length() - 1] == v {
      ends[ends.length() - 1] = i + 1
    } else {
      ends.push(i + 1)
      vals.push(v)
    }
  }
  { ends, values: vals, }
}

///|
fn ck_encode_bool(rows : Array[Bool?]) -> @runsieve.Column[Bool] {
  let ends : Array[Int32] = []
  let vals : Array[Bool?] = []
  for i, v in rows {
    if vals.length() > 0 && vals[vals.length() - 1] == v {
      ends[ends.length() - 1] = i + 1
    } else {
      ends.push(i + 1)
      vals.push(v)
    }
  }
  { ends, values: vals, }
}

///|
fn ck_slice_i32(
  rows : Array[Int32?],
  start : Int32,
  stop : Int32,
) -> Array[Int32?] {
  let out : Array[Int32?] = []
  let mut i = start.to_int()
  while i < stop.to_int() {
    out.push(rows[i])
    i += 1
  }
  out
}

///|
fn ck_slice_bool(
  rows : Array[Bool?],
  start : Int32,
  stop : Int32,
) -> Array[Bool?] {
  let out : Array[Bool?] = []
  let mut i = start.to_int()
  while i < stop.to_int() {
    out.push(rows[i])
    i += 1
  }
  out
}

///|
fn ck_feed_rows(
  data_chunks : Array[Array[Int32?]],
  mask_chunks : Array[Array[Bool?]],
  mode : @runsieve.NullMode,
  alternate : Bool,
) -> Result[@runsieve.Column[Int32], ChunkError] {
  let f = ChunkedFilter::new(mode)
  if alternate {
    let mut i = 0
    while i < data_chunks.length() || i < mask_chunks.length() {
      if i < data_chunks.length() {
        match f.push_data(ck_encode_int(data_chunks[i])) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      }
      if i < mask_chunks.length() {
        match f.push_mask(ck_encode_bool(mask_chunks[i])) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      }
      i += 1
    }
  } else {
    for c in data_chunks {
      match f.push_data(ck_encode_int(c)) {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
    }
    for c in mask_chunks {
      match f.push_mask(ck_encode_bool(c)) {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
    }
  }
  f.finish()
}

///|
fn ck_applied_expected(
  data : Array[Int32?],
  mask : Array[Bool?],
  mode : @runsieve.NullMode,
) -> @runsieve.Column[Int32] {
  let ends : Array[Int32] = []
  let vals : Array[Int32?] = []
  let mut kept = 0
  for i, flag in mask {
    let keep = flag == Some(true) ||
      (flag == None && mode == @runsieve.EmitNull)
    if keep {
      let value : Int32? = if flag == None { None } else { data[i] }
      kept += 1
      let k = vals.length()
      if k > 0 && vals[k - 1] == value {
        ends[k - 1] = kept
      } else {
        ends.push(kept)
        vals.push(value)
      }
    }
  }
  { ends, values: vals, }
}

///|
test "F3 chunk merge across all-discard and null chunks, one-shot equal" {
  // All-discard middle chunk between equal values -> merge across gap.
  let d_chunks : Array[Array[Int32?]] = [
    [Some(7), Some(7)],
    [Some(9), Some(9)],
    [Some(7), Some(7)],
  ]
  let m_chunks : Array[Array[Bool?]] = [
    [Some(true), Some(true)],
    [Some(false), Some(false)],
    [Some(true), Some(true)],
  ]
  for mode in [@runsieve.Drop, @runsieve.EmitNull] {
    let out = ck_feed_rows(d_chunks, m_chunks, mode, true).unwrap()
    assert_true(out.ends == [4] && out.values == [Some(7)])
  }
  // Null condition rows and real data null across chunk boundaries.
  let data_rows : Array[Int32?] = [
    Some(4),
    Some(4),
    Some(5),
    Some(5),
    None,
    Some(6),
  ]
  let mask_rows : Array[Bool?] = [
    Some(true),
    None,
    None,
    Some(true),
    Some(true),
    Some(false),
  ]
  let d2 : Array[Array[Int32?]] = [
    [Some(4), Some(4)],
    [Some(5), Some(5), None, Some(6)],
  ]
  let m2 : Array[Array[Bool?]] = [
    [Some(true), None, None],
    [Some(true), Some(true), Some(false)],
  ]
  for mode in [@runsieve.Drop, @runsieve.EmitNull] {
    let out = ck_feed_rows(d2, m2, mode, false).unwrap()
    let expected = ck_applied_expected(data_rows, mask_rows, mode)
    assert_true(out.ends == expected.ends)
    assert_true(out.values == expected.values)
  }
  // Output start resets: explicit four one-row chunks.
  let d3 : Array[Array[Int32?]] = [[Some(1)], [Some(1)], [None], [Some(2)]]
  let m3 : Array[Array[Bool?]] = [
    [Some(true)],
    [Some(true)],
    [Some(true)],
    [Some(true)],
  ]
  let out3 = ck_feed_rows(d3, m3, @runsieve.Drop, true).unwrap()
  assert_true(out3.ends == [2, 3, 4])
  assert_true(out3.values == [Some(1), None, Some(2)])
}

///|
test "F3 empty inputs, one-sided empty, invalid chunks, overflow" {
  let empty_i : @runsieve.Column[Int32] = { ends: [], values: [], }
  let empty_b : @runsieve.Column[Bool] = { ends: [], values: [], }
  // Two empty inputs.
  let f0 = ChunkedFilter::new(@runsieve.Drop)
  assert_true(f0.push_data(empty_i) is Ok(_))
  assert_true(f0.push_mask(empty_b) is Ok(_))
  let o0 = f0.finish().unwrap()
  assert_true(o0.ends.is_empty() && o0.values.is_empty())
  // One side empty -> LengthMismatch, then补齐 succeeds.
  let f1 = ChunkedFilter::new(@runsieve.Drop)
  assert_true(f1.push_data(ck_encode_int([Some(1), Some(2)])) is Ok(_))
  guard f1.finish() is Err(LengthMismatch) else { fail("expected mismatch") }
  assert_true(f1.push_mask(ck_encode_bool([Some(true), Some(false)])) is Ok(_))
  let o1 = f1.finish().unwrap()
  assert_true(o1.ends == [1] && o1.values == [Some(1)])
  // Mask-only side then data.
  let f2 = ChunkedFilter::new(@runsieve.EmitNull)
  assert_true(f2.push_mask(ck_encode_bool([None])) is Ok(_))
  guard f2.finish() is Err(LengthMismatch) else { fail("expected mismatch") }
  assert_true(f2.push_data(ck_encode_int([Some(5)])) is Ok(_))
  let o2 = f2.finish().unwrap()
  assert_true(o2.ends == [1] && o2.values == [None])
  // Invalid chunks rejected before enqueue and state stays usable.
  let f3 = ChunkedFilter::new(@runsieve.Drop)
  let bad_data : @runsieve.Column[Int32] = {
    ends: [2, 1],
    values: [Some(1), None],
  }
  let bad_empty : @runsieve.Column[Int32] = { ends: [1], values: [], }
  let bad_mask : @runsieve.Column[Bool] = {
    ends: [1, 1],
    values: [Some(true), None],
  }
  assert_true(f3.push_data(bad_data) is Err(BadDataChunk))
  assert_true(f3.push_data(bad_empty) is Err(BadDataChunk))
  assert_true(f3.push_mask(bad_mask) is Err(BadMaskChunk))
  assert_true(f3.finish().unwrap().ends.is_empty())
  assert_true(f3.push_data(ck_encode_int([Some(3)])) is Ok(_))
  assert_true(f3.push_mask(ck_encode_bool([Some(true)])) is Ok(_))
  let o3 = f3.finish().unwrap()
  assert_true(o3.ends == [1] && o3.values == [Some(3)])
  // Cumulative overflow across chunks / both sides, no wrap, no row arrays.
  let max = 2147483647
  let max_data : @runsieve.Column[Int32] = { ends: [max], values: [Some(1)], }
  let one_data : @runsieve.Column[Int32] = { ends: [1], values: [Some(2)], }
  let max_mask : @runsieve.Column[Bool] = { ends: [max], values: [Some(true)], }
  let one_mask : @runsieve.Column[Bool] = { ends: [1], values: [Some(false)], }
  let f4 = ChunkedFilter::new(@runsieve.Drop)
  assert_true(f4.push_data(max_data) is Ok(_))
  assert_true(f4.push_data(one_data) is Err(TooLong))
  assert_true(f4.push_mask(max_mask) is Ok(_))
  assert_true(f4.push_mask(one_mask) is Err(TooLong))
  let o4 = f4.finish().unwrap()
  assert_true(o4.ends == [max] && o4.values == [Some(1)])
}

///|
test "F4 exhaustive single-cut pairs and 1200 seeded random multi-cut cases" {
  // Exhaustive single-cut pairs on 3 short cases: (len+1)^2 cut pairs.
  let cases : Array[(Array[Int32?], Array[Bool?])] = [
    (
      [Some(1), Some(1), Some(2), Some(2), Some(1)],
      [Some(true), Some(false), Some(true), None, Some(true)],
    ),
    (
      [None, Some(3), Some(3), Some(4)],
      [Some(true), None, Some(false), Some(true)],
    ),
    (
      [Some(5), Some(5), Some(5), Some(5), Some(5), Some(5)],
      [Some(true), Some(true), Some(false), Some(false), None, None],
    ),
  ]
  let mut cut_combos = 0
  for pair in cases {
    let (data, mask) = pair
    let full_data = ck_encode_int(data)
    let full_mask = ck_encode_bool(mask)
    let n = data.length()
    for mode in [@runsieve.Drop, @runsieve.EmitNull] {
      let expected = @runsieve.select_runs(
        full_data,
        full_mask,
        data_offset=0,
        mask_offset=0,
        length=n,
        mode~,
      ).unwrap()
      for cut_d in 0..<=n {
        for cut_m in 0..<=n {
          let d_chunks = [
            ck_slice_i32(data, 0, cut_d),
            ck_slice_i32(data, cut_d, n),
          ]
          let m_chunks = [
            ck_slice_bool(mask, 0, cut_m),
            ck_slice_bool(mask, cut_m, n),
          ]
          for alternate in [true, false] {
            let out = ck_feed_rows(d_chunks, m_chunks, mode, alternate).unwrap()
            assert_true(out.ends == expected.ends)
            assert_true(out.values == expected.values)
          }
          cut_combos += 1
        }
      }
    }
  }
  assert_true(cut_combos == 2 * (6 * 6 + 5 * 5 + 7 * 7))
  // 1200 fixed-seed random multi-cut cases, data/mask cuts independent.
  let mut state : Int64 = 20261227L
  let next = fn() -> Int32 {
    state = state * 48271L % 2147483647L
    state.to_int()
  }
  let mut checked = 0
  for idx in 0..<1200 {
    let n = next() % 49
    let mode = if next() % 2 == 0 { @runsieve.Drop } else { @runsieve.EmitNull }
    let dvals : Array[Int32?] = [None, Some(-1), Some(0), Some(1), Some(2)]
    let mvals : Array[Bool?] = [None, Some(false), Some(true)]
    let data : Array[Int32?] = []
    let mask : Array[Bool?] = []
    for _ in 0..<n {
      data.push(dvals[next() % 5])
      mask.push(mvals[next() % 3])
    }
    let full_data = ck_encode_int(data)
    let full_mask = ck_encode_bool(mask)
    let expected = @runsieve.select_runs(
      full_data,
      full_mask,
      data_offset=0,
      mask_offset=0,
      length=n,
      mode~,
    ).unwrap()
    let d_chunks : Array[Array[Int32?]] = []
    let mut pos = 0
    if n == 0 {
      d_chunks.push([])
    } else {
      while pos < n {
        let size = 1 + next() % 7
        let stop = (pos + size).min(n)
        d_chunks.push(ck_slice_i32(data, pos, stop))
        pos = stop
      }
    }
    let m_chunks : Array[Array[Bool?]] = []
    pos = 0
    if n == 0 {
      m_chunks.push([])
    } else {
      while pos < n {
        let size = 1 + next() % 9
        let stop = (pos + size).min(n)
        m_chunks.push(ck_slice_bool(mask, pos, stop))
        pos = stop
      }
    }
    let out = ck_feed_rows(d_chunks, m_chunks, mode, idx % 2 == 0).unwrap()
    assert_true(out.ends == expected.ends)
    assert_true(out.values == expected.values)
    checked += 1
  }
  assert_true(checked == 1200)
}
