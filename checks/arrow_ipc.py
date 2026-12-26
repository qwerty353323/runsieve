"""Optional Arrow IPC example. Python 3.10+, PyArrow 27, Node 24, MoonBit.

No arguments: build the JS adapter, run synthetic IPC round trips and compare
with an independent decoded PyArrow oracle. Or, for a small local stream:
  python checks/arrow_ipc.py --input in.arrows --output out.arrows --mode EmitNull
The IPC schema is deliberately narrow. See GUIDE.md. No installation or network.
"""
import argparse
import base64
import json
from itertools import groupby
from pathlib import Path
from random import Random
import subprocess

import pyarrow as pa
import pyarrow.compute as pc

ROOT = Path(__file__).resolve().parents[1]
MODES = {"Drop": "drop", "EmitNull": "emit_null"}
MAX_ROWS = 1_000_000
MAX_BATCHES = 256
# Fixed host code. Input is data over stdin, never part of a command or script.
HOST = """
import {readFileSync} from 'node:fs';
import {select_bits} from './_build/js/release/build/example/arrow/arrow.js';
for (const request of JSON.parse(readFileSync(0, 'utf8'))) {
  const {meta, bits, validity} = request;
  const out = select_bits(JSON.stringify(meta),
    Buffer.from(bits, 'base64'), Buffer.from(validity, 'base64'));
  console.log(out);
}
"""


def build():
    subprocess.run(["moon", "build", "example/arrow", "--target", "js",
                    "--release", "--deny-warn"], cwd=ROOT, check=True)


def b64(buf):
    return base64.b64encode(b"" if buf is None else buf).decode("ascii")


def check_schema(schema):
    if schema.names != ["signal", "quality"]:
        raise ValueError("expected two fields named signal, quality (in this order)")
    t = schema.field(0).type
    if not (pa.types.is_run_end_encoded(t) and t.value_type == pa.int32()
            and t.run_end_type in (pa.int16(), pa.int32())
            and schema.field(1).type == pa.bool_()):
        raise ValueError("expected REE<int16|int32, int32> and bool")


def request(batch, mode):
    check_schema(batch.schema)
    batch.validate(full=True)
    data, mask = batch.columns
    if mode not in MODES:
        raise ValueError("unknown mode")
    if max(data.offset, mask.offset) + len(mask) > MAX_ROWS:
        raise ValueError("window exceeds example size limit")
    if len(data.run_ends) > MAX_ROWS:
        raise ValueError("too many physical runs for this example")
    valid, flags = mask.buffers()
    # A sliced REE array retains its original run boundaries and offset.
    # A Boolean slice can begin inside a byte. Keep all the preceding bits.
    # Only the physical value children are converted to Python objects.
    nbytes = (mask.offset + len(mask) + 7) // 8
    meta = dict(ends=data.run_ends.to_pylist(), values=data.values.to_pylist(),
                data_offset=data.offset, bit_offset=mask.offset, length=len(mask),
                has_validity=valid is not None, mode=mode)
    return dict(meta=meta, bits=b64(flags.slice(0, nbytes) if flags is not None else None),
                validity=b64(valid.slice(0, nbytes) if valid is not None else None))


def select(jobs):
    if len(jobs) > MAX_BATCHES or sum(len(b) for b, _ in jobs) > MAX_ROWS:
        raise ValueError("demo limit: 256 batches, one million rows total")
    requests = [request(b, action) for b, action in jobs]
    run = subprocess.run(["node", "--input-type=module", "-e", HOST],
                         cwd=ROOT, input=json.dumps(requests).encode("utf-8"),
                         stdout=subprocess.PIPE, check=True)
    records = run.stdout.splitlines()
    if len(records) != len(jobs):
        raise ValueError("adapter returned a different number of batches")
    results = []
    for record, (batch, _) in zip(records, jobs):
        out = json.loads(record)
        if "error" in out:
            raise ValueError(out["error"])
        ends, values = out["ends"], out["values"]
        if len(ends) != len(values) or (ends and ends[-1] > len(batch)):
            raise ValueError("invalid physical result")
        if any(a == b for a, b in zip(values, values[1:])):
            raise ValueError("unmerged adjacent output runs")
        result = pa.RunEndEncodedArray.from_arrays(
            pa.array(ends, type=pa.int32()), pa.array(values, type=pa.int32()))
        result.validate(full=True)
        results.append(pa.record_batch([result], names=["signal"]))
    return results


