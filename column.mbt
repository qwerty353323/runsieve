///|
/// Extend a canonical prefix; callers guarantee a strictly increasing end.
fn[T : Eq] Column::append_until(
  self : Column[T],
  end : Int32,
  value : T?,
) -> Unit {
  let k = self.ends.length()
  if k > 0 && self.values[k - 1] == value {
    self.ends[k - 1] = end
  } else {
    self.ends.push(end)
    self.values.push(value)
  }
}

///|
/// Encode nullable rows using consecutive equality. The new arrays do not
/// alias the caller's buffer; contained objects are not deep-copied.
pub fn[T : Eq] Column::from_rows(rows : Array[T?]) -> Column[T] {
  let out : Column[T] = { ends: [], values: [], }
  for i, item in rows {
    out.append_until(i + 1, item)
  }
  out
}

///|
/// Extract a compressed slice with local exclusive ends. Check the entire
/// input even for a zero-width slice and merge touching equal source runs.
pub fn[T : Eq] Column::slice(
  self : Column[T],
  offset~ : Int32,
  length~ : Int32,
) -> Result[Column[T], InputError] {
  let n = extent(self)
  if n < 0 {
    return Err(BadValues)
  }
  if offset < 0 || length < 0 || offset > n || length > n - offset {
    return Err(BadSlice)
  }
  let out : Column[T] = { ends: [], values: [], }
  if length == 0 {
    return Ok(out)
  }
  for i, end in self.ends {
    if end > offset {
      let relative = (end - offset).min(length)
      out.append_until(relative, self.values[i])
      if relative == length {
        break
      }
    }
  }
  Ok(out)
}
