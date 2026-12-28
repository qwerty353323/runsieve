///|
#derive(Eq)
pub(all) enum NullMode {
  Drop
  EmitNull
}

///|
#derive(Eq)
pub enum InputError {
  BadValues
  BadMask
  BadSlice
}

///|
/// Each exclusive end is measured from the original column's row zero.
pub(all) struct Column[T] {
  ends : Array[Int32]
  values : Array[T?]
}

///|
fn[T] extent(c : Column[T]) -> Int32 {
  if c.ends.length() != c.values.length() {
    return -1
  }
  let mut last = 0
  for end in c.ends {
    if end <= last {
      return -1
    }
    last = end
  }
  last
}

///|
/// Filter equal-length slices without decoding either input to rows.
/// Null data selected by true is preserved in both modes.
pub fn select_runs(
  data : Column[Int32],
  mask : Column[Bool],
  data_offset~ : Int32,
  mask_offset~ : Int32,
  length~ : Int32,
  mode~ : NullMode,
) -> Result[Column[Int32], InputError] {
  data.filter(mask, data_offset~, mask_offset~, length~, mode~)
}

///|
/// Filter a window of any equality-comparable column by scanning both run
/// streams directly. Adjacent equal outputs coalesce even across removed rows.
/// As in select_runs, both entire inputs are checked before slicing.
pub fn[T : Eq] Column::filter(
  self : Column[T],
  mask : Column[Bool],
  data_offset~ : Int32,
  mask_offset~ : Int32,
  length~ : Int32,
  mode~ : NullMode,
) -> Result[Column[T], InputError] {
  let n = extent(self)
  let m = extent(mask)
  if n < 0 {
    return Err(BadValues)
  }
  if m < 0 {
    return Err(BadMask)
  }
  if length < 0 ||
    data_offset < 0 ||
    mask_offset < 0 ||
    data_offset > n ||
    mask_offset > m ||
    length > n - data_offset ||
    length > m - mask_offset {
    return Err(BadSlice)
  }
  let out : Column[T] = { ends: [], values: [], }
  let mut i = 0
  let mut j = 0
  let mut done = 0
  let mut kept = 0
  if length == 0 {
    return Ok(out)
  }
  while mask.ends[j] <= mask_offset {
    j += 1
  }
  while done < length {
    let flag = mask.values[j]
    let mut stop = (mask.ends[j] - mask_offset).min(length)
    j += 1
    if flag is Some(true) {
      // A physical split of a true mask must not split a data run.
      // Otherwise non-reflexive values (e.g. NaN) expose a different
      // sequence of ends than prepare_runs(...).apply(...).
      while stop < length && mask.values[j] is Some(true) {
        stop = (mask.ends[j] - mask_offset).min(length)
        j += 1
      }
      let mut at = data_offset + done
      let until = data_offset + stop
      while at < until {
        while self.ends[i] <= at {
          i += 1
        }
        let next = self.ends[i].min(until)
        kept += next - at
        out.append_until(kept, self.values[i])
        at = next
      }
    } else if flag is None && mode == EmitNull {
      kept += stop - done
      out.append_until(kept, None)
    }
    done = stop
  }
  Ok(out)
}

///|
/// A reusable selection over one logical window. Offsets in the plan are
/// relative to that window, not to the array that supplied the mask.
/// Each span stores [start, end) and whether to emit null instead of reading.
struct SelectionPlan {
  length : Int32
  selected : Int32
  spans : Array[(Int32, Int32, Bool)]
}

///|
fn keep_span(
  spans : Array[(Int32, Int32, Bool)],
  start : Int32,
  stop : Int32,
  flag : Bool?,
  mode : NullMode,
) -> Int32 {
  if flag == Some(false) || (flag == None && mode == Drop) {
    return 0
  }
  let fill = flag == None
  let k = spans.length()
  if k > 0 {
    let (lo, hi, previous) = spans[k - 1]
    if hi == start && previous == fill {
      spans[k - 1] = (lo, stop, fill)
      return stop - start
    }
  }
  spans.push((start, stop, fill))
  stop - start
}

///|
/// Compile a nullable, run-end encoded mask once. The plan owns its spans
/// and does not retain references to either input array.
pub fn prepare_runs(
  mask : Column[Bool],
  mask_offset~ : Int32,
  length~ : Int32,
  mode~ : NullMode,
) -> Result[SelectionPlan, InputError] {
  let n = extent(mask)
  if n < 0 {
    return Err(BadMask)
  }
  if mask_offset < 0 ||
    length < 0 ||
    mask_offset > n ||
    length > n - mask_offset {
    return Err(BadSlice)
  }
  let spans = []
  let mut done = 0
  let mut selected = 0
  for i, end in mask.ends {
    if done == length {
      break
    }
    if end > mask_offset {
      let stop = (end - mask_offset).min(length)
      selected += keep_span(spans, done, stop, mask.values[i], mode)
      done = stop
    }
  }
  Ok({ length, selected, spans, })
}

///|
/// Compile a row-wise mask directly, without building a temporary Column.
/// Only the requested window is scanned.
pub fn prepare_rows(
  mask : Array[Bool?],
  mask_offset~ : Int32,
  length~ : Int32,
  mode~ : NullMode,
) -> Result[SelectionPlan, InputError] {
  let n = mask.length()
  if mask_offset < 0 ||
    length < 0 ||
    mask_offset > n ||
    length > n - mask_offset {
    return Err(BadSlice)
  }
  let spans = []
  let mut selected = 0
  let mut i = 0
  while i < length {
    let flag = mask[mask_offset + i]
    let mut j = i + 1
    while j < length && mask[mask_offset + j] == flag {
      j += 1
    }
    selected += keep_span(spans, i, j, flag, mode)
    i = j
  }
  Ok({ length, selected, spans, })
}

///|
/// Number of logical rows returned by a successful application.
pub fn SelectionPlan::output_length(self : SelectionPlan) -> Int32 {
  self.selected
}

///|
/// Apply one frozen selection to an independently offset data column.
/// Validate the whole column and window even when no rows are selected.
pub fn[T : Eq] SelectionPlan::apply(
  self : SelectionPlan,
  data : Column[T],
  data_offset~ : Int32,
) -> Result[Column[T], InputError] {
  let n = extent(data)
  if n < 0 {
    return Err(BadValues)
  }
  if data_offset < 0 || data_offset > n || self.length > n - data_offset {
    return Err(BadSlice)
  }
  let out : Column[T] = { ends: [], values: [], }
  let mut i = 0
  let mut kept = 0
  for span in self.spans {
    let (lo, hi, fill) = span
    let mut p = data_offset + lo
    let end = data_offset + hi
    while p < end {
      if !fill {
        while data.ends[i] <= p {
          i += 1
        }
      }
      let stop = if fill { end } else { data.ends[i].min(end) }
      let value = if fill { None } else { data.values[i] }
      kept += stop - p
      out.append_until(kept, value)
      p = stop
    }
  }
  Ok(out)
}
