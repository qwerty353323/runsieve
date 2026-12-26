///|
/// With EmitNull the last selected row must be null, not the original value.
/// Exercise the same logical input before, at and after several word boundaries.
test "trailing unknown after complete 64-row reject blocks" {
  for
    n in [
      0, 1, 31, 32, 62, 63, 64, 65, 126, 127, 128, 129, 191, 192, 193, 255, 256,
      257,
    ] {
    let data : @runsieve.Column[Int32] = {
      ends: Array::makei(n + 1, i => i + 1),
      values: Array::makei(n + 1, i => Some(i)),
    }
    let mask : @runsieve.Column[Bool] = if n == 0 {
      { ends: [1], values: [None], }
    } else {
      { ends: [n, n + 1], values: [Some(false), None], }
    }
    let flags : Array[Bool?] = Array::make(n + 1, Some(false))
    flags[n] = None
    for mode in [@runsieve.EmitNull, @runsieve.Drop] {
      let direct = @runsieve.select_runs(
        data,
        mask,
        data_offset=0,
        mask_offset=0,
        length=n + 1,
        mode~,
      ).unwrap()
      let runs = @runsieve.prepare_runs(
        mask,
        mask_offset=0,
        length=n + 1,
        mode~,
      ).unwrap()
      let rows = @runsieve.prepare_rows(
        flags,
        mask_offset=0,
        length=n + 1,
        mode~,
      ).unwrap()
      let from_runs = runs.apply(data, data_offset=0).unwrap()
      let from_rows = rows.apply(data, data_offset=0).unwrap()
      let expected = if mode == @runsieve.Drop { 0 } else { 1 }
      assert_true(runs.output_length() == expected)
      assert_true(rows.output_length() == expected)
      for result in [direct, from_runs, from_rows] {
        if mode == @runsieve.Drop {
          assert_true(result.ends.is_empty() && result.values.is_empty())
        } else {
          assert_true(result.ends == [1] && result.values == [None])
        }
      }
    }
  }
}

///|
/// An offset window may cross storage boundaries but never borrow a value
/// from a rejected row. A selected real null next to a forced null coalesces.
test "offset mask tail merges an emitted null with a selected null" {
  let data : @runsieve.Column[Int32] = {
    ends: [2, 66, 67, 68, 69],
    values: [Some(-9), Some(7), Some(64), None, Some(8)],
  }
  let flags : Array[Bool?] = Array::make(68, Some(false))
  flags[0] = Some(true)
  flags[65] = None
  flags[66] = Some(true)
  flags[67] = Some(true)
  let mask : @runsieve.Column[Bool] = {
    ends: [1, 65, 66, 68],
    values: [Some(true), Some(false), None, Some(true)],
  }
  for mode in [@runsieve.EmitNull, @runsieve.Drop] {
    let a = @runsieve.select_runs(
      data,
      mask,
      data_offset=2,
      mask_offset=1,
      length=66,
      mode~,
    ).unwrap()
    let b = @runsieve.prepare_runs(mask, mask_offset=1, length=66, mode~)
      .unwrap()
      .apply(data, data_offset=2)
      .unwrap()
    let c = @runsieve.prepare_rows(flags, mask_offset=1, length=66, mode~)
      .unwrap()
      .apply(data, data_offset=2)
      .unwrap()
    let size = if mode == @runsieve.EmitNull { 2 } else { 1 }
    for col in [a, b, c] {
      assert_true(col.ends == [size] && col.values == [None])
    }
  }
}
