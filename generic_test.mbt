///|
test "direct generic: offset strings coalesce across a rejected run" {
  let words : @runsieve.Column[String] = {
    ends: [1, 3, 5, 6, 7, 8],
    values: [
      Some("prefix"),
      Some("检"),
      Some("drop"),
      Some("检"),
      None,
      Some("尾"),
    ],
  }
  let flags : @runsieve.Column[Bool] = {
    ends: [2, 4, 6, 7, 8, 9],
    values: [None, Some(true), Some(false), Some(true), None, Some(true)],
  }
  let a = words
    .filter(
      flags,
      data_offset=1,
      mask_offset=2,
      length=7,
      mode=@runsieve.EmitNull,
    )
    .unwrap()
  assert_true(
    a.ends == [3, 4, 5] && a.values == [Some("检"), None, Some("尾")],
  )
  let b = words
    .filter(flags, data_offset=1, mask_offset=2, length=7, mode=@runsieve.Drop)
    .unwrap()
  assert_true(b.ends == [3, 4] && b.values == [Some("检"), Some("尾")])
  a.values[0] = None
  assert_true(words.values[1] == Some("检"))
}

///|
test "direct generic: booleans and old Int32 API keep validation precedence" {
  let col : @runsieve.Column[Bool] = {
    ends: [1, 3, 4],
    values: [None, Some(false), Some(true)],
  }
  let bad : @runsieve.Column[Bool] = { ends: [1, 1], values: [None, None], }
  let picked = col
    .filter(
      col,
      data_offset=0,
      mask_offset=0,
      length=4,
      mode=@runsieve.EmitNull,
    )
    .unwrap()
  assert_true(picked.ends == [1, 2] && picked.values == [None, Some(true)])
  assert_true(
    bad.filter(bad, data_offset=0, mask_offset=0, length=0, mode=@runsieve.Drop)
    is Err(BadValues),
  )
  assert_true(
    col.filter(bad, data_offset=0, mask_offset=0, length=0, mode=@runsieve.Drop)
    is Err(BadMask),
  )
  assert_true(
    col.filter(col, data_offset=2, mask_offset=1, length=3, mode=@runsieve.Drop)
    is Err(BadSlice),
  )
  let empty = @runsieve.select_runs(
    { ends: [], values: [], },
    { ends: [], values: [], },
    data_offset=0,
    mask_offset=0,
    length=0,
    mode=@runsieve.Drop,
  ).unwrap()
  assert_true(empty.ends.is_empty())
}
