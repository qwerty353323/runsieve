///|
test "index storage: isolated survivors have implicit ranks, even after composition" {
  let n = 65536
  let mask : Array[Bool?] = Array::makei(n, fn(i) { Some(i % 2 == 1) })
  let p = prepare_rows(mask, mask_offset=0, length=n, mode=Drop).unwrap()
  let rev : Array[Bool?] = Array::makei(n / 2, fn(i) {
    if i % 5 == 0 {
      Some(false)
    } else if i % 3 == 0 {
      None
    } else {
      Some(true)
    }
  })
  let q = prepare_rows(rev, mask_offset=0, length=n / 2, mode=EmitNull).unwrap()
  let t = p.compose(q).unwrap()
  let ix = t.index()
  assert_true(p.index().output_ends.length() == 0)
  assert_true(ix.output_ends.length() == 0)
  let mut rank = 0
  for i in 0..<(n / 2) {
    assert_true(ix.output_for(source_row=2 * i).unwrap() == None)
    if i % 5 == 0 {
      assert_true(ix.output_for(source_row=2 * i + 1).unwrap() == None)
    } else {
      let link : RowLink = {
        source_row: 2 * i + 1,
        output_row: rank,
        forced_null: i % 3 == 0,
      }
      assert_true(ix.output_for(source_row=2 * i + 1).unwrap() == Some(link))
      assert_true(ix.source_for(output_row=rank).unwrap() == link)
      rank += 1
    }
  }
  assert_true(ix.source_for(output_row=rank) is Err(BadSlice))
  assert_true(
    ix.trace(output_offset=rank - 2, length=2) ==
    t.trace(output_offset=rank - 2, length=2),
  )
}

///|
test "index storage: gapless retained ranges omit the final cumulative end at Int32.max" {
  let hi = 2147483647
  let mask : Column[Bool] = {
    ends: [hi - 4, hi - 3, hi - 2, hi],
    values: [None, Some(true), None, Some(true)],
  }
  let p = prepare_runs(mask, mask_offset=0, length=hi, mode=EmitNull).unwrap()
  let ix = p.index()
  assert_true(ix.output_ends.length() == 3)
  assert_true(ix.output_ends[0] == hi - 4 && ix.output_ends[2] == hi - 2)
  for i in [0, hi - 5, hi - 4, hi - 3, hi - 2, hi - 1] {
    let a = ix.source_for(output_row=i).unwrap()
    assert_true(
      a.source_row == i && a.forced_null == (i < hi - 4 || i == hi - 3),
    )
    assert_true(ix.output_for(source_row=i).unwrap() == Some(a))
  }
  assert_true(
    ix.trace(output_offset=hi - 5, length=5) ==
    p.trace(output_offset=hi - 5, length=5),
  )
  assert_true(ix.trace(output_offset=hi - 1, length=2) is Err(BadSlice))
}

///|
test "index storage: general case, leading holes and trailing sentinel" {
  let hi = 2147483647
  let mask : Column[Bool] = {
    ends: [hi - 10, hi - 8, hi - 7, hi - 5, hi - 1, hi],
    values: [
      Some(false),
      None,
      Some(true),
      Some(false),
      Some(true),
      Some(false),
    ],
  }
  let p = prepare_runs(mask, mask_offset=0, length=hi, mode=EmitNull).unwrap()
  let ix = p.index()
  assert_true(
    ix.output_ends.length() == 2 &&
    ix.output_ends[0] == 2 &&
    ix.output_ends[1] == 3,
  )
  for i in [0, hi - 11, hi - 7, hi - 6, hi - 1] {
    assert_true(ix.output_for(source_row=i).unwrap() == None)
  }
  for k, i in [hi - 10, hi - 9, hi - 8, hi - 5, hi - 4, hi - 3, hi - 2] {
    let a = ix.source_for(output_row=k).unwrap()
    assert_true(a.source_row == i && a.forced_null == (k < 2))
    assert_true(ix.output_for(source_row=i).unwrap() == Some(a))
  }
}

///|
test "index storage: small count deficit, both search bounds active" {
  for hole in [0, 1, 65, 126, 127] {
    let flags : Array[Bool?] = Array::makei(128, fn(i) {
      if i == hole {
        Some(false)
      } else if i % 2 == 0 {
        None
      } else {
        Some(true)
      }
    })
    let p = prepare_rows(flags, mask_offset=0, length=128, mode=EmitNull).unwrap()
    let ix = p.index()
    assert_true(ix.output_ends.length() == 0)
    for i in 0..<128 {
      if i == hole {
        assert_true(ix.output_for(source_row=i).unwrap() == None)
      } else {
        let r = if i < hole { i } else { i - 1 }
        let a = ix.source_for(output_row=r).unwrap()
        assert_true(a.source_row == i && a.forced_null == (i % 2 == 0))
        assert_true(ix.output_for(source_row=i).unwrap() == Some(a))
      }
    }
  }
}

///|
test "index storage: only internal ends, even with one wide retained span" {
  let hi = 2147483647
  let p = prepare_runs(
    { ends: [2, hi - 1, hi], values: [Some(false), Some(true), Some(false)], },
    mask_offset=0,
    length=hi,
    mode=Drop,
  ).unwrap()
  let ix = p.index()
  assert_true(ix.output_ends.length() == 0)
  assert_true(ix.source_for(output_row=hi - 4).unwrap().source_row == hi - 2)
  assert_true(ix.output_for(source_row=hi - 1).unwrap() == None)
  assert_true(
    ix.output_for(source_row=hi - 2).unwrap().unwrap().output_row == hi - 4,
  )
  assert_true(ix.output_for(source_row=1).unwrap() == None)
  assert_true(
    ix.trace(output_offset=hi - 6, length=3) ==
    p.trace(output_offset=hi - 6, length=3),
  )
}

///|
test "index storage: exactly one width-two run at every possible location" {
  for j in 0..<65 {
    let flags : Array[Bool?] = Array::makei(66, fn(i) {
      let rank = if i <= j { i } else { i - 1 }
      if rank % 2 == 0 {
        None
      } else {
        Some(true)
      }
    })
    let p = prepare_rows(flags, mask_offset=0, length=66, mode=EmitNull).unwrap()
    let index = p.index()
    assert_true(index.output_ends.length() == 64)
    for i in 0..<66 {
      let link = index.source_for(output_row=i).unwrap()
      assert_true(
        link.output_row == i &&
        link.source_row == i &&
        link.forced_null == (flags[i] == None),
      )
      assert_true(index.output_for(source_row=i).unwrap() == Some(link))
      let n = (66 - i).min(3)
      assert_true(
        index.trace(output_offset=i, length=n) ==
        p.trace(output_offset=i, length=n),
      )
    }
  }
}
