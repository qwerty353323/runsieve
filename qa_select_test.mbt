///|
/// QA black-box tests for the public `select_runs` API.
/// Independent truth: decode short slices row by row, filter, recompress by
/// adjacent equal values. Never mirrors the two-cursor implementation.

///|
fn qa_encode_int(rows : Array[Int32?]) -> @runsieve.Column[Int32] {
  let ends : Array[Int32] = []
  let vals : Array[Int32?] = []
  for i, v in rows {
    if vals.length() > 0 && vals[vals.length() - 1] == v {
      ends[ends.length() - 1] = i + 1
    } else {
      ends.push(i + 1)
      vals.push(v)
    }
  }
  { ends, values: vals, }
}

///|
fn qa_encode_bool(rows : Array[Bool?]) -> @runsieve.Column[Bool] {
  let ends : Array[Int32] = []
  let vals : Array[Bool?] = []
  for i, v in rows {
    if vals.length() > 0 && vals[vals.length() - 1] == v {
      ends[ends.length() - 1] = i + 1
    } else {
      ends.push(i + 1)
      vals.push(v)
    }
  }
  { ends, values: vals, }
}

///|
fn qa_decode_int(
  c : @runsieve.Column[Int32],
  offset : Int32,
  length : Int32,
) -> Array[Int32?] {
  let rows : Array[Int32?] = []
  if length <= 0 {
    return rows
  }
  let stop = offset + length
  let mut start = 0
  for i, end in c.ends {
    if end <= offset {
      start = end
      continue
    }
    if start >= stop {
      break
    }
    let s = if start < offset { offset } else { start }
    let e = if end < stop { end } else { stop }
    if e > s {
      for _ in 0..<(e - s) {
        rows.push(c.values[i])
      }
    }
    start = end
  }
  rows
}

///|
fn qa_decode_bool(
  c : @runsieve.Column[Bool],
  offset : Int32,
  length : Int32,
) -> Array[Bool?] {
  let rows : Array[Bool?] = []
  if length <= 0 {
    return rows
  }
  let stop = offset + length
  let mut start = 0
  for i, end in c.ends {
    if end <= offset {
      start = end
      continue
    }
    if start >= stop {
      break
    }
    let s = if start < offset { offset } else { start }
    let e = if end < stop { end } else { stop }
    if e > s {
      for _ in 0..<(e - s) {
        rows.push(c.values[i])
      }
    }
    start = end
  }
  rows
}

///|
/// Row-wise oracle: true keeps data (including None); false skips; mask None
/// drops in Drop mode and emits None in EmitNull mode. Then RLE by value.
fn qa_truth_rows(
  data_rows : Array[Int32?],
  mask_rows : Array[Bool?],
  mode : @runsieve.NullMode,
) -> @runsieve.Column[Int32] {
  let ends : Array[Int32] = []
  let vals : Array[Int32?] = []
  let mut kept = 0
  for i, m in mask_rows {
    let take = m == Some(true) || (m == None && mode == @runsieve.EmitNull)
    if take {
      let value : Int32? = if m == None { None } else { data_rows[i] }
      kept += 1
      if vals.length() > 0 && vals[vals.length() - 1] == value {
        ends[ends.length() - 1] = kept
      } else {
        ends.push(kept)
        vals.push(value)
      }
    }
  }
  { ends, values: vals, }
}

///|
fn qa_truth(
  data : @runsieve.Column[Int32],
  mask : @runsieve.Column[Bool],
  data_offset : Int32,
  mask_offset : Int32,
  length : Int32,
  mode : @runsieve.NullMode,
) -> @runsieve.Column[Int32] {
  qa_truth_rows(
    qa_decode_int(data, data_offset, length),
    qa_decode_bool(mask, mask_offset, length),
    mode,
  )
}

///|
fn qa_require(cond : Bool, msg : String) -> Unit raise {
  if !cond {
    fail(msg)
  }
}

///|
fn qa_mode_name(mode : @runsieve.NullMode) -> String {
  if mode == @runsieve.Drop {
    "Drop"
  } else {
    "EmitNull"
  }
}

///|
fn qa_error_name(e : @runsieve.InputError) -> String {
  match e {
    @runsieve.BadValues => "BadValues"
    @runsieve.BadMask => "BadMask"
    @runsieve.BadSlice => "BadSlice"
  }
}

