///|
test "trace: adjacent data null and mask null have distinct provenance" {
  let data : @runsieve.Column[Int32] = {
    ends: [2, 3, 4, 5, 6],
    values: [Some(77), None, Some(8), Some(0), Some(9)],
  }
  let flags = [
    Some(false),
    Some(true),
    Some(true),
    None,
    Some(false),
    Some(true),
  ]
  let p = @runsieve.prepare_rows(
    flags,
    mask_offset=1,
    length=5,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let col = p.apply(data, data_offset=1).unwrap()
  assert_true(col.ends == [1, 3, 4] && col.values == [Some(77), None, Some(9)])
  let origins = p.trace(output_offset=1, length=3).unwrap()
  let expected : Array[@runsieve.SourceSpan] = [
    { output_start: 1, source_start: 1, length: 1, forced_null: false, },
    { output_start: 2, source_start: 2, length: 1, forced_null: true, },
    { output_start: 3, source_start: 4, length: 1, forced_null: false, },
  ]
  assert_true(origins == expected)
  origins.clear()
  assert_true(p.trace(output_offset=1, length=3).unwrap() == expected)
}

///|
test "trace: every subrange agrees with row positions across gaps and nulls" {
  for code in 0..<243 {
    let flags = ternary_flags(5, code)
    for mode in [@runsieve.Drop, @runsieve.EmitNull] {
      let p = @runsieve.prepare_rows(flags, mask_offset=0, length=5, mode~).unwrap()
      let rows = []
      for i, flag in flags {
        if flag == Some(true) || (flag == None && mode == @runsieve.EmitNull) {
          rows.push((i, flag == None))
        }
      }
      let n = rows.length()
      for a in 0..<(n + 1) {
        for b in a..<(n + 1) {
          let mut k = a
          for s in p.trace(output_offset=a, length=b - a).unwrap() {
            assert_true(s.output_start == k && s.length > 0)
            for j in 0..<s.length {
              assert_true(rows[k] == (s.source_start + j, s.forced_null))
              k += 1
            }
          }
          assert_true(k == b)
        }
      }
    }
  }
}

///|
test "trace: composed plan keeps original coordinates up to Int32.max" {
  let n = 2147483647
  let p = @runsieve.prepare_runs(
    { ends: [n - 2, n], values: [Some(false), Some(true)], },
    mask_offset=0,
    length=n,
    mode=@runsieve.Drop,
  ).unwrap()
  let q = @runsieve.prepare_rows(
    [Some(false), None],
    mask_offset=0,
    length=2,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let c = p.compose(q).unwrap()
  let trace = c.trace(output_offset=0, length=1).unwrap()
  assert_true(
    trace.length() == 1 &&
    trace[0].forced_null &&
    trace[0].source_start == n - 1,
  )
  assert_true(c.trace(output_offset=1, length=0).unwrap().is_empty())
  assert_true(c.trace(output_offset=1, length=n) is Err(BadSlice))
  assert_true(c.trace(output_offset=-1, length=0) is Err(BadSlice))
  assert_true(c.trace(output_offset=0, length=-1) is Err(BadSlice))
}
