# Measuring repeated normal-model fits

This Ubuntu x86-64 benchmark compares three ways to collect the same draws from one compiled TinyStan library.

- `dstan` calls `Model.sample` with a fresh D-owned output array for each fit.
- `dstan_into` allocates one output array and calls `Model.sampleInto` repeatedly. It wraps the written prefix in a `Draws` view for the same named-column access. The next fit overwrites that view.
- `tinystan_python` calls TinyStan Python's public `Model.sample`.

Each method runs in a separate process with one chain, one Stan thread, seed 321 and 1,000 warmup iterations. The default is 4,000 saved draws and eight columns. Each fit must have the requested shape, a posterior mean of `theta` within 0.1 of 2.5 and agreement between means within `1e-10`. The runner also checks that the SHA-256 digests of the complete binary64 draw buffers match across all fits before printing timings.

The [allocation benchmark](../allocations/README.md) measures D GC bytes and native allocation requests separately for the same output shapes.

## Build the models

Use Python with `tinystan==0.3.3`, DUB and LDC. From the repository root, use the [Ubuntu toolchain](../../docs/ubuntu.md) and TinyStan 0.3.3 to build the [normal model](../../tests/models/normal.stan) and the [wide model](wide.stan). Set `dc` to the LDC executable you want to measure.

```sh
dc="$(command -v ldc2)"
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 MKL_NUM_THREADS=1
model_dir="$(mktemp -d)"
cp tests/models/normal.stan benchmarks/normal/wide.stan "$model_dir/"
library="$model_dir/normal_model.so"
wide="$model_dir/wide_model.so"
make -j1 -C "$TINYSTAN" "$library" "$wide"
```

For a correctness check, run two fits per method so the second fit exercises buffer reuse.

```sh
python3 benchmarks/normal/run.py "$library" --compiler "$dc" --repetitions 2
python3 benchmarks/normal/run.py "$wide" --compiler "$dc" --columns 128 --repetitions 2
```

## Vary output length and width

Use `--draws` to change the number of saved iterations. The minimum of 4,000 keeps the posterior mean check meaningful. More draws also increase sampler work. For more than eight columns use the wide model and specify the total width with `--columns`. The first eight columns are seven diagnostics and `theta`. The wide model adds deterministic copies of `theta` as generated quantities. This keeps one sampled parameter while adding generation and output costs.

Run on a quiet machine. These six execution orders put each method first, second and third twice per shape. Each invocation builds the D executable in release mode before timing and measures five fits per method by default.

```sh
results="$(mktemp -d)"
(
    for order in dstan-first python-first reuse-first python-dstan dstan-python reuse-python; do
        for shape in 4000-8 40000-8 400000-8 4000-128 4000-1024; do
            columns="${shape#*-}"
            model="$library"
            if [ "$columns" -gt 8 ]; then model="$wide"; fi
            nice -n 10 python3 benchmarks/normal/run.py "$model" --compiler "$dc" \
                --order "$order" --draws "${shape%-*}" --columns "$columns" \
                > "$results/$shape-$order.json" || exit 1
        done
    done
)
```

## Summarize the results

For each shape and method, the loop above gives six first fits, 24 subsequent fits and six process peaks. This prints the median of each group. It also checks that the draw buffers match across execution orders.

```sh
python3 - "$results" <<'PY'
import json
from pathlib import Path
from statistics import median
import sys

print("draws columns method first_ms subsequent_ms peak_MiB")
for shape in ("4000-8", "40000-8", "400000-8", "4000-128", "4000-1024"):
    runs = [json.loads(p.read_text()) for p in Path(sys.argv[1]).glob(shape + "-*.json")]
    if len(runs) != 6 or len({r["order"] for r in runs}) != 6:
        raise ValueError(f"Expected six distinct execution orders for {shape}")
    digests = {f["sha256"] for r in runs for m in r["methods"] for f in r[m]["fits"]}
    if len(digests) != 1:
        raise ValueError(f"Expected matching draw buffers for {shape}")
    for method in ("dstan", "dstan_into", "tinystan_python"):
        rows = [r[method] for r in runs]
        first = median(r["setup_ns"] + r["buffer_ns"] + r["fits"][0]["sample_ns"] for r in rows)
        later = median(f["sample_ns"] for r in rows for f in r["fits"][1:])
        peak = median(r["peak_rss_kib"] for r in rows)
        print(*shape.split("-"), method, f"{first/1e6:.2f}", f"{later/1e6:.2f}", f"{peak/1024:.1f}")
PY
```

## Interpret the results

Keep the DStan commit and machine details with the JSON files. Each file records the actual execution order in `methods` and the size of one result in `output_bytes`.

- `setup_ns` measures one public model constructor. DStan opens the library and creates a native model with data. TinyStan Python opens the library in its constructor and creates its data-dependent native model during sampling.
- `buffer_ns` measures the one-time `requiredCount` call and allocation for `dstan_into`. The other methods allocate during sampling and report zero here.
- `sample_ns` measures sampling through return of a usable draw object, including warmup and, for `dstan_into`, construction of the borrowed view. For a single fit, sum setup, buffer preparation and first sample within each run. Compare subsequent samples separately.
- `theta_mean_ns` measures named posterior column lookup and averaging using a strided D range or the Python interface and NumPy.
- `peak_rss_kib` reads `VmHWM` from `/proc/self/status` after the last fit. This Linux estimate of peak resident memory in KiB includes the runtime, imports, model, validation and any retained memory. It cannot isolate the allocation cost of one draw array.

Timings exclude compilation, process startup, imports and hashing. Reading the entire buffer for validation between fits can affect cache state. Keep runs under competing machine load for correctness checks only.
