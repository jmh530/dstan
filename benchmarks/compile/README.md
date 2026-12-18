# Model compilation and loading

Measure how long a D application waits for `compileModel` and for a usable `Model` on Ubuntu x86-64. Each process builds the [normal model](../../tests/models/normal.stan) in a new directory and also builds a one-line wrapper that includes the same source. The benchmark does no sampling.

## Run

Use the [Ubuntu toolchain](../../docs/ubuntu.md), TinyStan 0.3.3, GNU Make 4 or later, LDC, DUB and Python 3. Run from the repository root on a quiet machine. Keep the TinyStan installation and output directories on the Linux filesystem with no spaces in their paths. Use the same compiler settings throughout. The benchmark uses one Make job and assumes the default stanc flags.

Export `TINYSTAN` and set `dc` to the absolute LDC executable path. Build the D runner once. The preparation build ensures that shared TinyStan dependencies are ready before timing starts.

```sh
(
set -euC
results="$(mktemp -d /tmp/dstan-compile.XXXXXX)"
echo "Results in $results"
export MAKE=make
dub build --root=benchmarks/compile --build=release --compiler="$dc"
cp tests/models/normal.stan "$results/prepare.stan"
make -j1 -C "$TINYSTAN" "$results/prepare_model.so"

{
    git rev-parse HEAD
    uname -a
    lscpu
    "$dc" --version
    "$TINYSTAN/bin/stanc" --version
    make --version
    make -s -C "$TINYSTAN" print-CXX print-O print-PRECOMPILED_HEADERS
    g++ --version
} > "$results/environment.txt"

runner=benchmarks/compile/.dub/dstan-benchmark-compile
for i in 1 2; do
    modes="default incremental"
    if [ "$i" = 2 ]; then modes="incremental default"; fi
    for mode in $modes; do
        option=""
        if [ "$mode" = incremental ]; then option=--incremental; fi
        "$runner" tests/models/normal.stan "$results/$mode$i" $option > "$results/$mode$i.json"
    done
done
for mode in default incremental; do
    python3 benchmarks/compile/summarize.py "$results"/"$mode"*.json
done
)
```

Each series gets a new results directory with the environment, model sources, libraries and JSON reports. Record any custom build settings alongside them. If you use a different C++ compiler, replace `g++` in the version check. The runner rejects existing run directories, and the shell block protects existing reports from redirection.

## Compare precompiled headers

Use two otherwise identical, writable TinyStan installations with the same prebuilt dependencies. Start both without a `stan/src/stan/model/model_header.hpp.gch` directory. GCC can find an existing precompiled header even when Make reports `PRECOMPILED_HEADERS=false`.

Run the block above separately for each installation. Point `TINYSTAN` at the chosen installation and run `export PRECOMPILED_HEADERS=true` for one series and `export PRECOMPILED_HEADERS=false` for the other. Check the recorded Make setting in each `environment.txt`, since local Makefile settings can override the environment. The preparation build creates the header in the enabled installation before timing starts. Keep the two sets of reports separate.

### Verify header use with GCC

After each series, run this check from the repository root with the same exported `TINYSTAN` and `PRECOMPILED_HEADERS` values. Both the benchmark and the check inherit the setting from the environment so local Makefile overrides apply to both. The check builds a fresh target outside the timed runs and keeps the trace in a temporary directory.

```sh
(
set -eu
probe="$(mktemp -d)"
echo "GCC trace in $probe/headers.log"
cp tests/models/normal.stan "$probe/check.stan"
CXXFLAGS="${CXXFLAGS:-} -H -Winvalid-pch" make -j1 -C "$TINYSTAN" \
    "$probe/check_model.so" 2>"$probe/headers.log"
grep -E "^[!.x] .*stan/model/model_header[.]hpp" "$probe/headers.log"
)
```

Look for `!` beside the selected `.gch` file in the enabled run and `.` beside the ordinary `model_header.hpp` in the disabled run. An `x` marks a rejected precompiled header. Check the warnings in `headers.log` for incompatible settings before comparing timings. See the [measurements](../../docs/release-checklist.md#precompiled-headers) for setup costs and the [manual](../../docs/manual.md#precompiled-headers) for the D API.

## Interpret the results

Each JSON field ending in `_ns` records elapsed nanoseconds. The summary pools observations by phase and prints milliseconds. Each mode runs twice in opposite order, giving two observations per phase and 14 for unchanged plain builds and subsequent plain constructors. Summarize each build mode and report format separately. The script also accepts earlier reports that end before the edit or immediately after it.

| Phase | Timed operation |
| --- | --- |
| `fresh` | Compile a plain model with no model-specific build products. |
| `unchanged` | Call `compileModel` seven more times on the same source. Each call invokes Make. The library path and modification time must stay unchanged. |
| `first_open` | Construct the first `Model` in the process from the compiled library and JSON data. |
| `reopen` | Close and construct again seven times. Only construction is timed. The loader may retain the library mapping. |
| `include_fresh` | Compile the wrapper with an explicit include directory. |
| `include_repeat` | Compile the unchanged wrapper again. Both modes retranslate it. The default build must advance the library timestamp and the incremental build must preserve it. |
| `include_edit` | Add a generated quantity to the included file and compile the wrapper again. Only incremental builds must return a different library path. |
| `include_edit_repeat` | Compile the edited wrapper again without changing its source. Only incremental builds must preserve the edited library's timestamp. |
| `include_revert` | Restore the original bytes of the included file and compile the wrapper. Incremental mode must return the original path and timestamp. The default build must rewrite the wrapper. |
| `include_revert_open` | Construct a model from the reverted library. This is the first wrapper opened in the parent process, which has already opened the plain model. |

The runner checks the parameter count, column count and `theta` name after each constructor. The edit must add `copy_theta` and the revert must remove it. Each intermediate wrapper check runs in a fresh child process because the loader can retain an old mapping when ordinary compilation replaces a library at the same path. After reverting, the parent opens the original revision and, in incremental mode, verifies that the edited revision is still usable. Source changes, child processes and validation are outside the timers.

The report sums model file sizes before the edit (`before_edit_bytes`), immediately after the edit (`artifact_bytes`) and after the revert (`after_revert_bytes`). The totals include the plain model and wrapper. They exclude the two Stan sources, shared TinyStan files and filesystem allocation overhead. Compare the first two totals to measure the cost of the edit. Compare the last two to see whether reverting added another revision.

Fresh builds include translation, C++ compilation and linking. TinyStan's shared dependencies are already built, and the OS file cache is left alone. Installation, D compilation, source staging, validation and model destruction are outside the timers. First opens follow builds, so library data may already be in the file cache. These measurements describe the public API on this workload. They do not isolate individual compiler stages or estimate first-time toolchain setup.
