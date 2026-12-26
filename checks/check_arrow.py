"""Compare plans, run selection, chunked delivery and provenance with PyArrow.

Run python checks/check_arrow.py [--target js|wasm-gc|all] from any folder.
Requires MoonBit, a suitable target runtime and PyArrow on this interpreter.
Generated tests live in a temporary directory, not in the published module.
"""
from argparse import ArgumentParser
from itertools import groupby
from pathlib import Path
from random import Random
from shutil import copyfile
from subprocess import run
import sys
from tempfile import TemporaryDirectory

import pyarrow as pa
import pyarrow.compute as pc

ROOT = Path(__file__).resolve().parents[1]
SEED = 20261226
POLICIES = (("Drop", "drop"), ("EmitNull", "emit_null"))


def encode(rows):
    ends, values = [], []
    total = 0
    for value, group in groupby(rows):
        total += sum(1 for _ in group)
        ends.append(total)
        values.append(value)
    return ends, values


def literals(values):
    return "[" + ", ".join(
        "None" if v is None else f"Some({str(v).lower()})"
        for v in values
    ) + "]"


def positions(flags, policy):
    return [(i, v is None) for i, v in enumerate(flags)
            if v is True or (v is None and policy == "emit_null")]


def filter_rows(data, flags, policy):
    return pc.filter(data, pa.array(flags, type=pa.bool_()),
                     null_selection_behavior=policy)


def blob(buf):
    if buf is None:
        return 'b""'
    return 'b"' + ''.join(f'\\x{v:02x}' for v in bytes(buf)) + '"'


def packed_literal(flags, offset):
    # Deliberately keep guard bits at both ends, including nulls. Supply
    # Arrow's physical value and validity buffers, not row-wise booleans.
    column = pa.array([True] * offset + flags + [None, True], type=pa.bool_())
    validity, values = column.buffers()
    present = "None" if validity is None else f"Some({blob(validity)})"
    return f"{blob(values)}, validity={present}, bit_offset={offset}"


def generate(seed=SEED):
    rng = Random(seed)
    for i in range(32):
        n = i
        data = [rng.choice([None, -7, 4, 4, 8]) for _ in range(n)]
        flags = [rng.choice([True, False, None]) for _ in range(n)]
        if i in (1, 2, 3):
            flags = [(False, None, True)[i - 1]] * n
        x, y = rng.randrange(n + 1), rng.randrange(n + 1)
        for m, policy in POLICIES:
            a = filter_rows(pa.array(data, type=pa.int32()), flags, policy)
            ae, av = encode(a.to_pylist())
            sources = positions(flags, policy)
            second = [rng.choice([True, True, None, False]) for _ in range(len(a))]
            for k, action in POLICIES:
                b = filter_rows(a, second, action)
                be, bv = encode(b.to_pylist())
                # Row identities are checked independently of run boundaries.
                origins = [(sources[j][0], sources[j][1] or force)
                           for j, force in positions(second, action)]
                assert len(origins) == len(b)
                origin_text = ", ".join(f"({j}, {str(v).lower()})" for j, v in origins)
                data_push = f"f.push_data(c.slice(offset=0,length={x}).unwrap()).unwrap()"
                mask_push = f"f.push_mask(mask.slice(offset=0,length={y}).unwrap()).unwrap()"
                head, tail = (data_push, mask_push) if i % 2 else (mask_push, data_push)
                yield f'''///|
test "oracle {i} {m} then {k}" {{
  let c : @runsieve.Column[Int32] = @runsieve.Column::from_rows({literals(data)})
  let mask : @runsieve.Column[Bool] = @runsieve.Column::from_rows({literals(flags)})
  let p = @runsieve.prepare_runs(mask,mask_offset=0,length={n},mode=@runsieve.{m}).unwrap()
  let packed = @runsieve.prepare_bitmap({packed_literal(flags, i % 8)},length={n},mode=@runsieve.{m}).unwrap()
  let q = @runsieve.prepare_rows({literals(second)},mask_offset=0,length={len(a)},mode=@runsieve.{k}).unwrap()
  let f = @stream.ChunkedFilter::new(@runsieve.{m})
  {head}
  {tail}
  let batch = f.drain()
  f.push_mask(mask.slice(offset={y},length={n-y}).unwrap()).unwrap()
  f.push_data(c.slice(offset={x},length={n-x}).unwrap()).unwrap()
  let mid = @runsieve.Column::concat([batch,f.finish().unwrap()]).unwrap()
  assert_true(mid.ends == {ae} && mid.values == {literals(av)})
  let both = p.compose(q).unwrap()
  let out = both.apply(c,data_offset=0).unwrap()
  assert_true(out.ends == {be} && out.values == {literals(bv)})
  let expected : Array[(Int32,Bool)] = [{origin_text}]
  let idx = both.index()
  // Check both directions even when the output values happen to be equal.
  let mut next = 0
  for i in 0..<{n} {{
    if next < expected.length() && expected[next].0 == i {{
      let link = idx.source_for(output_row=next).unwrap()
      assert_true(link.source_row == i && link.output_row == next)
      assert_true(link.forced_null == expected[next].1)
      assert_true(idx.output_for(source_row=i).unwrap() == Some(link))
      next += 1
    }} else {{
      assert_true(idx.output_for(source_row=i).unwrap() == None)
    }}
  }}
  assert_true(next == expected.length())
  let from_bits = packed.compose(q).unwrap()
  let spans = both.trace(output_offset=0,length={len(b)}).unwrap()
  assert_true(from_bits.trace(output_offset=0,length={len(b)}).unwrap() == spans)
  let got = from_bits.apply(c,data_offset=0).unwrap()
  assert_true(got.ends == out.ends && got.values == out.values)
  let mut pos = 0
  for span in spans {{
    assert_true(span.output_start == pos)
    for j in 0..<span.length {{
      assert_true(expected[pos] == (span.source_start+j,span.forced_null))
      pos += 1
    }}
  }}
  assert_true(pos == expected.length())
}}
'''


def prepare(root):
    # root is a fresh private test directory, never the user's checkout.
    for part in ("", "stream"):
        src, dst = ROOT / part, root / part
        dst.mkdir(exist_ok=True)
        for p in [src / "moon.pkg", *sorted(src.glob("*.mbt"))]:
            if p.name not in ("arrow_wbtest.mbt", "arrow_pipeline_test.mbt"):
                copyfile(p, dst / p.name)
    for name in ("moon.mod", "README.md", "LICENSE"):
        copyfile(ROOT / name, root / name)
    run([sys.executable, "-B", str(ROOT / "checks/make_cases.py")],
        cwd=root, check=True)
    cases = list(generate())
    if len(cases) != 128:
        raise RuntimeError("Incomplete pipeline oracle")
    with (root / "stream/arrow_pipeline_test.mbt").open(
            "x", encoding="utf-8", newline="\n") as out:
        out.write("\n".join(cases))
    print(f"PyArrow {pa.__version__}: {len(cases)} two-stage cases; seed={SEED}",
          flush=True)


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=("js", "wasm-gc", "all"), default="js")
    args = parser.parse_args()
    targets = ("js", "wasm-gc") if args.target == "all" else (args.target,)
    with TemporaryDirectory(prefix="runsieve-oracle-") as folder:
        root = Path(folder)
        prepare(root)
        for target in targets:
            run(["moon", "test", "--target", target, "--deny-warn"],
                cwd=root, check=True)


if __name__ == "__main__":
    main()
