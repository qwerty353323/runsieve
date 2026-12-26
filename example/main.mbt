///|
fn col_text(c : @runsieve.Column[Int32]) -> String {
  let es : Array[String] = []
  for e in c.ends {
    es.push("\{e}")
  }
  let vs : Array[String] = []
  for v in c.values {
    vs.push(
      match v {
        None => "null"
        Some(x) => "\{x}"
      },
    )
  }
  "ends=[" + es.join(",") + "], values=[" + vs.join(",") + "]"
}

///|
/// One six-sample window shared by three instruments, with one padded speed row.
fn main {
  let quality : Array[Bool?] = [
    Some(true),
    Some(true),
    Some(false),
    Some(true),
    None,
    Some(true),
  ]
  let temperature : @runsieve.Column[Int32] = {
    ends: [2, 3, 4, 5, 6],
    values: [Some(21), Some(98), Some(21), None, Some(23)],
  }
  let speed : @runsieve.Column[Int32] = {
    ends: [1, 3, 4, 6, 7],
    values: [Some(-1), Some(800), Some(0), Some(800), Some(900)],
  }
  let current : @runsieve.Column[Int32] = {
    ends: [1, 2, 3, 4, 6],
    values: [Some(4), None, Some(99), Some(4), Some(5)],
  }
  for mode in [@runsieve.Drop, @runsieve.EmitNull] {
    let plan = @runsieve.prepare_rows(quality, mask_offset=0, length=6, mode~).unwrap()
    let t = plan.apply(temperature, data_offset=0).unwrap()
    let s = plan.apply(speed, data_offset=1).unwrap()
    let c = plan.apply(current, data_offset=0).unwrap()
    let label = if mode == @runsieve.Drop { "Drop" } else { "EmitNull" }
    println("\{label}: \{plan.output_length()} rows")
    println("  temperature: \{col_text(t)}")
    println("  speed:       \{col_text(s)}")
    println("  current:     \{col_text(c)}")
    if mode == @runsieve.Drop {
      assert_true(t.ends == [3, 4] && t.values == [Some(21), Some(23)])
      assert_true(s.ends == [3, 4] && s.values == [Some(800), Some(900)])
      assert_true(
        c.ends == [1, 2, 3, 4] && c.values == [Some(4), None, Some(4), Some(5)],
      )
    } else {
      assert_true(t.ends == [3, 4, 5] && t.values == [Some(21), None, Some(23)])
      assert_true(
        s.ends == [3, 4, 5] && s.values == [Some(800), None, Some(900)],
      )
      assert_true(
        c.ends == [1, 2, 3, 4, 5] &&
        c.values == [Some(4), None, Some(4), None, Some(5)],
      )
    }
  }
}
