///|
// For one source row, there are 1 + 2 + 4 ways to drop at a stage,
// plus 8 ways to survive. The low bits describe the forces before exit.
// Decode the history directly, without composing any plans in the oracle.
fn decode_history(
  code : Int32,
  flags : Array[Array[Bool?]],
) -> (Int32?, Int32?) {
  let (stop, bits) = if code == 0 {
    (0, 0)
  } else if code < 3 {
    (1, code - 1)
  } else if code < 7 {
    (2, code - 3)
  } else {
    (3, code - 7)
  }
  for j in 0..<stop {
    flags[j].push(if (bits & (1 << j)) == 0 { Some(true) } else { None })
  }
  if stop < 3 {
    flags[stop].push(Some(false))
  }
  let first = if (bits & 1) != 0 {
    Some(1)
  } else if (bits & 2) != 0 {
    Some(2)
  } else if (bits & 4) != 0 {
    Some(3)
  } else {
    None
  }
  (first, if stop < 3 { Some(stop + 1) } else { None })
}

///|
test "all 3616 histories up to three rows: both parenthesizations and both coordinates" {
  let mut count = 0
  let mut limit = 1
  for n in 0..<=3 {
    for code in 0..<limit {
      count += 1
      let flags = [[], [], []]
      let expected : Array[@runsieve.AuditSpan] = []
      let mut rest = code
      let mut kept = 0
      for i in 0..<n {
        let (first, drop) = decode_history(rest % 15, flags)
        rest = rest / 15
        let out = if drop is None { Some(kept) } else { None }
        expected.push({
          source_start: i,
          output_start: out,
          length: 1,
          first_forced_stage: first,
          dropped_stage: drop,
        })
        if drop is None {
          kept += 1
        }
      }
      let plans = flags.map(event_plan)
      let a = plans[0].audit()
      let b = plans[1].audit()
      let c = plans[2].audit()
      let reference = plans[0]
        .compose(plans[1])
        .unwrap()
        .compose(plans[2])
        .unwrap()
      for
        t in [
          a.compose(b).unwrap().compose(c).unwrap(),
          a.compose(b.compose(c).unwrap()).unwrap(),
          @runsieve.audit_pipeline(plans).unwrap(),
        ] {
        assert_true(
          t.plan().trace(output_offset=0, length=kept) ==
          reference.trace(output_offset=0, length=kept),
        )
        let summary = t.summary()
        assert_true(
          summary.stage_count == 3 &&
          summary.input_rows == n &&
          summary.output_rows == kept,
        )
        for row in expected {
          assert_true(t.source_at(source_row=row.source_start) == Ok(row))
          assert_true(
            t.source_page(source_offset=row.source_start, length=1) == Ok([row]),
          )
          if row.output_start is Some(o) {
            assert_true(t.output_at(output_row=o) == Ok(row))
            assert_true(t.output_page(output_offset=o, length=1) == Ok([row]))
          }
        }
        let impacts : Array[@runsieve.StageImpact] = []
        for j in 1..<=3 {
          let forced = expected.filter(r => r.first_forced_stage == Some(j))
          let dropped = expected.filter(r => r.dropped_stage == Some(j))
          if forced.is_empty() && dropped.is_empty() {
            continue
          }
          impacts.push({
            stage: j,
            dropped: dropped.length(),
            first_forced: forced.length(),
            forced_survivors: forced
            .filter(r => r.dropped_stage is None)
            .length(),
            dropped_after_force: dropped
            .filter(r => r.first_forced_stage is Some(_))
            .length(),
          })
        }
        assert_true(summary.impacts == impacts)
      }
    }
    limit *= 15
  }
  assert_true(count == 3616)
}