///|
fn qa_check_invariants(
  out : @runsieve.Column[Int32],
  kept : Int32,
  context : String,
) -> Unit raise {
  qa_require(
    out.ends.length() == out.values.length(),
    context + " lengths differ",
  )
  if out.ends.is_empty() {
    qa_require(
      out.values.is_empty(),
      context + " nonempty values on empty ends",
    )
    qa_require(kept == 0, context + " empty output but kept > 0")
    return
  }
  let mut prev = 0
  for i, end in out.ends {
    qa_require(end > prev, context + " ends not strictly increasing")
    prev = end
    if i > 0 {
      qa_require(
        out.values[i] != out.values[i - 1],
        context + " adjacent equal values not coalesced",
      )
    }
  }
  qa_require(prev == kept, context + " last end != kept rows")
}

///|
fn qa_call_checked(
  data : @runsieve.Column[Int32],
  mask : @runsieve.Column[Bool],
  data_offset : Int32,
  mask_offset : Int32,
  length : Int32,
  mode : @runsieve.NullMode,
) -> Result[@runsieve.Column[Int32], @runsieve.InputError] raise {
  let de = data.ends.copy()
  let dv = data.values.copy()
  let me = mask.ends.copy()
  let mv = mask.values.copy()
  let r = @runsieve.select_runs(
    data,
    mask,
    data_offset~,
    mask_offset~,
    length~,
    mode~,
  )
  qa_require(data.ends == de && data.values == dv, "data mutated by call")
  qa_require(mask.ends == me && mask.values == mv, "mask mutated by call")
  r
}

///|
fn qa_assert_ok(
  data : @runsieve.Column[Int32],
  mask : @runsieve.Column[Bool],
  data_offset : Int32,
  mask_offset : Int32,
  length : Int32,
  mode : @runsieve.NullMode,
  context : String,
) -> @runsieve.Column[Int32] raise {
  let result = qa_call_checked(
    data, mask, data_offset, mask_offset, length, mode,
  )
  match result {
    Err(_) => fail(context + " unexpectedly returned Err")
    Ok(out) => {
      let truth = qa_truth(data, mask, data_offset, mask_offset, length, mode)
      qa_require(out.ends == truth.ends, context + " ends mismatch")
      qa_require(out.values == truth.values, context + " values mismatch")
      let kept = if truth.ends.is_empty() {
        0
      } else {
        truth.ends[truth.ends.length() - 1]
      }
      qa_check_invariants(out, kept, context)
      out
    }
  }
}

///|
fn qa_assert_err(
  data : @runsieve.Column[Int32],
  mask : @runsieve.Column[Bool],
  data_offset : Int32,
  mask_offset : Int32,
  length : Int32,
  mode : @runsieve.NullMode,
  expected : String,
  context : String,
) -> Unit raise {
  match qa_call_checked(data, mask, data_offset, mask_offset, length, mode) {
    Ok(_) => fail(context + " expected Err but got Ok")
    Err(e) =>
      qa_require(qa_error_name(e) == expected, context + " wrong error code")
  }
}

///|
struct QaRng {
  mut state : Int32
}

///|
fn QaRng::new(seed : Int32) -> QaRng {
  { state: seed % 1000003, }
}

///|
fn QaRng::next(self : QaRng) -> Int32 {
  self.state = (self.state * 53 + 12345) % 1000003
  self.state
}

///|
fn QaRng::below(self : QaRng, n : Int32) -> Int32 {
  if n <= 1 {
    0
  } else {
    self.next() % n
  }
}

///|
fn qa_random_data_rows(rng : QaRng, n : Int32) -> Array[Int32?] {
  let rows : Array[Int32?] = []
  for _ in 0..<n {
    rows.push(
      match rng.below(8) {
        0 => None
        1 => Some(-2147483647 - 1)
        2 => Some(-1)
        3 => Some(0)
        4 => Some(1)
        5 => Some(2147483647)
        6 => Some(1)
        _ => Some(7)
      },
    )
  }
  rows
}

///|
fn qa_random_mask_rows(rng : QaRng, n : Int32) -> Array[Bool?] {
  let rows : Array[Bool?] = []
  for _ in 0..<n {
    rows.push(
      match rng.below(6) {
        0 => None
        1 => Some(false)
        2 => Some(true)
        3 => Some(false)
        4 => Some(true)
        _ => Some(true)
      },
    )
  }
  rows
}

