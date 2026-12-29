///|
test "block demo rejects invalid flags, widths and point offsets" {
  let k = "KKKKKK"
  for bad in ["", "KKKKK", "KKKKKKK", "KKKXKK"] {
    assert_eq(
      @demo.compare_blocks(k, k, k, bad, 1, 0, false),
      "{\"error\":\"BadMask\"}",
    )
  }
  for width in [-1, 0, 357913942] {
    assert_eq(
      @demo.compare_blocks(k, k, k, k, width, 0, false),
      "{\"error\":\"BadSlice\"}",
    )
  }
  for offset in [-1, 6] {
    assert_eq(
      @demo.compare_blocks(k, k, k, k, 1, offset, true),
      "{\"error\":\"BadSlice\"}",
    )
  }
}

///|
test "block demo: output probe outside one side, zero rows and a large window" {
  let k = "KKKKKK"
  let raw = @demo.compare_blocks("DDDDDD", k, k, k, 357913941, 2147483645, true)
  guard @json.parse(raw) is Object(both) else { fail("bad result") }
  guard both.get("left") is Some(Object(left)) else { fail("no left branch") }
  guard both.get("right") is Some(Object(right)) else {
    fail("no right branch")
  }
  assert_true(left.get("point") == Some(@json.parse("null")))
  assert_true(right.get("rows") == Some(@json.parse("2147483646")))
  assert_true(both.get("changed") == Some(@json.parse("2147483646")))
}

///|
test "block demo: ordinary numbers or null at the wire boundary" {
  let raw = @demo.compare_blocks(
    "KNDKNK", "KKKNDK", "KKNNDK", "KNDKKK", 1, 1, true,
  )
  guard @json.parse(raw) is Object(fields) else { fail("no result") }
  assert_true(fields.get("same") == Some(@json.parse("true")))
  assert_true(fields.get("first") == Some(@json.parse("1")))
  assert_true(fields.get("changed") == Some(@json.parse("4")))
  for key in ["left", "right"] {
    guard fields.get(key) is Some(Object(side)) else { fail("no summary") }
    guard side.get("point") is Some(Object(row)) else { fail("no point") }
    let stage = if key == "left" { "1" } else { "2" }
    assert_true(row.get("forced") == Some(@json.parse(stage)))
    assert_true(row.get("dropped") == Some(@json.parse("null")))
  }
}
