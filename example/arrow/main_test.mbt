///|
test "bridge: physical children, sliced validity and plain JSON null" {
  let meta =
    #|{"ends":[2,3,4,6,8],"values":[21,null,23,55,61],"data_offset":1,"bit_offset":5,"length":7,"has_validity":true,"mode":"EmitNull"}
  assert_eq(
    @arrow.select_bits(meta, b"\x75\xf7", b"\xff\xfe"),
    "{\"ends\":[1,3,4,5],\"values\":[21,null,55,61]}",
  )
}

///|
test "bridge: a false validity bit overrides a one in the values bitmap" {
  let meta =
    #|{"ends":[3],"values":[-2147483648],"data_offset":0,"bit_offset":0,"length":3,"has_validity":true,"mode":"Drop"}
  assert_eq(
    @arrow.select_bits(meta, b"\xff", b"\x05"),
    "{\"ends\":[2],\"values\":[-2147483648]}",
  )
  assert_eq(@arrow.select_bits(meta, b"\xff", b""), "{\"error\":\"BadMask\"}")
}

///|
test "bridge: bad modes, malformed children and invalid numeric payloads fail" {
  let unknown =
    #|{"ends":[],"values":[],"data_offset":0,"bit_offset":0,"length":0,"has_validity":false,"mode":"delete"}
  let invalid =
    #|{"ends":[2,2],"values":[1,2],"data_offset":0,"bit_offset":0,"length":2,"has_validity":false,"mode":"Drop"}
  let literal =
    #|{"ends":[1],"values":["not a number"],"data_offset":0,"bit_offset":0,"length":1,"has_validity":false,"mode":"Drop"}
  assert_eq(@arrow.select_bits(unknown, b"", b""), "{\"error\":\"BadMode\"}")
  assert_eq(
    @arrow.select_bits(invalid, b"\x00", b""),
    "{\"error\":\"BadValues\"}",
  )
  assert_eq(
    @arrow.select_bits(literal, b"\x01", b""),
    "{\"error\":\"BadValue\"}",
  )
  assert_eq(@arrow.select_bits("{}", b"", b""), "{\"error\":\"BadRequest\"}")
  assert_eq(@arrow.select_bits("x", b"", b""), "{\"error\":\"BadJson\"}")
}
