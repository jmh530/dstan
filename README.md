# DStan

DStan is an independent D interface to Stan. Stan provides the inference algorithms, and TinyStan provides the C interface that DStan calls. We thank the Stan and TinyStan developers for making this work possible. Codex generated the DStan implementation under the direction of project maintainer `jmh530`.

DStan runs inference inside a D process. It can compile a Stan source file using TinyStan, open an existing model library, sample one or more chains with NUTS, optimize with L-BFGS, BFGS or Newton, and draw from Laplace or Pathfinder approximations. Results land in contiguous D memory. The initial release target is TinyStan **0.3.3**, built with Stan **2.39.0**.

## Run your first model

Start with DUB and an ImportC-capable D toolchain. Download the complete `tinystan-0.3.3.tar.gz` release asset and extract it to a writable directory. The automatic GitHub source archives omit the Stan dependencies. Use paths without whitespace for both the TinyStan installation and the model you compile. [D toolchain requirements](#build-the-d-library) · [TinyStan 0.3.3 release](https://github.com/WardBrian/tinystan/releases/tag/v0.3.3)

From a DStan checkout, follow the setup for your platform and run the `dub run --root=examples/normal` command shown there. The example samples one chain and prints its shape `[1, 4000, 8]` and a posterior mean for `theta` near 2.5. The Windows command passes the TBB and MinGW runtime DLL directories to the program. [Linux instructions](#build-and-run-on-linux) · [Native Windows instructions](#native-windows) · [Example program](examples/normal/app.d) · [Stan model](tests/models/normal.stan)

## NUTS sampling

To sample two chains in your own DUB application, use the same command-line arguments. Inside `main(string[] args)`, `args[1]` holds the model path and `args[2 .. $]` holds any Windows DLL directories. [DUB project setup](#use-dstan-from-your-own-dub-project)

```d
import dstan;
import std.exception : enforce;

enforce(args.length >= 2, "Pass the path to normal.stan and any Windows DLL directories");
auto model = Model(compileModel(args[1]), toStanJson(["mu": 2.5]), 123, args[2 .. $]);
SampleOptions settings;
settings.seed = 321;
settings.draws = 4000;  // post-warmup draws per chain
settings.chains = 2;
settings.threads = 2;
auto fit = model.sample(settings);
assert(fit.shape == [2, 4000, 8]);
double firstTheta = fit[0, 0, "theta"];
```

Chains and threads both default to one. Chain IDs start at `settings.firstChainId` (default one) and increase by one. With the same seed and initialization, giving a standalone chain its original ID reproduces its RNG stream. The last ID must fit in a positive 32-bit unsigned integer. Set `settings.refresh` to a positive iteration interval for Stan progress messages. Zero keeps progress output off. A negative value enables TinyStan's informational and warning messages while suppressing iteration reports.

Set the desired thread count on the first inference call using a model library. TinyStan 0.3.3 initializes a persistent Stan thread pool, so a later request can leave the original limit in effect. Use a fresh process when you need a different limit. A threaded build accepts a positive count or `-1` for the available cores.

Set `settings.saveWarmup = true` to include warmup draws. Within each chain, `fit.savedWarmup` is the index of the first posterior row. With 1,000 warmup iterations and the settings above, the shape is `[2, 5000, 8]` and posterior rows start at index 1,000.

Set `settings.initialValues` to an array of in-memory JSON objects containing constrained parameter values. An empty array uses Stan's default initialization, one object applies to every chain, and one object per chain selects distinct starts in chain order. For the two-chain example:

```d
settings.initialValues = [`{"theta":-2}`, `{"theta":2}`];
auto initialized = model.sample(settings);
```

`settings.initRadius` defaults to 2.0. It controls random initialization of unspecified coordinates on the unconstrained scale. Set it to zero to initialize those coordinates at zero.

Set `settings.stepSize` to choose the initial NUTS step size for all chains. It defaults to `1.0` and accepts finite values greater than zero. Stan can adjust the step size during warmup.

Set `settings.metric` to choose the NUTS metric. During warmup, the default `Metric.diagonal` adapts a scale for each unconstrained parameter. `Metric.dense` adapts a full matrix to account for correlations and requires memory quadratic in the number of unconstrained parameters. `Metric.unit` keeps the identity metric and adapts only the step size.

The initial inverse mass matrix defaults to identity. To supply your own, set `settings.initialInverseMetric` to one contiguous block per chain, in chain order. For `p = model.numFreeParams`, each diagonal block contains `p` positive entries and each dense block contains a symmetric positive-definite `p × p` matrix flattened in column-major order. For example, with two chains and two unconstrained parameters, `[0.5, 2.0, 1.5, 0.75]` supplies diagonal entries `[0.5, 2.0]` to the first chain and `[1.5, 0.75]` to the second. Repeat the block for each chain to share a metric. Leave the slice empty for `Metric.unit`.

Set `settings.adaptDelta` to choose the target average acceptance probability (default `0.8`, strictly between zero and one). Set `settings.adapt = false` to keep the configured nominal step size and initial metric fixed. Warmup and `saveWarmup` still apply, and Stan ignores `adaptDelta` in this mode.

During adaptation, `adaptGamma` (regularization scale, default `0.05`), `adaptKappa` (relaxation exponent, `0.75`) and `adaptT0` (iteration offset, `10.0`) must be finite and positive. With adaptation disabled, Stan ignores these settings and the metric schedule.

For diagonal or dense adaptation, `initBuffer`, `window` and `termBuffer` specify the initial fast interval, first slow interval and terminal fast interval in warmup iterations. Defaults are 75, 25 and 50. Stan skips metric estimation for fewer than 20 warmup iterations. For an explicit metric schedule, use a positive window and fit all three intervals within warmup. With an oversized schedule, Stan 2.39.0 can leave the metric at its initial value even though it logs a schedule adjustment. Unit metrics ignore these intervals.

Use `sampleWithAdaptation` to keep the final tuning values alongside the draws. It requires adaptation to be enabled and works with warmup draws discarded. For example, to reuse just the learned metric on the same model with the same chain count:

```d
auto fit = model.sampleWithAdaptation(settings);
auto finalStepForFirstChain = fit.stepSizes[0];
settings.initialInverseMetric = fit.inverseMetric;
settings.adapt = false;
auto fixed = model.sample(settings);
```

`fit.draws` has the usual chain, draw, and column layout. `fit.stepSizes` holds one final nominal step size per chain. `fit.inverseMetric` uses the same per-chain layout as `initialInverseMetric` and is empty for the unit metric.

To reuse all three output buffers, call `model.sampleWithAdaptationInto(draws, stepSizes, inverseMetric, settings)`. Provide space for `model.requiredCount(settings)` draw values, one step size per chain, and one metric block per chain. Pass `null` for the unit metric. The method returns the number of draw values written. The written prefixes must be aligned, mutually disjoint and disjoint from the initial metric. Only these prefixes are written. A failed call can leave partial output.

Set `settings.stepSizeJitter` to vary the step size between trajectories. The default is `0.0` (disabled). For example, `0.25` allows up to 25% variation above or below the current nominal step size. DStan accepts finite values in `[0, 1)` because the Stan 2.39.0 sampler bundled with TinyStan 0.3.3 silently ignores exactly `1.0`. [Stan issue #3462](https://github.com/stan-dev/stan/issues/3462) tracks the intended upper bound.

Set `settings.maxTreeDepth` to cap tree growth for each NUTS transition. It accepts integers from `1` through `31` and defaults to `10`. A full depth-31 transition uses `2^31 - 1` leapfrog steps, the largest count Stan 2.39.0 can represent in its signed 32-bit counter. The sampler can stop earlier. The `treedepth__` diagnostic reports the depth reached on each transition.

To reuse storage, allocate `new double[model.requiredCount(settings)]` and pass the slice to `model.sampleInto(buffer, settings)`. The returned count is measured in doubles. To reuse a compiled model, pass the path to its `_model.so` directly to `Model`. Model construction and sampling have separate seeds. The defaults use seed one for each.

## Native D input

`toStanJson` turns a struct or a string-keyed associative array into an in-memory JSON object. Pass the result as model data, an initial value or a constrained Laplace mode. For model variables of different types, use a struct with public instance fields named after the variables.

```d
struct RegressionData
{
    int N;
    double[][] X;
    double[] y;
}
auto data = RegressionData(2, [[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]], [0.5, 1.5]);
auto dataJson = toStanJson(data);
SampleOptions options;
options.initialValues = [toStanJson(["beta": [0.0, 0.0, 0.0]])];
```

Supply a matrix as an array of rows. The example writes a 2 × 3 matrix with first row `[1.0,2.0,3.0]`. Static and dynamic arrays can be nested and must be rectangular. A null D slice encodes as an empty array. Every numeric leaf must be a built-in integer in the signed 32-bit range, a `bool` (written as 0 or 1), or a finite `float` or `double`. For Stan tuples or special strings representing nonfinite values, use an explicit JSON object. [Stan JSON format](https://mc-stan.org/docs/cmdstan-guide/json_apdx.html)

Associative-array keys must be valid UTF-8 without embedded NUL. The encoder escapes JSON metacharacters and control characters. Use the variable names from the Stan program. The model validates its required data, declared dimensions and constraints.

For a Stan parameter declared as `vector[2] x`, initialize both elements with `options.initialValues = [toStanJson(["x": [-2.0, 3.0]])];`. The flattened names `x.1` and `x.2` label output columns. Stan can silently ignore those keys in an initialization object and use its default initialization for `x`.

## Pathfinder

Pathfinder builds an approximation along an L-BFGS optimization path. Call it directly on the model, optionally supplying an initial parameter object.

```d
auto fit = model.pathfinder(500, 321, `{"theta":-2}`);
assert(fit.shape == [1, 500, 4]); // normal model
assert(fit.names == ["lp_approx__", "lp__", "path__", "theta"]);
```

The defaults are 1,000 draws, seed one, one thread and a random start. The call returns one path without importance resampling. By default, only the first 25 rows carry a target log density. Each row contains the approximation log density, the target log density, the path ID and the flattened constrained model outputs. There are no warmup rows.

TinyStan 0.3.3 supports one Pathfinder path through DStan. Setting `options.paths` above one raises an exception before inference, including when `threads = 1`. Stan 2.39.0's multi-path writer has a [shutdown data race](https://github.com/stan-dev/stan/issues/3464) in threaded builds. [Architecture notes](docs/architecture.md#ownership-and-threading)

Set `options.maxHistorySize` to the number of L-BFGS inverse-Hessian updates to retain (default five). `options.initialStepSize` sets the initial line-search step (default `0.001`). Both must be positive, and the step size must be finite.

```d
PathfinderOptions options;
options.draws = 100;
options.pathId = 7;
options.initialValues = [`{"theta":-2}`];
auto fit = model.pathfinder(options);
assert(fit.shape == [1, 100, 4]); // normal model
```

The rows follow TinyStan's write order. `path__` contains the positive RNG stream ID from `options.pathId`, which defaults to one.

Each path estimates the evidence lower bound (ELBO) using `options.elboDraws` samples per estimate (default 25). With `options.calculateLp = false`, the first `min(elboDraws, draws)` output rows of each successful path retain the target log densities computed for the ELBO. Subsequent rows have NaN in `lp__`. The approximation density is still available in `lp_approx__`.

Use `options.initRadius` for the random initialization radius (default 2). The five convergence tolerances have the same names and defaults as in the optimization table below. `options.maxIterations` bounds the L-BFGS iterations per path (default 1,000). `options.refresh` defaults to zero for quiet operation. A positive interval enables progress reports. `options.threads` defaults to one and accepts a positive count or `-1` for the available cores.

If evaluating a generated quantity raises a domain error during final sampling, Stan 2.39.0 can replay earlier draws and report success. DStan rejects an unexpected row count. DStan also checks that `lp__` is NaN in every additional row. To preserve this check, `calculateLp` defaults to `false`, and requesting `true` when `draws > elboDraws` raises an exception before inference. When `draws <= elboDraws`, all returned rows already carry their target density. [Stan recovery issue](https://github.com/stan-dev/stan/issues/3463)

## Optimization

`model.optimize()` maximizes the model's log density, including any priors in the model. The normal model above has its maximum at `theta = 2.5`.

```d
OptimizeOptions options;
options.seed = 321;
options.initialValues = `{"theta": -2}`;
auto mode = model.optimize(options);
assert(mode.names == ["lp__", "converged__", "theta"]);
double thetaAtMode = mode["theta"];
```

L-BFGS is the default. Set `options.algorithm` to `OptimizationAlgorithm.bfgs` or `OptimizationAlgorithm.newton` to select another optimizer. Each returns the same named row for use with Laplace sampling. Newton requires 1 to 46,341 unconstrained parameters. Its dense Hessian can exhaust available memory at smaller sizes.

`options.maxHistorySize` controls how many recent inverse-Hessian updates L-BFGS retains. It defaults to five and must be positive for L-BFGS. A smaller history uses less memory. BFGS and Newton ignore this setting.

`options.initialStepSize` sets the first step L-BFGS or BFGS tries during line search. It defaults to `0.001` and must be finite and positive for those algorithms. Newton ignores this setting.

Optimization defaults to seed one, RNG stream ID one and at most 2,000 iterations. Set `options.rngId` to select a positive stream ID and `options.initRadius` to set the random initialization radius on the unconstrained scale (default `2.0`). A radius of zero initializes unspecified coordinates at zero. `options.threads` defaults to one. Set `options.refresh` to a positive interval for BFGS or L-BFGS iteration reports. Zero suppresses progress. Newton uses a fixed reporting cadence whenever logging is enabled.

The first two entries of `mode.values` are the log objective and Stan's numeric termination code. Inspect `mode.termination` to find which stopping criterion was met. For example, `OptimizationTermination.iterationLimit` (code 40) means the row contains the last iterate after `maxIterations`. The remaining entries are flattened constrained outputs, including transformed parameters and generated quantities.

For BFGS and L-BFGS, the following finite, positive tolerances control termination. Stan scales both relative tolerance settings by double-precision machine epsilon. Newton uses its own fixed objective-change criterion and ignores these five settings.

| Optimizer setting | Default |
| --- | ---: |
| `objectiveTolerance` | `1e-12` |
| `relativeObjectiveTolerance` | `1e4` |
| `gradientTolerance` | `1e-8` |
| `relativeGradientTolerance` | `1e7` |
| `parameterTolerance` | `1e-8` |

By default, optimization finds a mode of the density on the constrained parameter scale. Set `options.jacobian = true` to include the log Jacobian of the transformation from unconstrained to constrained parameters. For a positive `theta ~ lognormal(0, 1)`, the default returns `theta` near `exp(-1)`. With the adjustment, the density of `log(theta)` has its mode at zero, so the returned `theta` is near one. Both runs report parameters on their original constrained scale.

## Laplace approximation

Pass the optimizer result from the same model and data to `laplaceSample`. Stan builds a Gaussian approximation in unconstrained space using the mode's Jacobian setting and transforms the draws back to the constrained scale. Use a local maximum with a negative-definite Hessian. An optimizer result that reached its iteration limit may need further optimization first.

```d
auto approx = model.laplaceSample(mode, 4000, 987); // draw count, RNG seed
assert(approx.shape == [1, 4000, 3]);               // normal model
assert(approx.names == ["log_p__", "log_q__", "theta"]);
double firstTheta = approx[0, 0, 2];
```

The defaults are 1,000 draws, seed one and one requested thread. The leading dimension is one for compatibility with `Draws`. Each row starts with the unnormalized target and approximation log densities, followed by the model outputs. Stan's dense Hessian requires memory quadratic in the number of unconstrained parameters.

If you already know the mode, pass an in-memory JSON object containing the model's constrained parameters and an explicit Jacobian setting. For the normal model with `mu = 2.5`:

```d
LaplaceOptions settings;
settings.draws = 100;
settings.calculateLp = false;
auto approx = model.laplaceSample(`{"theta":2.5}`, false, settings);
```

With `calculateLp = false`, Stan skips evaluating the target log density at each draw. The `log_p__` column contains NaN and `log_q__` still contains the approximation log density. JSON modes require no transformed parameters or generated quantities. The caller must supply a mode for the receiving model, data and chosen objective. Both mode forms accept `LaplaceOptions`, including `seed`, `threads` and `refresh`.

Use `auto fit = model.laplaceSampleWithHessian(mode, 4000, 987);` to receive the same draws in `fit.draws` and a D-owned Hessian in `fit.hessian`. With `p = model.numFreeParams`, this is a `p × p` matrix in column-major order. Entry `fit.hessian[column * p + row]` is the second derivative of the log objective at the mode with respect to unconstrained coordinates `row` and `column`. The objective includes the parameter-transform Jacobian adjustment when the optimizer result or explicit JSON-mode argument selects it. Only this opt-in call allocates the additional D matrix.

## Reading draws by name

`Draws` uses zero-based chain and saved-row indices. Look up an exact flattened name with `fit.columnIndex("grid.2.1")`, or read one value with `fit[chain, row, "grid.2.1"]`. The lookup scans the names in output order and throws for an absent name. For repeated positional reads, look up the column once.

```d
// Take a view of theta in the second chain of the NUTS example above.
auto theta = fit.posteriorColumn(1, "theta");
assert(theta.length == settings.draws);
double firstPosteriorTheta = theta[0];
```

`chainValues(chain)`, `warmupValues(chain)` and `posteriorValues(chain)` return flat slices of consecutive rows, each with `fit.shape[2]` columns. A named posterior column is a strided Phobos range. These views share the draw buffer, remain usable after `Model.close()`, and allow writes through mutable results. A chain with no saved warmup has an empty warmup slice.

Construct a result over an existing D buffer with `Draws(values, names, shape, savedWarmup)`. Construction checks the dimensions, name count and warmup boundary. The four descriptors are read-only. To replace a descriptor, assign a newly constructed `Draws`. Element writes such as `fit.values[i] = x` still update the shared storage.

When migrating a brace initializer, pass its fields to the constructor in the same order. For immutable draws, qualify the constructor too, for example `auto fit = immutable Draws([1.0], ["theta"], [1, 1, 1]);`. Draws constructed over local arrays and their views may be used for the lifetime of those arrays.

## Viewing draws with Mir

The [Mir example](examples/mir-draws/source/columns.d) uses `fit.values.sliced(fit.shape)` to view the existing array as chains, saved draws and columns. Selecting one chain and a named column from `fit.savedWarmup` onward gives a posterior series with a stride of `fit.shape[2]` doubles. Writes through this view update the original draws. Only the example depends on mir-algorithm.

Run the layout test with `dub test --root=examples/mir-draws`. To sample the normal model and print each chain's posterior mean, use the normal example command for your platform below with `--root=examples/mir-draws`.

## Interrupts

During sampling, catch `StanException` and check `category == 2` to recognize a user interrupt. Local integration tests sent SIGINT on Ubuntu/WSL and programmatically generated Ctrl+C and Ctrl+Break events in private native Windows consoles. For each event, single-chain and parallel two-chain runs restored the application's prior handler and allowed another run on the same model. The Python interrupt test driver builds a test model in a temporary directory and runs each case in a child process with a timeout. Use a writable temporary path without spaces, as for other TinyStan builds.

## Build the D library

Use DUB and an ImportC-capable compiler with D frontend 2.112.0 or later and its C preprocessor. DStan imports the TinyStan header directly. Ordinary library builds and unit tests need only that D toolchain.

```sh
dub build
dub test
```

To read the API reference, run `dub build --build=docs` from the DStan repository root and open `docs/package.html`.

## Use DStan from your own DUB project

Once v0.1.0 is available on the DUB registry, add `"dstan": "0.1.0"` to the `dependencies` object in your application's `dub.json` and run `dub build --arch=x86_64` to fetch and build it. During release preparation, use the local checkout recipe below. [Proposed v0.1.0 release notes](docs/releases/v0.1.0.md)

With `dstan/` and your application directory side by side, put the following `dub.json` in the application directory.

```json
{
    "name": "stan-example",
    "targetType": "executable",
    "dependencies": {"dstan": {"path": "../dstan"}}
}
```

Copy the example to `source/app.d` and the model to `normal.stan` in your application. Run `dub build --arch=x86_64 --skip-registry=all` from that directory. The path dependency supplies `import dstan`, including the TinyStan C headers. [Example source](examples/normal/app.d) · [Normal model](tests/models/normal.stan)

After setting up TinyStan as described below, run `dub run --arch=x86_64 -- normal.stan` in the application directory. On native Windows, use `dub run --arch=x86_64 -- normal.stan $tbb $mingw` to pass the two DLL directories. The example closes the model before computing the mean of the named posterior column.

## Build and run on Linux

Install GNU Make and a C++17 toolchain. Set `TINYSTAN` to the extracted TinyStan directory containing `Makefile`, `src/version.hpp` and `stan/lib/stan_math`. On first use, Make fetches stanc3 with `curl` if the executable is missing. [TinyStan download and build paths](#run-your-first-model)

```sh
export TINYSTAN=/absolute/path/to/tinystan-0.3.3
dub run --root=examples/normal -- "$PWD/tests/models/normal.stan"
dub run --root=tests/integration -- "$PWD/tests/models"
python3 tests/interrupt/run.py tests/integration/dstan-integration
```

`CompileOptions.root` takes precedence over `TINYSTAN`. Otherwise DStan looks in `.tinystan/tinystan-0.3.3` under your home directory (the user profile on Windows). Set `CompileOptions.make` or `MAKE` to select GNU Make. With empty `stancArgs`, compilation inherits `STANCFLAGS` from Make, including settings in `make/local`. A nonempty `stancArgs` replaces that setting. DStan supplies the TinyStan root as an include search directory by default.

If Make cannot start, check `make --version` or set `CompileOptions.make` to the executable path. If Make starts and the build fails, DStan reports its arguments, exit status and combined compiler output. An incomplete source archive can produce `No rule to make target 'src/tinystan.d'` because the Stan Math rules generate that file. Check for `stan/lib/stan_math/make/dependencies` in the extracted release, or verify the `STAN` and `MATH` paths if you override them.

### Rebuilding a model in a running process

DStan asks Make to retranslate a model whose source contains `#`, so edits to nested Stan includes take effect on the next compilation. This also rebuilds a model containing `#` in a comment or string. Other models use Make's timestamp checks. A change to compiler flags alone can leave an existing target up to date.

Give each revision a fresh source basename or stage its model sources in a fresh directory. With the two sources saved as `v1/fit.stan` and `v2/fit.stan`, the following loads both revisions in one process and enables stanc optimization for the second build.

```d
auto first = Model(compileModel("v1/fit.stan"), "{}");
CompileOptions revised;
revised.stancArgs = ["--O1"];
auto second = Model(compileModel("v2/fit.stan", revised), "{}");
```

Supply revision-specific include directories with `--include-paths` in `stancArgs` or `make/local`. Use absolute paths with forward slashes since Make runs in the TinyStan installation. Keep each library at its own path while using it. Windows can lock a loaded DLL, and on Linux the loader can return an earlier model even after `Model.close()`. To rebuild and reuse the original path, exit the process first and rebuild the affected targets. Keep Windows and Linux outputs separate. When changing the C++ toolchain, architecture or flags used to build shared TinyStan dependencies, use a separately built TinyStan installation or rebuild the affected dependencies too.

## Native Windows

Extract TinyStan and w64devkit, install Git for Windows, and adjust the paths in the PowerShell commands below to match your installation. [TinyStan download and build paths](#run-your-first-model) · [w64devkit 2.11.0](https://github.com/skeeto/w64devkit/releases/tag/v2.11.0)

The native x64 integration passed with LDC 1.43.0, portable w64devkit 2.11.0 (MinGW-w64 GCC 16.2.0), and Git for Windows' MSYS shell for Make recipes. The D executable loads the resulting PE DLL with the upstream `_model.so` suffix. Supply explicit DLL directories for TBB and the MinGW runtime. They are independent of the tool PATH used during compilation.

```powershell
$env:TINYSTAN = 'C:/stan/tinystan-0.3.3'
$mingw = 'C:/tools/w64devkit/bin'
$env:PATH = "$mingw;$env:PATH"
$env:MAKEFLAGS = 'SHELL=C:/Progra~1/Git/usr/bin/sh.exe O=1'
$tbb = "$env:TINYSTAN/stan/lib/stan_math/lib/tbb"
dub run --root=examples/normal -- "$PWD/tests/models/normal.stan" $tbb $mingw
dub build --root=tests/integration
python tests/interrupt/run.py tests/integration/dstan-integration.exe $tbb $mingw
```

Adjust the shell path to your Git installation. With the portable toolchain's default shell, the pinned TBB build failed at runtime-version detection. A previously compiled library can be loaded from a path containing spaces. The model path and DLL directories accept either slash direction. WSL uses the Linux setup and produces an ELF shared object.

## Validation and licensing

Core unit tests passed on Ubuntu/WSL x86-64 and native Windows x64 with DMD 2.112.0, DMD 2.114.0 and LDC 1.43.0. Both platforms also passed the ABI fixtures and real-model integration with LDC 1.43.0.

A standalone DUB application built and sampled locally on both platforms with each of those three compilers. It uses only a path dependency on DStan, checks the error for missing model data, then reads a named posterior column after closing a successfully sampled model. With the TinyStan environment configured, run `python3 tests/consumer/run.py --compiler ldc2` on Ubuntu or `python tests/consumer/run.py --compiler ldc2 $tbb $mingw` on Windows. Use `--build-only` for the D-only build on either platform.

The loader requires both TinyStan 0.3.3 and embedded Stan 2.39.0. DStan's buffer limits and checks for incomplete native output are qualified against this pair. When a NUTS chain returns without writing its final requested draw, DStan raises an exception, including for reused caller-provided storage. A failed call may have written part of that storage.

On Ubuntu/WSL x86-64 with LDC 1.43.0 and TinyStan 0.3.3, the single-path Pathfinder integration test compared all 100 draws from the structured model with TinyStan Python using the same compiled library and seed.

The Ubuntu/WSL integration run with LDC 1.43.0 and TinyStan 0.3.3 verified modes from all three optimizers for a correlated normal, all four Hessian entries, and identical Laplace draws with and without Hessian output at the same seed.

The normal-model fixture targets a posterior mean of 2.5 and standard deviation of 1. Integration checks both allocation paths, multiple loaded models, generated quantities, diagnostics, loader errors and resource lifetimes. The optional Python 0.3.3 reference compares the same compiled model and settings. Commands for the ABI fixtures and Python comparison are in the [CI workflow](.github/workflows/test.yml).

DStan contributors license their original contributions under BSD-3-Clause to the extent they hold copyright in them. The two bundled TinyStan C headers retain the Stan Developers’ copyright and their own BSD-3-Clause notice. [DStan license](LICENSE) · [TinyStan notice](source/dstan/internal/TinyStan-LICENSE.txt)

See the [architecture](docs/architecture.md), [roadmap](docs/roadmap.md) and [v0.1.0 release checklist](docs/release-checklist.md).
