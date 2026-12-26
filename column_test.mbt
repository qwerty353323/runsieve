///|
test "column input: encode missing and repeated rows, slice as local runs" {
  let data : Array[String?] = [
    None,
    None,
    Some("a"),
    Some("a"),
    Some("a"),
    None,
    Some("b"),
  ]
  let c = @runsieve.Column::from_rows(data)
  assert_true(
    c.ends == [2, 5, 6, 7] && c.values == [None, Some("a"), None, Some("b")],
  )
  data[2] = None
  let piece = c.slice(offset=1, length=5).unwrap()
  assert_true(
    piece.ends == [1, 4, 5] && piece.values == [None, Some("a"), None],
  )
  piece.values[1] = Some("changed")
  piece.ends[0] = 42
  assert_true(c.ends[0] == 2 && c.values[1] == Some("a"))
  let empty : @runsieve.Column[Int32] = @runsieve.Column::from_rows([])
  assert_true(empty.slice(offset=0, length=0).unwrap().values.is_empty())
}

///|
test "column input: normalize adjacent runs, check entire source and avoid overflow" {
  let n = 2147483647
  let c : @runsieve.Column[Bool] = {
    ends: [2, 5, n],
    values: [Some(true), Some(true), None],
  }
  let a = c.slice(offset=1, length=n - 1).unwrap()
  assert_true(a.ends == [4, n - 1] && a.values == [Some(true), None])
  assert_true(c.slice(offset=n, length=0).unwrap().ends.is_empty())
  assert_true(c.slice(offset=n - 1, length=2) is Err(BadSlice))
  assert_true(c.slice(offset=-1, length=0) is Err(BadSlice))
  assert_true(c.slice(offset=0, length=-1) is Err(BadSlice))
  c.ends[2] = 5
  assert_true(c.slice(offset=0, length=0) is Err(BadValues))
}

///|
test "column input: every short ternary slice matches an independent row encoder" {
  for seed in 0..<729 {
    let mut state = seed
    let rows : Array[Int32?] = []
    for _ in 0..<6 {
      rows.push(if state % 3 == 0 { None } else { Some(state % 3) })
      state = state / 3
    }
    let c = @runsieve.Column::from_rows(rows)
    for start in 0..<7 {
      for stop in start..<7 {
        let short = []
        for i in start..<stop {
          short.push(rows[i])
        }
        let expected = qa_encode_int(short)
        let result = c.slice(offset=start, length=stop - start).unwrap()
        assert_true(
          result.ends == expected.ends && result.values == expected.values,
        )
      }
    }
  }
}
