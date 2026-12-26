///|
test "concat: rebase locally numbered chunks and coalesce across empty seams" {
  let a : @runsieve.Column[String] = {
    ends: [1, 2, 3],
    values: [None, Some("a"), Some("a")],
  }
  let b : @runsieve.Column[String] = {
    ends: [1, 2, 3],
    values: [Some("a"), None, None],
  }
  let e : @runsieve.Column[String] = { ends: [], values: [], }
  let c = @runsieve.Column::concat([e, a, e, b, e]).unwrap()
  assert_true(c.ends == [1, 4, 6] && c.values == [None, Some("a"), None])
  a.ends[0] = 777
  b.values[0] = None
  assert_true(c.ends == [1, 4, 6] && c.values == [None, Some("a"), None])
  let blank : @runsieve.Column[Int32] = @runsieve.Column::concat([]).unwrap()
  assert_true(blank.ends.is_empty() && blank.values.is_empty())
}

///|
test "concat: malformed later chunk, exact length cap and overflow" {
  let n = 2147483647
  let first : @runsieve.Column[Int32] = { ends: [n - 1], values: [None], }
  let one : @runsieve.Column[Int32] = { ends: [1], values: [None], }
  let bad : @runsieve.Column[Int32] = {
    ends: [1, 1],
    values: [Some(1), Some(2)],
  }
  assert_true(@runsieve.Column::concat([first, bad]) is Err(BadValues))
  assert_true(@runsieve.Column::concat([one, first, one]) is Err(BadSlice))
  let maxed = @runsieve.Column::concat([one, first]).unwrap()
  assert_true(maxed.ends == [n] && maxed.values == [None])
}

///|
test "concat: round trip every pair of cuts including empty and repeated runs" {
  let col = @runsieve.Column::from_rows([
    Some(1),
    None,
    None,
    Some(0),
    Some(0),
    Some(0),
    None,
  ])
  for i in 0..<8 {
    for j in i..<8 {
      let c = @runsieve.Column::concat([
        col.slice(offset=0, length=i).unwrap(),
        col.slice(offset=i, length=j - i).unwrap(),
        col.slice(offset=j, length=7 - j).unwrap(),
      ]).unwrap()
      assert_true(c.ends == col.ends && c.values == col.values)
    }
  }
}
