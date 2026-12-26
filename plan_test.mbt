///|
test "plan: reapply one selection to shifted, independently typed columns" {
  let flags : Array[Bool?] = [
    Some(false),
    Some(true),
    Some(true),
    Some(false),
    Some(true),
    None,
    Some(true),
  ]
  let p = @runsieve.prepare_rows(
    flags,
    mask_offset=1,
    length=6,
    mode=@runsieve.Drop,
  ).unwrap()
  let temp : @runsieve.Column[Int32] = {
    ends: [2, 3, 4, 5, 6],
    values: [Some(21), Some(98), Some(21), None, Some(23)],
  }
  let states : @runsieve.Column[String] = {
    ends: [1, 2, 3, 4, 6, 7],
    values: [Some("before"), Some("A"), None, Some("X"), None, Some("B")],
  }
  let t = p.apply(temp, data_offset=0).unwrap()
  let s = p.apply(states, data_offset=1).unwrap()
  assert_true(p.output_length() == 4)
  assert_true(t.ends == [3, 4] && t.values == [Some(21), Some(23)])
  assert_true(s.ends == [1, 3, 4] && s.values == [Some("A"), None, Some("B")])
}

///|
test "plan: neither mutable masks nor previous results alias the plan" {
  let rows : Array[Bool?] = [Some(true), None, Some(false), Some(true)]
  let runs = qa_encode_bool(rows)
  let a = @runsieve.prepare_rows(
    rows,
    mask_offset=0,
    length=4,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let b = @runsieve.prepare_runs(
    runs,
    mask_offset=0,
    length=4,
    mode=@runsieve.EmitNull,
  ).unwrap()
  rows[0] = None
  runs.ends[0] = 2
  runs.values[0] = Some(false)
  let data : @runsieve.Column[Int32] = {
    ends: [1, 3, 4],
    values: [None, Some(4), Some(8)],
  }
  for p in [a, b] {
    let first = p.apply(data, data_offset=0).unwrap()
    first.ends[0] = 0
    first.values[0] = Some(-1)
    let x = p.apply(data, data_offset=0).unwrap()
    assert_true(p.output_length() == 3)
    assert_true(x.ends == [2, 3] && x.values == [None, Some(8)])
    assert_true(
      data.ends == [1, 3, 4] && data.values == [None, Some(4), Some(8)],
    )
  }
}

///|
test "plan: reject invalid shapes and windows even for zero selected rows" {
  let broken : @runsieve.Column[Bool] = {
    ends: [1, 1],
    values: [Some(true), None],
  }
  let rejected = @runsieve.prepare_runs(
    broken,
    mask_offset=0,
    length=0,
    mode=@runsieve.Drop,
  )
  guard rejected is Err(@runsieve.BadMask) else { fail("bad mask") }
  let flags : Array[Bool?] = [None, Some(false)]
  let m = qa_encode_bool(flags)
  for
    params in [
      (-1, 1),
      (0, -1),
      (2, 1),
      (3, 0),
      (1, 2147483647),
      (2147483647, 1),
    ] {
    let (start, n) = params
    let x = @runsieve.prepare_rows(
      flags,
      mask_offset=start,
      length=n,
      mode=@runsieve.Drop,
    )
    let y = @runsieve.prepare_runs(
      m,
      mask_offset=start,
      length=n,
      mode=@runsieve.Drop,
    )
    guard x is Err(@runsieve.BadSlice) else { fail("row mask slice") }
    guard y is Err(@runsieve.BadSlice) else { fail("run mask slice") }
  }
  let p = @runsieve.prepare_runs(
    m,
    mask_offset=0,
    length=2,
    mode=@runsieve.Drop,
  ).unwrap()
  assert_true(p.output_length() == 0)
  let ok = p.apply(m, data_offset=0).unwrap()
  assert_true(ok.ends.is_empty() && ok.values.is_empty())
  for off in [-1, 1, 2147483647] {
    guard p.apply(m, data_offset=off) is Err(@runsieve.BadSlice) else {
      fail("data slice")
    }
  }
  guard p.apply(broken, data_offset=0) is Err(@runsieve.BadValues) else {
    fail("bad data")
  }
  let empty = @runsieve.prepare_rows(
    flags,
    mask_offset=2,
    length=0,
    mode=@runsieve.EmitNull,
  ).unwrap()
  assert_true(empty.apply(m, data_offset=2).unwrap().ends.is_empty())
}

///|
test "plan: max-length sparse window, fill-null span and overflow guards" {
  let n = 2147483647
  let data : @runsieve.Column[Int32] = { ends: [n], values: [Some(7)], }
  let m : @runsieve.Column[Bool] = {
    ends: [1, n - 1, n],
    values: [Some(true), None, Some(true)],
  }
  let p = @runsieve.prepare_runs(
    m,
    mask_offset=0,
    length=n,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let y = p.apply(data, data_offset=0).unwrap()
  assert_true(p.output_length() == n && y.ends == [1, n - 1, n])
  assert_true(y.values == [Some(7), None, Some(7)])
  guard p.apply(data, data_offset=1) is Err(@runsieve.BadSlice) else {
    fail("limit")
  }
  let last = @runsieve.prepare_runs(
    m,
    mask_offset=n - 1,
    length=1,
    mode=@runsieve.Drop,
  ).unwrap()
  assert_true(last.apply(data, data_offset=n - 1).unwrap().ends == [1])
}

///|
test "plan: compare all slices of 81 four-row masks with independent row truth" {
  let data = qa_encode_int([Some(3), None, Some(3), Some(4), Some(4)])
  let choices : Array[Bool?] = [None, Some(false), Some(true)]
  for code in 0..<81 {
    let mut number = code
    let rows = []
    for _ in 0..<4 {
      rows.push(choices[number % 3])
      number = number / 3
    }
    // Nonminimal encoding must have exactly the same semantics.
    let mask : @runsieve.Column[Bool] = { ends: [1, 2, 3, 4], values: rows, }
    for off in 0..<5 {
      for n in 0..<(5 - off) {
        for mode in [@runsieve.Drop, @runsieve.EmitNull] {
          let expected = qa_truth(data, mask, 1, off, n, mode)
          let a = @runsieve.prepare_runs(mask, mask_offset=off, length=n, mode~).unwrap()
          let b = @runsieve.prepare_rows(rows, mask_offset=off, length=n, mode~).unwrap()
          for p in [a, b] {
            let out = p.apply(data, data_offset=1).unwrap()
            assert_true(
              out.ends == expected.ends && out.values == expected.values,
            )
            qa_check_invariants(out, p.output_length(), "selection plan")
          }
        }
      }
    }
  }
}
