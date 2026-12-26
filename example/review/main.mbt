///|
/// Why do two missing readings form one output run? Trace one to its
/// original data and the other to a missing quality flag. All coordinates
/// in this program are zero-based. Input data is synthetic.
fn main {
  let data = @runsieve.Column::from_rows([
    Some(21),
    None,
    Some(98),
    Some(24),
    Some(77),
    Some(21),
  ])
  let flags = @runsieve.Column::from_rows([
    Some(true),
    Some(true),
    Some(false),
    None,
    Some(true),
    Some(true),
  ])
  let quality = @runsieve.prepare_runs(
    flags,
    mask_offset=0,
    length=6,
    mode=@runsieve.EmitNull,
  ).unwrap()
  let review = @runsieve.prepare_rows(
    [Some(true), Some(true), Some(true), Some(false), Some(true)],
    mask_offset=0,
    length=5,
    mode=@runsieve.Drop,
  ).unwrap()
  let both = quality.compose(review).unwrap()
  let final_col = both.apply(data, data_offset=0).unwrap()
  assert_true(
    final_col.ends == [1, 3, 4] &&
    final_col.values == [Some(21), None, Some(21)],
  )
  let origins = both.trace(output_offset=1, length=2).unwrap()
  assert_true(origins.length() == 2)
  assert_true(origins[0].source_start == 1 && !origins[0].forced_null)
  assert_true(origins[1].source_start == 3 && origins[1].forced_null)
  for s in origins {
    let cause = if s.forced_null { "unknown flag" } else { "missing reading" }
    println("output=\{s.output_start} source=\{s.source_start}: \{cause}")
  }

  // A producer cannot send six rows when the maximum lead is two.
  // Retry from the start: none of the rejected rows was accepted.
  let f = @stream.ChunkedFilter::bounded(@runsieve.EmitNull, max_pending=2).unwrap()
  assert_true(f.push_data(data) is Err(Backpressure))
  assert_true(f.progress().data_rows == 0L)
  f.push_data(data.slice(offset=0, length=2).unwrap()).unwrap()
  f.push_mask(flags.slice(offset=0, length=3).unwrap()).unwrap()
  let first = f.drain()
  f.push_data(data.slice(offset=2, length=3).unwrap()).unwrap()
  f.push_mask(flags.slice(offset=3, length=3).unwrap()).unwrap()
  assert_true(f.finish() is Err(LengthMismatch))
  let second = f.drain()
  f.push_data(data.slice(offset=5, length=1).unwrap()).unwrap()
  let all = @runsieve.Column::concat([first, second, f.finish().unwrap()]).unwrap()
  let full = quality.apply(data, data_offset=0).unwrap()
  assert_true(all.ends == full.ends && all.values == full.values)
  let checked = review.apply(all, data_offset=0).unwrap()
  assert_true(
    checked.ends == final_col.ends && checked.values == final_col.values,
  )
  println(
    "review OK: first=\{f.output_length()} final=\{both.output_length()} runs=\{checked.ends.length()}",
  )
  audit_demo()
}

///|
/// Two source files, two decisions and three independent reasons for null.
/// Keep the first and second indexes: a single composed forced_null bit
/// cannot tell which stage erased the value. The small input is synthetic.
fn audit(swap : Bool) -> (@runsieve.Column[Int32], Array[String]) raise {
  let reading = if swap { Some(28) } else { None }
  let other = if swap { None } else { Some(28) }
  let ok = Some(true)
  let no = Some(false)
  // A:101..103 followed by B:5..8. Keep file lines one-based.
  let raw = [Some(21), reading, Some(98), other, Some(77), Some(33), None]
  let quality = if swap {
    [ok, None, no, ok, ok, ok, None]
  } else {
    [ok, ok, no, None, ok, ok, None]
  }
  let first = @runsieve.prepare_rows(
    quality,
    mask_offset=0,
    length=raw.length(),
    mode=@runsieve.EmitNull,
  ).unwrap()
  // Review positions refer to the *first result*, not the original file.
  let second = @runsieve.prepare_rows(
    [ok, ok, ok, no, ok, None],
    mask_offset=0,
    length=first.output_length(),
    mode=@runsieve.EmitNull,
  ).unwrap()
  let both = first.compose(second).unwrap()
  let merged = both
    .apply(@runsieve.Column::from_rows(raw), data_offset=0)
    .unwrap()
  let a = first.index()
  let b = second.index()
  let combined = both.index()
  let lines = []
  for row in 0..<raw.length() {
    let file = if row < 3 { "A:\{101 + row}" } else { "B:\{5 + row - 3}" }
    let destination = match a.output_for(source_row=row).unwrap() {
      None => {
        assert_true(combined.output_for(source_row=row).unwrap() is None)
        "filtered"
      }
      Some(one) =>
        match b.output_for(source_row=one.output_row).unwrap() {
          None => {
            assert_true(combined.output_for(source_row=row).unwrap() is None)
            "reviewed out"
          }
          Some(two) => {
            let k = two.output_row
            let back = combined.source_for(output_row=k).unwrap()
            assert_true(back.source_row == row)
            assert_true(
              back.forced_null == (one.forced_null || two.forced_null),
            )
            let causes = []
            if raw[row] is None {
              causes.push("raw")
            }
            if one.forced_null {
              causes.push("quality")
            }
            if two.forced_null {
              causes.push("review")
            }
            let reason = if causes.is_empty() {
              "value"
            } else {
              causes.join("+")
            }
            "out=\{k} [\{reason}]"
          }
        }
    }
    lines.push("\{file} -> \{destination}")
  }
  (merged, lines)
}

///|
fn audit_demo() -> Unit raise {
  let (a, left) = audit(false)
  let (b, right) = audit(true)
  assert_true(
    a.ends == [1, 3, 4, 5] && a.values == [Some(21), None, Some(33), None],
  )
  assert_true(a.ends == b.ends && a.values == b.values)
  assert_true(
    left[1] == "A:102 -> out=1 [raw]" && left[3] == "B:5 -> out=2 [quality]",
  )
  assert_true(
    right[1] == "A:102 -> out=1 [quality]" && right[3] == "B:5 -> out=2 [raw]",
  )
  assert_true(
    left[2] == "A:103 -> filtered" && left[4] == "B:6 -> reviewed out",
  )
  assert_true(left[6] == "B:8 -> out=4 [raw+quality+review]")
  println("same column, different causes:")
  for i in 0..<left.length() {
    if left[i] == right[i] {
      println("both: " + left[i])
    } else {
      println("case 1: " + left[i])
      println("case 2: " + right[i])
    }
  }
}