def stream(batches, schema):
    sink = pa.BufferOutputStream()
    with pa.ipc.new_stream(sink, schema) as writer:
        for batch in batches:
            writer.write_batch(batch)
    return sink.getvalue()


def check():
    rng = Random(14253)
    jobs = []
    for i, n in enumerate([0, 1, 7, 8, 9, 16, 31, 32, 33, 63, 64, 65, 127, 257, 1025, 4096]):
        field = pa.int16() if i % 2 == 0 else pa.int32()
        ends, cells, stop = [], [], 0
        while stop < n:
            stop = min(n, stop + rng.choice([1, 2, 3, 8, 17]))
            ends.append(stop)
            cells.append(rng.choice([None, 0, -1, -2147483648, 2147483647, 21]))
        data = pa.RunEndEncodedArray.from_arrays(
            pa.array(ends, type=field), pa.array(cells, type=pa.int32()))
        population = [True, False] if i % 4 == 0 else [True, False, None]
        quality = pa.array([rng.choice(population) for _ in range(n)], type=pa.bool_())
        batch = pa.record_batch([data, quality], names=["signal", "quality"])
        # Exercise actual IPC data, including a zero-length batch.
        original = stream([batch], batch.schema)
        batch, = list(pa.ipc.open_stream(original))
        data, quality = batch.columns
        a, b = min(n, i % 3), min(n, i % 8)
        width = n - max(a, b)
        window = pa.record_batch([data.slice(a, width), quality.slice(b, width)],
                                 names=["signal", "quality"])
        for action in MODES:
            jobs.extend([(batch, action), (window, action)])
    selected = select(jobs)
    saved = stream(selected, selected[0].schema)
    reloaded = list(pa.ipc.open_stream(saved))
    for i, ((batch, mode), result) in enumerate(zip(jobs, reloaded, strict=True)):
        a, b = batch.columns
        # Decoding is confined to the independent, small-input test oracle.
        expected = pc.filter(pc.run_end_decode(a), b, null_selection_behavior=MODES[mode])
        got = result.column(0)
        if not pc.run_end_decode(got).equals(expected):
            raise ValueError(f"row mismatch in case {i} ({mode})")
        # Equal Arrow rows need not imply the same physical null boundaries.
        # Check our stronger canonicalization rule independently on logical values.
        ends, cells, pos = [], [], 0
        for value, group in groupby(expected.to_pylist()):
            pos += sum(1 for _ in group)
            ends.append(pos)
            cells.append(value)
        if got.run_ends.to_pylist() != ends or got.values.to_pylist() != cells:
            raise ValueError(f"run mismatch in case {i} ({mode})")
    print(f"Arrow {pa.__version__}: {len(jobs)} comparisons, physical runs and rows OK")


def convert(source, dest, mode):
    if dest.exists() or dest.is_symlink():
        raise FileExistsError("choose a new output path")
    with pa.ipc.open_stream(str(source)) as reader:
        check_schema(reader.schema)
        jobs, total = [], 0
        for batch in reader:
            total += len(batch)
            if len(jobs) >= MAX_BATCHES or total > MAX_ROWS:
                raise ValueError("demo limit: 256 batches, one million rows total")
            jobs.append((batch, mode))
    selected = select(jobs)
    schema = pa.schema([("signal", pa.run_end_encoded(pa.int32(), pa.int32()))])
    encoded = stream(selected, schema)
    # Verify the output stream in memory before creating any file.
    for a, b in zip(selected, pa.ipc.open_stream(encoded), strict=True):
        b.validate(full=True)
        if not a.equals(b):
            raise ValueError("serialized result changed")
    with dest.open("xb") as f:
        f.write(encoded)
    print(f"{mode}: {len(jobs)} batches, {total} -> {sum(map(len, selected))} rows")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--mode", choices=MODES, default="Drop")
    args = parser.parse_args()
    if (args.input is None) != (args.output is None):
        parser.error("--input and --output must be specified together")
    build()
    if args.input is None:
        check()
    else:
        convert(args.input, args.output, args.mode)
