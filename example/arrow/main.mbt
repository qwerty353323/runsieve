///|
/// Host-side Arrow readers supply the physical children, not expanded rows.
/// Bitmaps cross the JS boundary separately as Uint8Array values. This small
/// example accepts Int32 REE data and plain Boolean masks only.
#derive(@json.FromJson)
struct Request {
  ends : Array[Int32]
  values : Array[Json]
  data_offset : Int32
  bit_offset : Int32
  length : Int32
  has_validity : Bool
  mode : String
}

///|
/// Demonstration adapter used by checks/arrow_ipc.py. The caller owns Arrow
/// schema validation and IPC; this function performs the compressed filter.
#export_name("select_bits")
pub fn select_bits(
  metadata : String,
  flags : Bytes,
  validity : Bytes,
) -> String {
  let obj = @json.parse(
    metadata,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    _ => return "{\"error\":\"BadJson\"}"
  }
  let input : Request = @json.from_json(obj) catch {
    _ => return "{\"error\":\"BadRequest\"}"
  }
  let mode = match input.mode {
    "Drop" => @runsieve.Drop
    "EmitNull" => @runsieve.EmitNull
    _ => return "{\"error\":\"BadMode\"}"
  }
  let plan = match
    @runsieve.prepare_bitmap(
      flags,
      validity=if input.has_validity { Some(validity) } else { None },
      bit_offset=input.bit_offset,
      length=input.length,
      mode~,
    ) {
    Err(@runsieve.BadMask) => return "{\"error\":\"BadMask\"}"
    Err(_) => return "{\"error\":\"BadSlice\"}"
    Ok(p) => p
  }
  // The wire format is a flat list of numbers/null. MoonBit Option's
  // generic JSON representation uses a container: map explicitly instead.
  let cells : Array[Int32?] = []
  for item in input.values {
    if item is Null {
      cells.push(None)
    } else {
      let value : Int32 = @json.from_json(item) catch {
        _ => return "{\"error\":\"BadValue\"}"
      }
      cells.push(Some(value))
    }
  }
  let data : @runsieve.Column[Int32] = { ends: input.ends, values: cells, }
  let out = match plan.apply(data, data_offset=input.data_offset) {
    Err(@runsieve.BadValues) => return "{\"error\":\"BadValues\"}"
    Err(_) => return "{\"error\":\"BadSlice\"}"
    Ok(c) => c
  }
  let values : Array[Json] = out.values.map(item => {
    match item {
      Some(n) => @json.to_json(n)
      None => @json.null
    }
  })
  let answer : Json = {
    "ends": @json.to_json(out.ends),
    "values": @json.to_json(values),
  }
  answer.stringify()
}
