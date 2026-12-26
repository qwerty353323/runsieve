///|
fn test_bitmap_rows(
  values : Bytes,
  valid : Bytes?,
  start : Int32,
  length : Int32,
) -> Array[Bool?] {
  Array::makei(length, i => {
    let pos = start + i
    let weight = 1 << (pos % 8)
    let present = match valid {
      Some(v) => (v[pos / 8].to_int() & weight) != 0
      None => true
    }
    if present {
      Some((values[pos / 8].to_int() & weight) != 0)
    } else {
      None
    }
  })
}

///|
fn compare_bitmap_rows(
  values : Bytes,
  validity : Bytes?,
  start : Int32,
  length : Int32,
) -> Bool {
  let rows = test_bitmap_rows(values, validity, start, length)
  for mode in [@runsieve.Drop, @runsieve.EmitNull] {
    let packed = @runsieve.prepare_bitmap(
      values,
      validity~,
      bit_offset=start,
      length~,
      mode~,
    ).unwrap()
    let plain = @runsieve.prepare_rows(rows, mask_offset=0, length~, mode~).unwrap()
    let count = plain.output_length()
    if packed.output_length() != count ||
      packed.trace(output_offset=0, length=count).unwrap() !=
      plain.trace(output_offset=0, length=count).unwrap() {
      return false
    }
  }
  true
}

///|
test "bitmap: all value and validity byte pairs in both modes" {
  for a in 0..<256 {
    let values = Bytes::make(1, a.to_byte())
    for b in 0..<256 {
      let validity = Some(Bytes::make(1, b.to_byte()))
      if !compare_bitmap_rows(values, validity, 0, 8) {
        fail("values=\{a}, validity=\{b}")
      }
    }
  }
}

///|
test "bitmap: every slice of adjacent bytes including guard bits" {
  let values = b"\x75\xf7\x80\x01\xff\xff\x00\x00\xab"
  let valid = b"\xff\xfe\x81\x01\x00\xff\xff\x00\x55"
  for start in 0..<(values.length() * 8 + 1) {
    for width in 0..<(values.length() * 8 - start + 1) {
      assert_true(compare_bitmap_rows(values, Some(valid), start, width))
      assert_true(compare_bitmap_rows(values, None, start, width))
    }
  }
}

///|
test "bitmap: do not read or count bits outside the window" {
  // Identical active flags. Values under a null and guard bits disagree.
  let a = @runsieve.prepare_bitmap(
    b"\x75\xf7",
    validity=Some(b"\xff\xfe"),
    bit_offset=5,
    length=7,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let b = @runsieve.prepare_bitmap(
    b"\x60\x06",
    validity=Some(b"\xe0\x0e"),
    bit_offset=5,
    length=7,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let c = @runsieve.Column::from_rows([
    Some("a"),
    None,
    Some("b"),
    Some("a"),
    Some("a"),
    Some("a"),
    Some("c"),
  ])
  for p in [a, b] {
    let r = p.apply(c, data_offset=0).unwrap()
    assert_true(r.ends == [1, 3, 5])
    assert_true(r.values == [Some("a"), None, Some("a")])
    assert_true(p.output_length() == 5)
  }
  assert_true(
    a.trace(output_offset=0, length=5).unwrap() ==
    b.trace(output_offset=0, length=5).unwrap(),
  )
}

///|
test "bitmap: reject short buffers and unsafe arithmetic, allow an empty end slice" {
  let compile = (v, valid, start, n) => {
    @runsieve.prepare_bitmap(
      v,
      validity=valid,
      bit_offset=start,
      length=n,
      mode=@runsieve.Drop,
    )
  }
  assert_true(compile(b"", None, 0, 0).unwrap().output_length() == 0)
  assert_true(
    compile(b"\x00", Some(b"\x00"), 8, 0).unwrap().output_length() == 0,
  )
  assert_true(compile(b"\x00", None, 8, 1) is Err(@runsieve.BadMask))
  assert_true(
    compile(b"\xff\x01", Some(b"\xff"), 7, 2) is Err(@runsieve.BadMask),
  )
  assert_true(compile(b"", None, 1, 0) is Err(@runsieve.BadMask))
  assert_true(compile(b"", None, -1, 0) is Err(@runsieve.BadSlice))
  assert_true(compile(b"", None, 0, -1) is Err(@runsieve.BadSlice))
  assert_true(compile(b"", None, 2147483647, 1) is Err(@runsieve.BadSlice))
  assert_true(compile(b"", None, 1, 2147483647) is Err(@runsieve.BadSlice))
  assert_true(compile(b"", None, 0, 2147483647) is Err(@runsieve.BadMask))
}

///|
test "bitmap: a long constant state produces just one span" {
  let n = 1048576
  let p = @runsieve.prepare_bitmap(
    Bytes::make(n / 8, 0xff),
    validity=Some(Bytes::make(n / 8, 0x00)),
    bit_offset=1,
    length=n - 2,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let spans = p.trace(output_offset=0, length=n - 2).unwrap()
  assert_true(spans.length() == 1 && spans[0].forced_null)
  assert_true(spans[0].source_start == 0 && spans[0].length == n - 2)
}