///|
fn qa_merge_outputs(
  left : @runsieve.Column[Int32],
  right : @runsieve.Column[Int32],
) -> @runsieve.Column[Int32] {
  if left.ends.is_empty() {
    return { ends: right.ends.copy(), values: right.values.copy(), }
  }
  if right.ends.is_empty() {
    return { ends: left.ends.copy(), values: left.values.copy(), }
  }
  let ends = left.ends.copy()
  let vals = left.values.copy()
  let base = ends[ends.length() - 1]
  if vals[vals.length() - 1] == right.values[0] {
    ends[ends.length() - 1] = base + right.ends[0]
    for i in 1..<right.ends.length() {
      ends.push(base + right.ends[i])
      vals.push(right.values[i])
    }
  } else {
    for i in 0..<right.ends.length() {
      ends.push(base + right.ends[i])
      vals.push(right.values[i])
    }
  }
  { ends, values: vals, }
}

///|
/// Expand every run into single-row runs with the same repeated value.
fn qa_split_int_runs(c : @runsieve.Column[Int32]) -> @runsieve.Column[Int32] {
  let ends : Array[Int32] = []
  let vals : Array[Int32?] = []
  let mut prev = 0
  for i, end in c.ends {
    for row in prev..<end {
      ends.push(row + 1)
      vals.push(c.values[i])
    }
    prev = end
  }
  { ends, values: vals, }
}

///|
fn qa_split_bool_runs(c : @runsieve.Column[Bool]) -> @runsieve.Column[Bool] {
  let ends : Array[Int32] = []
  let vals : Array[Bool?] = []
  let mut prev = 0
  for i, end in c.ends {
    for row in prev..<end {
      ends.push(row + 1)
      vals.push(c.values[i])
    }
    prev = end
  }
  { ends, values: vals, }
}

///|
test "qa exhaustive length 0..4 over {None,0,1} x {None,false,true} both modes" {
  let mut total = 0
  let mut drop_count = 0
  let mut emit_count = 0
  let modes = [@runsieve.Drop, @runsieve.EmitNull]
  for len in 0..<5 {
    let mut pow = 1
    for _ in 0..<len {
      pow *= 3
    }
    for dcode in 0..<pow {
      let data_rows : Array[Int32?] = []
      let mut t = dcode
      for _ in 0..<len {
        let digit = t % 3
        t /= 3
        data_rows.push(
          match digit {
            0 => None
            1 => Some(0)
            _ => Some(1)
          },
        )
      }
      let data = qa_encode_int(data_rows)
      for mcode in 0..<pow {
        let mask_rows : Array[Bool?] = []
        let mut u = mcode
        for _ in 0..<len {
          let digit = u % 3
          u /= 3
          mask_rows.push(
            match digit {
              0 => None
              1 => Some(false)
              _ => Some(true)
            },
          )
        }
        let mask = qa_encode_bool(mask_rows)
        for mode in modes {
          let context = "exhaustive len=\{len} d=\{dcode} m=\{mcode} mode=\{qa_mode_name(mode)}"
          ignore(qa_assert_ok(data, mask, 0, 0, len.to_int(), mode, context))
          total += 1
          if mode == @runsieve.Drop {
            drop_count += 1
          } else {
            emit_count += 1
          }
        }
      }
    }
  }
  assert_eq(total, 14762)
  assert_eq(drop_count, 7381)
  assert_eq(emit_count, 7381)
}

///|
test "qa 2000 fixed-seed random slice pairs with offsets and both modes" {
  let seed = 20261224
  let rng = QaRng::new(seed)
  let mut cases = 0
  let mut comparisons = 0
  for case_id in 0..<2000 {
    let len = rng.below(65)
    let data_offset = rng.below(9)
    let mask_offset = rng.below(9)
    let data_len = data_offset + len + rng.below(7)
    let mask_len = mask_offset + len + rng.below(7)
    let data_rows = qa_random_data_rows(rng, data_len)
    let mask_rows = qa_random_mask_rows(rng, mask_len)
    let data = qa_encode_int(data_rows)
    let mask = qa_encode_bool(mask_rows)
    for mode in [@runsieve.Drop, @runsieve.EmitNull] {
      let context = "seed=\{seed} case=\{case_id} len=\{len} doff=\{data_offset} moff=\{mask_offset} mode=\{qa_mode_name(mode)}"
      ignore(
        qa_assert_ok(
          data,
          mask,
          data_offset.to_int(),
          mask_offset.to_int(),
          len.to_int(),
          mode,
          context,
        ),
      )
      comparisons += 1
    }
    cases += 1
  }
  assert_eq(cases, 2000)
  assert_eq(comparisons, 4000)
}

