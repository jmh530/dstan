# Measuring repeated normal-model fits

This Ubuntu x86-64 benchmark compares the public DStan and TinyStan Python interfaces using the same compiled model library. Both sample one chain with one Stan thread, seed 321, 1,000 warmup iterations and 4,000 saved draws. Each fit must return shape `[1, 4000, 8]`. The runner checks the posterior mean of `theta` against 2.5 and checks that the two interfaces agree to within `1e-10` before printing any timings.

Use Python with `tinystan==0.3.3`, DUB and LDC. From the repository root, point `library` at an existing Linux build of [the normal model](../../tests/models/normal.stan) made with TinyStan 0.3.3. To build it once with the [Ubuntu toolchain](../../docs/ubuntu.md):

```sh
model_dir="$(mktemp -d)"
cp tests/models/normal.stan "$model_dir/"
library="$model_dir/normal_model.so"
make -j1 -C "$TINYSTAN" "$library"
```

For a correctness check, run one fit per interface. Set `dc` to the LDC executable you want to measure.

```sh
dc="$(command -v ldc2)"
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 MKL_NUM_THREADS=1
nice -n 15 python3 benchmarks/normal/run.py "$library" --compiler "$dc" --repetitions 1
```

For a baseline, use a quiet machine. Each invocation starts fresh processes and measures setup once per interface, regardless of the number of fits. Alternate which interface goes first so each gets a turn loading the model after the other. For example, these six invocations give six setup measurements per interface, three in each order:

```sh
results="$(mktemp -d)"
(
    for pair in 1 2 3; do
        for order in dstan-first python-first; do
            python3 benchmarks/normal/run.py "$library" --compiler "$dc" \
                --order "$order" --repetitions 5 > "$results/$pair-$order.json" || exit 1
        done
    done
)
```

Keep the DStan commit and machine details with the JSON files. Each file records the execution order. DUB builds the D executable in release mode before measurement. The runner reports elapsed wall-clock time in nanoseconds:

- `setup_ns` measures one public model constructor per interface. DStan opens the library and creates a native model with data. TinyStan Python opens the library in its constructor and creates its data-dependent native model during sampling. For a single fit, compare setup plus the first sample time. The OS file cache may already be warm.
- `sample_ns` measures each public sampling call through return of its draw object, including warmup and output allocation. The same model wrapper is reused, and the first fit is reported alongside subsequent fits.
- `theta_mean_ns` measures looking up the named posterior column and computing its mean, using a strided D range or the Python interface and NumPy. Each entry includes the resulting mean.

The measurements exclude program startup, imports and compilation. Keep runs made under competing machine load for correctness checks only.
