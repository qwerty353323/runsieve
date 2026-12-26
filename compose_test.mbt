///|
fn ternary_flags(n : Int32, code : Int32) -> Array[Bool?] {
  let mut v = code
  let flags = []
  for _ in 0..<n {
    flags.push(
      match v % 3 {
        0 => Some(false)
        1 => Some(true)
        _ => None
      },
    )
    v = v / 3
  }
  flags
}

///|
test "compose: all pairs of three-row masks in both policies, against sequential execution" {
  let input : @runsieve.Column[Int32] = {
    ends: [1, 2, 3, 4],
    values: [Some(99), Some(5), None, Some(5)],
  }
  for x in 0..<27 {
    for m in [@runsieve.Drop, @runsieve.EmitNull] {
      let p = @runsieve.prepare_rows(
        ternary_flags(3, x),
        mask_offset=0,
        length=3,
        mode=m,
      ).unwrap()
      let mid = p.apply(input, data_offset=1).unwrap()
      let n = p.output_length()
      let mut count = 1
      for _ in 0..<n {
        count = count * 3
      }
      for y in 0..<count {
        let second = @runsieve.Column::from_rows(ternary_flags(n, y))
        for k in [@runsieve.Drop, @runsieve.EmitNull] {
          let q = @runsieve.prepare_runs(
            second,
            mask_offset=0,
            length=n,
            mode=k,
          ).unwrap()
          let direct = q.apply(mid, data_offset=0).unwrap()
          let both = p.compose(q).unwrap()
          let result = both.apply(input, data_offset=1).unwrap()
          assert_true(
            result.values == direct.values && result.ends == direct.ends,
          )
          assert_true(both.output_length() == q.output_length())
        }
      }
    }
  }
}

///|
test "compose: original window stays mandatory even with empty output" {
  let a = @runsieve.prepare_rows(
    [Some(false), None],
    mask_offset=0,
    length=2,
    mode=@runsieve.Drop,
  ).unwrap()
  let b = @runsieve.prepare_rows(
    [],
    mask_offset=0,
    length=0,
    mode=@runsieve.EmitNull,
  ).unwrap()
  assert_true(a.compose(a) is Err(BadSlice))
  let c = a.compose(b).unwrap()
  let small = @runsieve.Column::from_rows([Some("short")])
  assert_true(c.apply(small, data_offset=0) is Err(BadSlice))
  assert_true(c.output_length() == 0)
}

///|
test "compose: final rows at Int32.max retain first-stage null and avoid overflow" {
  let n = 2147483647
  let p = @runsieve.prepare_runs(
    { ends: [n - 3, n - 2, n], values: [Some(false), None, Some(true)], },
    mask_offset=0,
    length=n,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let q = @runsieve.prepare_rows(
    [Some(true), None, Some(true)],
    mask_offset=0,
    length=3,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let data : @runsieve.Column[String] = { ends: [n], values: [Some("ok")], }
  let c = p.compose(q).unwrap().apply(data, data_offset=0).unwrap()
  assert_true(c.ends == [2, 3] && c.values == [None, Some("ok")])
}
