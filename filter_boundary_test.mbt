///|
fn nan_run(n : Int32) -> @runsieve.Column[Double] {
  let z = 0.0
  { ends: [n], values: [Some(z / z)], }
}

///|
test "filter: splitting a true mask leaves a single NaN run intact" {
  let a = nan_run(2)
  let split : @runsieve.Column[Bool] = {
    ends: [1, 2],
    values: [Some(true), Some(true)],
  }
  let direct = a
    .filter(split, data_offset=0, mask_offset=0, length=2, mode=Drop)
    .unwrap()
  let planned = @runsieve.prepare_runs(
      split,
      mask_offset=0,
      length=2,
      mode=Drop,
    )
    .unwrap()
    .apply(a, data_offset=0)
    .unwrap()
  assert_true(planned.ends == [2] && direct.ends == planned.ends)
  assert_true(direct.values.length() == 1 && direct.values[0].unwrap().is_nan())
}

///|
test "filter: two separate NaN data runs stay separate" {
  let z = 0.0
  let a : @runsieve.Column[Double] = {
    ends: [2, 4],
    values: [Some(z / z), Some(z / z)],
  }
  let mask : @runsieve.Column[Bool] = {
    ends: [1, 3, 4],
    values: [Some(true), Some(true), Some(true)],
  }
  let out = a
    .filter(mask, data_offset=0, mask_offset=0, length=4, mode=EmitNull)
    .unwrap()
  assert_true(out.ends == [2, 4])
  assert_true(
    out.values[0].unwrap().is_nan() && out.values[1].unwrap().is_nan(),
  )
}

///|
test "filter: an actual gap interrupts a true span" {
  let a = nan_run(5)
  let mask : @runsieve.Column[Bool] = {
    ends: [1, 2, 3, 4, 5],
    values: [Some(true), Some(false), Some(true), None, Some(true)],
  }
  let drop = a
    .filter(mask, data_offset=0, mask_offset=0, length=5, mode=Drop)
    .unwrap()
  let emit = a
    .filter(mask, data_offset=0, mask_offset=0, length=5, mode=EmitNull)
    .unwrap()
  assert_true(drop.ends == [1, 2, 3])
  assert_true(emit.ends == [1, 2, 3, 4] && emit.values[2] is None)
  assert_true(
    emit.values[1].unwrap().is_nan() && emit.values[3].unwrap().is_nan(),
  )
}

///|
test "filter: independent offsets clip both sides of split true spans" {
  let a = nan_run(9)
  let mask : @runsieve.Column[Bool] = {
    ends: [1, 4, 5, 10],
    values: [Some(false), Some(true), Some(true), Some(true)],
  }
  let result = a
    .filter(mask, data_offset=1, mask_offset=2, length=5, mode=EmitNull)
    .unwrap()
  assert_true(result.ends == [5] && result.values[0].unwrap().is_nan())
  result.ends[0] = 0
  result.values[0] = None
  assert_true(
    mask.ends == [1, 4, 5, 10] && a.ends == [9] && a.values[0].unwrap().is_nan(),
  )
  assert_true(
    a
    .filter(mask, data_offset=1, mask_offset=2, length=5, mode=EmitNull)
    .unwrap().ends ==
    [5],
  )
}

///|
test "filter: the first equal representative survives even over a gap" {
  let col : @runsieve.Column[Double] = {
    ends: [1, 4, 5],
    values: [Some(-0.0), Some(44.0), Some(0.0)],
  }
  let flags : @runsieve.Column[Bool] = {
    ends: [1, 4, 5],
    values: [Some(true), Some(false), Some(true)],
  }
  let out = col
    .filter(flags, data_offset=0, mask_offset=0, length=5, mode=Drop)
    .unwrap()
  assert_true(out.ends == [2] && 1.0 / out.values[0].unwrap() < 0.0)
}

///|
test "filter: source null and forced null coalesce even when crossing data run ends" {
  let a : @runsieve.Column[Int32] = {
    ends: [1, 3, 4, 6, 7, 8],
    values: [None, Some(8), Some(3), None, Some(0), Some(12)],
  }
  let mask : @runsieve.Column[Bool] = {
    ends: [1, 2, 4, 5, 6, 7, 8],
    values: [
      Some(true),
      None,
      None,
      Some(true),
      Some(true),
      Some(false),
      Some(true),
    ],
  }
  let out = a
    .filter(mask, data_offset=0, mask_offset=0, length=8, mode=EmitNull)
    .unwrap()
  assert_true(out.ends == [6, 7] && out.values == [None, Some(12)])
  let dropped = @runsieve.select_runs(
    a,
    mask,
    data_offset=0,
    mask_offset=0,
    length=8,
    mode=Drop,
  ).unwrap()
  assert_true(dropped.ends == [3, 4] && dropped.values == [None, Some(12)])
}

///|
test "filter: whole-column validation still precedes an empty slice" {
  let a = nan_run(2)
  let ok : @runsieve.Column[Bool] = {
    ends: [1, 2],
    values: [Some(false), None],
  }
  let bad : @runsieve.Column[Bool] = {
    ends: [1, 1],
    values: [Some(true), None],
  }
  assert_true(
    bad.filter(bad, data_offset=0, mask_offset=0, length=0, mode=Drop)
    is Err(BadValues),
  )
  assert_true(
    a.filter(bad, data_offset=4, mask_offset=0, length=0, mode=Drop)
    is Err(BadMask),
  )
  assert_true(
    a.filter(ok, data_offset=2, mask_offset=3, length=0, mode=Drop)
    is Err(BadSlice),
  )
  let empty = a
    .filter(ok, data_offset=2, mask_offset=2, length=0, mode=Drop)
    .unwrap()
  assert_true(empty.ends.is_empty() && empty.values.is_empty())
}

///|
test "filter: split near the signed limit without materializing any rows" {
  let last = 2147483647
  let a = nan_run(last)
  let mask : @runsieve.Column[Bool] = {
    ends: [1, last - 1, last],
    values: [Some(true), Some(true), Some(true)],
  }
  let full = a
    .filter(mask, data_offset=0, mask_offset=0, length=last, mode=Drop)
    .unwrap()
  let tail = a
    .filter(
      mask,
      data_offset=last - 2,
      mask_offset=last - 2,
      length=2,
      mode=Drop,
    )
    .unwrap()
  assert_true(full.ends == [last] && tail.ends == [2])
  assert_true(tail.values[0].unwrap().is_nan())
}
