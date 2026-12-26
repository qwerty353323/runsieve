///|
/// Immutable counters for diagnosing which producer should resume first.
#derive(Eq, Debug)
pub(all) struct Progress {
  data_rows : Int64
  mask_rows : Int64
  matched_rows : Int64
  pending_runs : Int32
}

///|
/// Cap how far either producer may lead in logical rows. A bound of zero
/// cannot accept even one unilateral row, so require a positive budget.
/// This is not a byte limit; output and peak queue capacity are separate.
pub fn ChunkedFilter::bounded(
  mode : @runsieve.NullMode,
  max_pending~ : Int32,
) -> Result[ChunkedFilter, ChunkError] {
  if max_pending <= 0 {
    return Err(BadLimit)
  }
  Ok(new_filter(mode, max_pending.to_int64()))
}

///|
/// Read alignment without finishing, copying output or exposing the queue.
pub fn ChunkedFilter::progress(self : ChunkedFilter) -> Progress {
  {
    data_rows: self.data_total,
    mask_rows: self.mask_total,
    matched_rows: self.data_total.min(self.mask_total),
    pending_runs: self.data.count + self.mask.count,
  }
}