///|
test "qa explicit boundaries: mid-run offsets, aligned switches, nulls, coalescing, extremes" {
  let both_modes = [@runsieve.Drop, @runsieve.EmitNull]
  // Starts inside a run, ends inside a run, both columns switch together.
  let data : @runsieve.Column[Int32] = {
    ends: [2, 5, 6, 9],
    values: [Some(4), Some(-7), Some(0), Some(2147483647)],
  }
  let mask : @runsieve.Column[Bool] = {
    ends: [1, 3, 6, 8, 9],
    values: [Some(false), Some(true), None, Some(true), Some(false)],
  }
  for mode in both_modes {
    ignore(
      qa_assert_ok(
        data,
        mask,
        1,
        2,
        5,
        mode,
        "mid-run offsets mode=\{qa_mode_name(mode)}",
      ),
    )
    ignore(
      qa_assert_ok(
        data,
        mask,
        0,
        0,
        9,
        mode,
        "full aligned mode=\{qa_mode_name(mode)}",
      ),
    )
  }
  // All false / all null / all true.
  let all_rows = qa_encode_int([Some(1), None, Some(2), Some(2)])
  let all_false = qa_encode_bool([
    Some(false),
    Some(false),
    Some(false),
    Some(false),
  ])
  let all_none = qa_encode_bool([None, None, None, None])
  let all_true = qa_encode_bool([Some(true), Some(true), Some(true), Some(true)])
  for mode in both_modes {
    let empty = qa_assert_ok(all_rows, all_false, 0, 0, 4, mode, "all false")
    assert_true(empty.ends.is_empty() && empty.values.is_empty())
    let from_none = qa_assert_ok(
      all_rows, all_none, 0, 0, 4, mode, "all null mask",
    )
    if mode == @runsieve.Drop {
      assert_true(from_none.ends.is_empty() && from_none.values.is_empty())
    } else {
      assert_true(from_none.ends == [4] && from_none.values == [None])
    }
    let kept = qa_assert_ok(all_rows, all_true, 0, 0, 4, mode, "all true")
    assert_true(
      kept.ends == [1, 2, 4] && kept.values == [Some(1), None, Some(2)],
    )
  }
  // Filtering the middle run merges equal values across skipped runs.
  let d_merge = qa_encode_int([Some(1), Some(2), Some(1)])
  let m_skip = qa_encode_bool([Some(true), Some(false), Some(true)])
  let merged = qa_assert_ok(
    d_merge,
    m_skip,
    0,
    0,
    3,
    @runsieve.Drop,
    "merge middle",
  )
  assert_true(merged.ends == [2] && merged.values == [Some(1)])
  // Mask null emits None in EmitNull; skipping the false row lets equal values merge.
  let d_none = qa_encode_int([Some(1), Some(9), Some(8), Some(1)])
  let m_none_mid = qa_encode_bool([Some(true), None, Some(false), Some(true)])
  let drop_none = qa_assert_ok(
    d_none,
    m_none_mid,
    0,
    0,
    4,
    @runsieve.Drop,
    "null mask drop",
  )
  assert_true(drop_none.ends == [2] && drop_none.values == [Some(1)])
  let emit_none = qa_assert_ok(
    d_none,
    m_none_mid,
    0,
    0,
    4,
    @runsieve.EmitNull,
    "null mask emit",
  )
  assert_true(
    emit_none.ends == [1, 2, 3] && emit_none.values == [Some(1), None, Some(1)],
  )
  // Data null is kept as None when mask is true.
  let d_only_none = qa_encode_int([None, None])
  let m_true2 = qa_encode_bool([Some(true), Some(true)])
  let null_data = qa_assert_ok(
    d_only_none,
    m_true2,
    0,
    0,
    2,
    @runsieve.Drop,
    "data null kept",
  )
  assert_true(null_data.ends == [2] && null_data.values == [None])
  // Input columns with adjacent equal runs must behave like their merged form.
  let dup_runs : @runsieve.Column[Int32] = {
    ends: [1, 2, 3],
    values: [
      Some(-2147483647 - 1),
      Some(-2147483647 - 1),
      Some(-2147483647 - 1),
    ],
  }
  let dup_mask : @runsieve.Column[Bool] = {
    ends: [1, 2, 3],
    values: [Some(true), Some(true), Some(false)],
  }
  for mode in both_modes {
    let out = qa_assert_ok(
      dup_runs, dup_mask, 0, 0, 3, mode, "duplicate value runs",
    )
    assert_true(out.ends == [2] && out.values == [Some(-2147483647 - 1)])
  }
  // Window ending exactly at a run end and a zero-length window.
  let zero = qa_assert_ok(data, mask, 3, 4, 0, @runsieve.Drop, "zero window")
  assert_true(zero.ends.is_empty() && zero.values.is_empty())
}

