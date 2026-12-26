///|
/// Seven samples share a packed quality bitmap starting in the middle of a
/// byte. Bits outside the slice are deliberately nonzero. Two missing values
/// coalesce in the filtered column, yet their reasons remain distinguishable.
fn main {
  let signal : @runsieve.Column[Int32] = @runsieve.Column::from_rows([
    Some(100),
    Some(21),
    None,
    Some(80),
    Some(69),
    Some(21),
    Some(33),
    Some(50),
  ])
  // Bits 5..11: true, true, false, unknown, true, true, false.
  let first = @runsieve.prepare_bitmap(
    b"\x75\xf7",
    validity=Some(b"\xff\xfe"),
    bit_offset=5,
    length=7,
    mode=@runsieve.EmitNull,
  ).unwrap()
  // The reviewer excludes position 3 in the first result.
  let review = @runsieve.prepare_bitmap(
    b"\x17",
    validity=None,
    bit_offset=0,
    length=5,
    mode=@runsieve.Drop,
  ).unwrap()
  let plan = first.compose(review).unwrap()
  let column = plan.apply(signal, data_offset=1).unwrap()
  guard column.ends == [1, 3, 4] && column.values == [Some(21), None, Some(33)] else {
    abort("wrong packed selection")
  }
  let idx = plan.index()
  let n = first.output_length()
  let k = plan.output_length()
  println("bitmap: 7 source rows -> \{n} outputs -> \{k} after review")
  for output_row in 1..<3 {
    let link = idx.source_for(output_row~).unwrap()
    let cause = if link.forced_null {
      "unknown flag"
    } else {
      "missing reading"
    }
    let origin = link.source_row
    println("output=\{output_row} <- source=\{origin}: \{cause}")
  }
  guard idx.output_for(source_row=2).unwrap() == None else {
    abort("dropped row was retained")
  }
  let tail = idx.output_for(source_row=5).unwrap().unwrap()
  let at = tail.output_row
  println("source=2 -> dropped; source=5 -> output=\{at}")
}
