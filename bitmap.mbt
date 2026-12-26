///|
/// Compile packed Boolean values and an optional packed validity bitmap.
/// Both buffers use the same bit offset, least significant bit first.
/// A clear validity bit wins over any value bit stored underneath it.
/// Only the requested prefix through bit_offset + length must be present.
/// Unused bits in the first and last byte do not participate in selection.
pub fn prepare_bitmap(
  values : Bytes,
  validity~ : Bytes?,
  bit_offset~ : Int32,
  length~ : Int32,
  mode~ : NullMode,
) -> Result[SelectionPlan, InputError] {
  if bit_offset < 0 || length < 0 || length > 2147483647 - bit_offset {
    return Err(BadSlice)
  }
  // ceil(end / 8), without multiplying a buffer size or rounding past Int32.
  let end = bit_offset + length
  let required = if end == 0 { 0 } else { 1 + ((end - 1) >> 3) }
  if values.length() < required {
    return Err(BadMask)
  }
  if validity is Some(v) && v.length() < required {
    return Err(BadMask)
  }
  let spans = []
  let mut selected = 0
  let mut pos = 0
  let mut start = 0
  let mut copying = 0
  let mut forcing = 0
  while pos < length {
    let bit = bit_offset + pos
    let byte = bit >> 3
    let skip = bit & 7
    let width = (8 - skip).min(length - pos)
    let live = (1 << width) - 1
    let valid = match validity {
      Some(v) => (v[byte].to_int() >> skip) & live
      None => live
    }
    let copy = (values[byte].to_int() >> skip) & valid
    let force = if mode == EmitNull { live ^ valid } else { 0 }
    // Two disjoint bit-planes represent copy, forced-null and skip. Bit i
    // starts a span exactly when either plane differs from bit i-1.
    // Carry the last state across bytes, even on a non-aligned first byte.
    let copy_changes = copy ^ ((copy << 1) | copying)
    let force_changes = force ^ ((force << 1) | forcing)
    let mut changes = (copy_changes | force_changes) & live
    while changes != 0 {
      let shift = changes.ctz()
      let stop = pos + shift
      if copying != 0 || forcing != 0 {
        let flag = if forcing != 0 { None } else { Some(true) }
        selected += keep_span(spans, start, stop, flag, mode)
      }
      start = stop
      copying = (copy >> shift) & 1
      forcing = (force >> shift) & 1
      changes = changes & (changes - 1)
    }
    pos += width
  }
  if copying != 0 || forcing != 0 {
    let flag = if forcing != 0 { None } else { Some(true) }
    selected += keep_span(spans, start, length, flag, mode)
  }
  Ok({ length, selected, spans, })
}