///|
test "qa error cases, priority BadValues -> BadMask -> BadSlice, Int32 max safety" {
  let ok_data : @runsieve.Column[Int32] = { ends: [2], values: [Some(1)], }
  let ok_mask : @runsieve.Column[Bool] = { ends: [2], values: [Some(true)], }
  let bad_data_mismatch : @runsieve.Column[Int32] = { ends: [1], values: [], }
  let bad_data_zero : @runsieve.Column[Int32] = {
    ends: [0],
    values: [Some(1)],
  }
  let bad_data_neg : @runsieve.Column[Int32] = {
    ends: [-1],
    values: [Some(1)],
  }
  let bad_data_dup : @runsieve.Column[Int32] = {
    ends: [1, 1],
    values: [Some(1), Some(2)],
  }
  let bad_data_desc : @runsieve.Column[Int32] = {
    ends: [2, 1],
    values: [Some(1), Some(2)],
  }
  let bad_mask_mismatch : @runsieve.Column[Bool] = { ends: [1], values: [], }
  let bad_mask_zero : @runsieve.Column[Bool] = { ends: [0], values: [None], }
  let bad_mask_neg : @runsieve.Column[Bool] = { ends: [-2], values: [None], }
  let bad_mask_dup : @runsieve.Column[Bool] = {
    ends: [1, 1],
    values: [None, None],
  }
  let bad_mask_desc : @runsieve.Column[Bool] = {
    ends: [2, 1],
    values: [None, None],
  }
  // Each malformed column is rejected even for a zero-length slice.
  for
    bad in [
      bad_data_mismatch, bad_data_zero, bad_data_neg, bad_data_dup, bad_data_desc,
    ] {
    qa_assert_err(
      bad,
      ok_mask,
      0,
      0,
      0,
      @runsieve.Drop,
      "BadValues",
      "bad data",
    )
  }
  for
    bad in [
      bad_mask_mismatch, bad_mask_zero, bad_mask_neg, bad_mask_dup, bad_mask_desc,
    ] {
    qa_assert_err(ok_data, bad, 0, 0, 0, @runsieve.Drop, "BadMask", "bad mask")
  }
  // Negative offsets/lengths and out-of-range windows.
  for mode in [@runsieve.Drop, @runsieve.EmitNull] {
    qa_assert_err(
      ok_data, ok_mask, -1, 0, 1, mode, "BadSlice", "neg data offset",
    )
    qa_assert_err(
      ok_data, ok_mask, 0, -1, 1, mode, "BadSlice", "neg mask offset",
    )
    qa_assert_err(ok_data, ok_mask, 0, 0, -1, mode, "BadSlice", "neg length")
    qa_assert_err(
      ok_data, ok_mask, 3, 0, 0, mode, "BadSlice", "data offset > extent",
    )
    qa_assert_err(
      ok_data, ok_mask, 0, 3, 0, mode, "BadSlice", "mask offset > extent",
    )
    qa_assert_err(
      ok_data, ok_mask, 0, 0, 3, mode, "BadSlice", "length > extents",
    )
    qa_assert_err(
      ok_data, ok_mask, 1, 0, 2, mode, "BadSlice", "length > data remainder",
    )
    qa_assert_err(
      ok_data, ok_mask, 0, 1, 2, mode, "BadSlice", "length > mask remainder",
    )
  }
  // Priority observations.
  qa_assert_err(
    bad_data_mismatch,
    bad_mask_mismatch,
    -1,
    0,
    5,
    @runsieve.Drop,
    "BadValues",
    "priority data first",
  )
  qa_assert_err(
    ok_data,
    bad_mask_mismatch,
    -1,
    0,
    5,
    @runsieve.Drop,
    "BadMask",
    "priority mask second",
  )
  qa_assert_err(
    ok_data,
    ok_mask,
    -1,
    0,
    5,
    @runsieve.Drop,
    "BadSlice",
    "priority slice third",
  )
  // Int32 max: overflow-prone offsets/lengths must return BadSlice, not wrap/panic.
  let max = 2147483647
  let big_data : @runsieve.Column[Int32] = { ends: [max], values: [Some(7)], }
  let big_mask : @runsieve.Column[Bool] = { ends: [max], values: [Some(true)], }
  qa_assert_err(
    big_data,
    big_mask,
    1,
    0,
    max,
    @runsieve.Drop,
    "BadSlice",
    "max offset+len overflow",
  )
  qa_assert_err(
    big_data,
    big_mask,
    0,
    1,
    max,
    @runsieve.EmitNull,
    "BadSlice",
    "max mask overflow",
  )
  qa_assert_err(
    big_data,
    big_mask,
    max,
    max,
    1,
    @runsieve.Drop,
    "BadSlice",
    "max offset + 1",
  )
  // Correct zero slice at max extent is Ok and empty.
  let zero = qa_assert_ok(
    big_data,
    big_mask,
    max,
    max,
    0,
    @runsieve.Drop,
    "zero at max",
  )
  assert_true(zero.ends.is_empty() && zero.values.is_empty())
}

