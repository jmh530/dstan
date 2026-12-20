# Allocations during repeated sampling

Use this benchmark to separate the D GC cost of model setup, output storage and result access from allocation requests in TinyStan. For timings, peak resident memory and the TinyStan Python comparison, see the [normal-model benchmark](../normal/README.md).

## Measure D allocations

Run from the repository root on [Ubuntu x86-64](../../docs/ubuntu.md) with Python 3, DUB, LDC and TinyStan 0.3.3. Set `TINYSTAN` to its absolute installation directory and `dc` to the absolute path of LDC. Request both model objects explicitly so Make keeps them for the optional native probe.

```sh
set -eu
"$dc" --version
model_dir="$(mktemp -d)"
cp tests/models/normal.stan benchmarks/normal/wide.stan "$model_dir/"
make -C "$TINYSTAN" -j1 "$model_dir/normal.o" "$model_dir/normal_model.so" \
    "$model_dir/wide.o" "$model_dir/wide_model.so"
dub build --root=benchmarks/allocations --compiler="$dc" --build=release
python3 benchmarks/allocations/run.py "$model_dir" > "$model_dir/d.json"
```

Each process runs all five shapes in order. For each shape it opens one model and runs five pairs of fits with one chain, one thread, seed 321 and 1,000 discarded warmup draws. The second process calls `sampleInto` first in every pair. Both processes check the shapes, output storage, posterior mean of `theta` and SHA-256 of the complete draw buffers. The runner checks agreement across repetitions and call orders before writing JSON.

The report gives the output `payload` in bytes and two `gc_bytes` records per shape. Each measurement is the change in `GC.allocatedInCurrentThread()` around a single operation. Validation, hashing and reporting happen outside the intervals.

| Field | Operation |
| --- | --- |
| `setup` | Construct the model, including library loading and column names, after preparing JSON |
| `required_count` | Compute the number of doubles required |
| `buffer` | Allocate the reusable array once with `new double[count]` |
| `fits[].sample` | Sample into a fresh array and return the result |
| `fits[].sample_into` | Sample into the existing array |
| `fits[].wrap` | Construct a borrowed `Draws` using the written prefix, existing names and shape |
| `fits[].bind` | Bind the same buffer to a layout prepared once before the loop |
| `fits[].read` | Look up and sum the borrowed posterior column for `theta` |

Compare the first `sample` (which builds the model's name index) separately from fits 2–5. Manual construction rebuilds the index every time.

GC allocation sizes can include rounding. A zero delta only covers GC allocations on the calling thread. The next reused fit overwrites the borrowed values.

## Count native requests separately

In the same shell, link a standalone probe against the model and TinyStan objects used for the shared libraries. These commands assume the TinyStan 0.3.3 build layout, GNU ld and the GCC x86-64 C++ ABI.

```sh
math="$TINYSTAN/stan/lib/stan_math/lib"
for model in normal wide; do
    g++ -std=c++17 -O3 -Wall -Wextra -pthread -I source/dstan/internal \
        benchmarks/allocations/native.cpp "$model_dir/$model.o" "$TINYSTAN/src/tinystan.o" \
        -Wl,--wrap=malloc,--wrap=realloc,--wrap=_Znwm,--wrap=_Znam \
        -L"$math/tbb" -Wl,-rpath,"$math/tbb" -ltbb \
        "$math"/sundials_6.1.1/lib/*.a -o "$model_dir/profile-$model"
done
python3 benchmarks/allocations/run.py "$model_dir" --native > "$model_dir/results.json"
```

Each shape runs in a separate native process with five calls to `tinystan_sample`. The probe checks all five outputs byte for byte and the runner compares the digest with DStan. Both the D and native benchmarks fill reusable buffers with infinity before each fit so identical seeds cannot hide stale values. Model setup, output storage and validation are outside the native counters. The runner rejects a fit with no observed native requests because that can indicate missing linker wrapping flags.

Each `native_requests` entry reports calls and requested bytes for direct references to `malloc`, `realloc`, scalar `operator new` and array `operator new[]` from linked objects on the calling thread. GNU linker wrapping misses calls inside shared libraries, other allocation functions and work on other threads. Reallocation counts the full requested size. These cumulative totals can include repeated use of the same memory. They cannot establish peak memory, retained bytes or Python wrapper costs.

See the [recorded measurements](../../docs/release-checklist.md#sampling-allocations) for a reference run.
