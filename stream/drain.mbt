///|
/// Transfer all output from the matched prefix since the previous drain.
/// Unlike finish, a backlog is allowed. Ends are relative to this batch.
/// The returned buffers now belong to the caller. Lifetime counts, pending
/// runs and the null policy are unchanged. finish sees only undrained rows.
pub fn ChunkedFilter::drain(self : ChunkedFilter) -> @runsieve.Column[Int32] {
  let ends = self.out_ends
  let values = self.out_vals
  self.out_ends = []
  self.out_vals = []
  self.drained = self.kept
  { ends, values, }
}