///|
test "qa adjacent window splits merge to full window and splitting equal runs is invariant" {
  let seed = 20261224
  let rng = QaRng::new(seed)
  let mut split_checks = 0
  let mut run_split_checks = 0
  for case_id in 0..<500 {
    let len = rng.below(65)
    let data_offset = rng.below(8)
    let mask_offset = rng.below(8)
    let data_rows = qa_random_data_rows(rng, data_offset + len + rng.below(5))
    let mask_rows = qa_random_mask_rows(rng, mask_offset + len + rng.below(5))
    let data = qa_encode_int(data_rows)
    let mask = qa_encode_bool(mask_rows)
    let cut = rng.below(len + 1)
    for mode in [@runsieve.Drop, @runsieve.EmitNull] {
      let context = "seed=\{seed} case=\{case_id} len=\{len} cut=\{cut} mode=\{qa_mode_name(mode)}"
      let full = qa_assert_ok(
        data,
        mask,
        data_offset.to_int(),
        mask_offset.to_int(),
        len.to_int(),
        mode,
        context + " full",
      )
      let left = qa_assert_ok(
        data,
        mask,
        data_offset.to_int(),
        mask_offset.to_int(),
        cut.to_int(),
        mode,
        context + " left",
      )
      let right = qa_assert_ok(
        data,
        mask,
        (data_offset + cut).to_int(),
        (mask_offset + cut).to_int(),
        (len - cut).to_int(),
        mode,
        context + " right",
      )
      let merged = qa_merge_outputs(left, right)
      qa_require(merged.ends == full.ends, context + " split ends mismatch")
      qa_require(
        merged.values == full.values,
        context + " split values mismatch",
      )
      split_checks += 1
    }
    if case_id < 300 {
      let split_data = qa_split_int_runs(data)
      let split_mask = qa_split_bool_runs(mask)
      for mode in [@runsieve.Drop, @runsieve.EmitNull] {
        let context = "seed=\{seed} case=\{case_id} split-runs mode=\{qa_mode_name(mode)}"
        let original = qa_assert_ok(
          data,
          mask,
          data_offset.to_int(),
          mask_offset.to_int(),
          len.to_int(),
          mode,
          context + " original",
        )
        let split_out = qa_assert_ok(
          split_data,
          split_mask,
          data_offset.to_int(),
          mask_offset.to_int(),
          len.to_int(),
          mode,
          context + " split",
        )
        qa_require(original.ends == split_out.ends, context + " ends mismatch")
        qa_require(
          original.values == split_out.values,
          context + " values mismatch",
        )
        run_split_checks += 1
      }
    }
  }
  assert_eq(split_checks, 1000)
  assert_eq(run_split_checks, 600)
}

///|
test "qa empty output has two empty arrays and inputs survive success and failure" {
  let data = qa_encode_int([Some(1), Some(2)])
  let mask = qa_encode_bool([Some(false), Some(false)])
  let out = qa_assert_ok(data, mask, 0, 0, 2, @runsieve.Drop, "empty output")
  assert_true(out.ends.is_empty() && out.values.is_empty())
  let bad : @runsieve.Column[Int32] = { ends: [0], values: [Some(1)], }
  let de = data.ends.copy()
  let dv = data.values.copy()
  match qa_call_checked(bad, mask, 0, 0, 2, @runsieve.Drop) {
    Ok(_) => fail("bad data must fail")
    Err(e) => assert_true(qa_error_name(e) == "BadValues")
  }
  assert_true(data.ends == de && data.values == dv)
}
