///|
/// A hundred million logical samples, represented by four temperature runs.
/// This is a correctness example, not a latency or peak-memory benchmark.
fn main {
  let unit = 1000000
  let n = 100 * unit
  let signal : @runsieve.Column[Int32] = {
    ends: [30 * unit, 40 * unit, 75 * unit, n],
    values: [Some(21), Some(98), Some(21), Some(23)],
  }
  let quality : @runsieve.Column[Bool] = {
    ends: [30 * unit, 40 * unit, 70 * unit, 80 * unit, n],
    values: [Some(true), Some(false), Some(true), None, Some(true)],
  }
  // The label column has two calibration rows before the selected window.
  let label : @runsieve.Column[String] = {
    ends: [2, 2 + 30 * unit, 2 + 65 * unit, 2 + n],
    values: [Some("calibration"), Some("A"), None, Some("B")],
  }
  for mode in [@runsieve.Drop, @runsieve.EmitNull] {
    let plan = @runsieve.prepare_runs(quality, mask_offset=0, length=n, mode~).unwrap()
    let t = plan.apply(signal, data_offset=0).unwrap()
    let labels = plan.apply(label, data_offset=2).unwrap()
    let direct = @runsieve.select_runs(
      signal,
      quality,
      data_offset=0,
      mask_offset=0,
      length=n,
      mode~,
    ).unwrap()
    assert_true(t.ends == direct.ends && t.values == direct.values)
    let stream = @stream.ChunkedFilter::new(mode)
    // The producers deliver 25 / 50 / 25 and 40 / 60 million samples.
    stream.push_data({ ends: [25 * unit], values: [Some(21)], }).unwrap()
    stream
    .push_mask({
      ends: [30 * unit, 40 * unit],
      values: [Some(true), Some(false)],
    })
    .unwrap()
    assert_true(stream.output_length() == 25 * unit)
    assert_true(stream.finish() is Err(LengthMismatch))
    stream
    .push_data({
      ends: [5 * unit, 15 * unit, 50 * unit],
      values: [Some(21), Some(98), Some(21)],
    })
    .unwrap()
    stream
    .push_mask({
      ends: [30 * unit, 40 * unit, 60 * unit],
      values: [Some(true), None, Some(true)],
    })
    .unwrap()
    stream.push_data({ ends: [25 * unit], values: [Some(23)], }).unwrap()
    let stream_result = stream.finish().unwrap()
    assert_true(
      stream_result.ends == t.ends && stream_result.values == t.values,
    )
    let kept = plan.output_length()
    if mode == @runsieve.Drop {
      assert_true(kept == 80 * unit)
      assert_true(t.ends == [60 * unit, 80 * unit])
      assert_true(t.values == [Some(21), Some(23)])
      assert_true(labels.ends == [30 * unit, 55 * unit, 80 * unit])
      assert_true(labels.values == [Some("A"), None, Some("B")])
      println(
        "Drop: input=\{n}, kept=\{kept}, temperature_runs=\{t.ends.length()}, label_runs=\{labels.ends.length()}",
      )
    } else {
      assert_true(kept == 90 * unit)
      assert_true(t.ends == [60 * unit, 70 * unit, 90 * unit])
      assert_true(t.values == [Some(21), None, Some(23)])
      assert_true(
        labels.ends == [30 * unit, 55 * unit, 60 * unit, 70 * unit, 90 * unit],
      )
      assert_true(
        labels.values == [Some("A"), None, Some("B"), None, Some("B")],
      )
      println(
        "EmitNull: input=\{n}, kept=\{kept}, temperature_runs=\{t.ends.length()}, label_runs=\{labels.ends.length()}",
      )
    }
  }
}
