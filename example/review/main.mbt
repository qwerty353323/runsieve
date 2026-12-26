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
}
