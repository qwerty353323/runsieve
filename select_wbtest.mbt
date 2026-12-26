///|
test "different offsets: keep selected null data and coalesce across skipped runs" {
  let data : Column[Int32] = {
    ends: [1, 3, 4, 6, 8],
    values: [Some(9), Some(1), Some(2), Some(1), None],
  }
  let mask : Column[Bool] = {
    ends: [2, 4, 5, 6, 7, 9],
    values: [None, Some(true), Some(false), Some(true), None, Some(true)],
  }
  let drop = select_runs(
    data,
    mask,
    data_offset=1,
    mask_offset=2,
    length=7,
    mode=Drop,
  ).unwrap()
  assert_true(drop.ends == [3, 5] && drop.values == [Some(1), None])
  let emit = select_runs(
    data,
    mask,
    data_offset=1,
    mask_offset=2,
    length=7,
    mode=EmitNull,
  ).unwrap()
  assert_true(emit.ends == [3, 6] && emit.values == [Some(1), None])
}

///|
test "a single run at Int32 max stays compressed; overflow fails before addition" {
  let n = 2147483647
  let data : Column[Int32] = { ends: [n], values: [Some(7)], }
  let mask : Column[Bool] = { ends: [n], values: [Some(true)], }
  let r = select_runs(
    data,
    mask,
    data_offset=0,
    mask_offset=0,
    length=n,
    mode=Drop,
  ).unwrap()
  assert_true(r.ends == [n] && r.values == [Some(7)])
  assert_true(
    select_runs(data, mask, data_offset=1, mask_offset=0, length=n, mode=Drop)
    is Err(BadSlice),
  )
  let empty = select_runs(
    data,
    mask,
    data_offset=n,
    mask_offset=n,
    length=0,
    mode=Drop,
  ).unwrap()
  assert_true(empty.ends.is_empty() && empty.values.is_empty())
}

///|
test "invalid runs are errors even for an empty slice" {
  let bad : Column[Int32] = { ends: [1, 1], values: [None, None], }
  let mask : Column[Bool] = { ends: [1], values: [], }
  assert_true(
    select_runs(bad, mask, data_offset=0, mask_offset=0, length=0, mode=Drop)
    is Err(BadValues),
  )
  let empty : Column[Int32] = { ends: [], values: [], }
  assert_true(
    select_runs(empty, mask, data_offset=0, mask_offset=0, length=0, mode=Drop)
    is Err(BadMask),
  )
}
