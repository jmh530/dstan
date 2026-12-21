# DStan user manual

The examples use the normal model from [Getting started](getting-started.md). Each inference example starts with a loaded `Model` and shows the settings for one method.

- [Sample with NUTS](#nuts-sampling) or [supply native D data](#native-d-input).
- [Run Pathfinder](#pathfinder), [optimize a model](#optimization) or [draw a Laplace approximation](#laplace-approximation).
- [Read draws by name](#reading-draws-by-name), [use Mir](#viewing-draws-with-mir) or [handle an interrupt](#interrupts).
- [Configure model compilation](#configure-model-compilation), [enable precompiled headers](#precompiled-headers) or [rebuild a model in a running process](#rebuilding-a-model-in-a-running-process).

## NUTS sampling

To sample two chains in your own DUB application, pass the normal model path as the first command-line argument. Inside `main(string[] args)`, `args[1]` holds the model path and `args[2 .. $]` holds any Windows DLL directories. [DUB project setup](getting-started.md#use-dstan-in-your-own-project)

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

### Chains and threads

Chains and threads both default to one. Chain IDs start at `settings.firstChainId` (default one) and increase by one. With the same seed and initialization, giving a standalone chain its original ID reproduces its RNG stream. The last ID must fit in a positive 32-bit unsigned integer. Set `settings.refresh` to a positive iteration interval for Stan progress messages. Zero keeps progress output off. A negative value enables TinyStan's informational and warning messages while suppressing iteration reports.

Set the desired thread count on the first inference call using a model library. TinyStan 0.3.3 initializes a persistent Stan thread pool, so a later request can leave the original limit in effect. Use a fresh process when you need a different limit. A threaded build accepts a positive count or `-1` for the available cores.

Set `settings.saveWarmup = true` to include warmup draws. Within each chain, `fit.savedWarmup` is the index of the first posterior row. With 1,000 warmup iterations and the settings above, the shape is `[2, 5000, 8]` and posterior rows start at index 1,000.

### Starting values

Set `settings.initialValues` to an array of in-memory JSON objects containing constrained parameter values. An empty array uses Stan's default initialization, one object applies to every chain, and one object per chain selects distinct starts in chain order. For the two-chain example, give each chain its own starting value.

```d
settings.initialValues = [`{"theta":-2}`, `{"theta":2}`];
auto initialized = model.sample(settings);
```

`settings.initRadius` defaults to 2.0. It controls random initialization of unspecified coordinates on the unconstrained scale. Set it to zero to initialize those coordinates at zero.

### Step size and metric

Set `settings.stepSize` to choose the initial NUTS step size for all chains. It defaults to `1.0` and accepts finite values greater than zero. Stan can adjust the step size during warmup.

Set `settings.metric` to choose the NUTS metric. During warmup, the default `Metric.diagonal` adapts a scale for each unconstrained parameter. `Metric.dense` adapts a full matrix to account for correlations and requires memory quadratic in the number of unconstrained parameters. `Metric.unit` keeps the identity metric and adapts only the step size.

The initial inverse mass matrix defaults to identity. To supply your own, set `settings.initialInverseMetric` to one contiguous block per chain, in chain order. For `p = model.numFreeParams`, each diagonal block contains `p` positive entries and each dense block contains a symmetric positive-definite `p × p` matrix flattened in column-major order. For example, with two chains and two unconstrained parameters, `[0.5, 2.0, 1.5, 0.75]` supplies diagonal entries `[0.5, 2.0]` to the first chain and `[1.5, 0.75]` to the second. Repeat the block for each chain to share a metric. Leave the slice empty for `Metric.unit`.

Set `settings.adaptDelta` to choose the target average acceptance probability (default `0.8`, strictly between zero and one). Set `settings.adapt = false` to keep the configured nominal step size and initial metric fixed. Warmup and `saveWarmup` still apply, and Stan ignores `adaptDelta` in this mode.

During adaptation, `adaptGamma` (regularization scale, default `0.05`), `adaptKappa` (relaxation exponent, `0.75`) and `adaptT0` (iteration offset, `10.0`) must be finite and positive. With adaptation disabled, Stan ignores these settings and the metric schedule.

For diagonal or dense adaptation, `initBuffer`, `window` and `termBuffer` specify the initial fast interval, first slow interval and terminal fast interval in warmup iterations. Defaults are 75, 25 and 50. Stan skips metric estimation for fewer than 20 warmup iterations. For an explicit metric schedule, use a positive window and fit all three intervals within warmup. With an oversized schedule, Stan 2.39.0 can leave the metric at its initial value even though it logs a schedule adjustment. Unit metrics ignore these intervals.

### Save and reuse tuning values

Use `sampleWithAdaptation` to keep the final tuning values alongside the draws. It requires adaptation to be enabled and works with warmup draws discarded. For example, to reuse just the learned metric on the same model with the same chain count, pass the learned metric to the next call.

```d
auto fit = model.sampleWithAdaptation(settings);
auto finalStepForFirstChain = fit.stepSizes[0];
settings.initialInverseMetric = fit.inverseMetric;
settings.adapt = false;
auto fixed = model.sample(settings);
```

`fit.draws` has the usual chain, draw, and column layout. `fit.stepSizes` holds one final nominal step size per chain. `fit.inverseMetric` uses the same per-chain layout as `initialInverseMetric` and is empty for the unit metric.

To reuse all three output buffers, call `model.sampleWithAdaptationInto(draws, stepSizes, inverseMetric, settings)`. Provide space for `model.requiredCount(settings)` draw values, one step size per chain, and one metric block per chain. Pass `null` for the unit metric. The method returns the number of draw values written. The written prefixes must be aligned, mutually disjoint and disjoint from the initial metric. Only these prefixes are written. A failed call can leave partial output.

### Trajectory length and jitter

Set `settings.stepSizeJitter` to vary the step size between trajectories. The default is `0.0` (disabled). For example, `0.25` allows up to 25% variation above or below the current nominal step size. DStan accepts finite values in `[0, 1)` because the Stan 2.39.0 sampler bundled with TinyStan 0.3.3 silently ignores exactly `1.0`. [Stan issue #3462](https://github.com/stan-dev/stan/issues/3462) tracks the intended upper bound.

Set `settings.maxTreeDepth` to cap tree growth for each NUTS transition. It accepts integers from `1` through `31` and defaults to `10`. A full depth-31 transition uses `2^31 - 1` leapfrog steps, the largest count Stan 2.39.0 can represent in its signed 32-bit counter. The sampler can stop earlier. The `treedepth__` diagnostic reports the depth reached on each transition.

### Reuse draw storage

For repeated fits with large outputs, allocate `new double[model.requiredCount(settings)]` once and pass the slice to `model.sampleInto(buffer, settings)`. The returned count is measured in doubles. Process the written prefix before the next call, which overwrites the same storage. A failed call can leave partial output. Use `model.sample(settings)` when you need to keep each fit's draws independently. The [normal-model benchmark](../benchmarks/normal/README.md) compares both approaches.

To reuse a compiled model, pass the path to its `_model.so` directly to `Model`. Model construction and sampling have separate seeds. The defaults use seed one for each.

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

TinyStan 0.3.3 supports one Pathfinder path through DStan. Setting `options.paths` above one raises an exception before inference, including when `threads = 1`. Stan 2.39.0's multi-path writer has a [shutdown data race](https://github.com/stan-dev/stan/issues/3464) in threaded builds. [Architecture notes](architecture.md#pathfinder)

Set `options.maxHistorySize` to the number of L-BFGS inverse-Hessian updates to retain (default five). `options.initialStepSize` sets the initial line-search step (default `0.001`). Both must be positive, and the step size must be finite.

Stan allocates two matrices with one row per unconstrained parameter and one column per history slot before the first iteration. Reducing `maxIterations` alone does not shrink these allocations. DStan rejects history settings that can require a matrix whose byte count exceeds `size_t.max`.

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

L-BFGS is the default. Set `options.algorithm` to `OptimizationAlgorithm.bfgs` or `OptimizationAlgorithm.newton` to select another optimizer. Each returns the same named row for use with Laplace sampling. Newton requires 1 to 46,341 unconstrained parameters. BFGS requires the byte count of its dense inverse Hessian approximation to fit in `size_t`. Both methods can exhaust available memory at smaller sizes.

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

Starting with DStan 0.3.0, `import dstan;` exposes DPosterior's `Draws`. DStan runs the model and supplies the draw buffer. DPosterior provides named views, summaries and diagnostics. The optional Mir adapter exposes multidimensional slices.

Using the [two-chain NUTS settings](#nuts-sampling), save warmup before sampling. With the default 1,000 warmup iterations, each chain now has 5,000 saved rows. The view `theta[0]` contains only the 4,000 sampling draws from chain zero.

```d
import posterior : summarizeDraws;

settings.saveWarmup = true;
auto fit = model.sample(settings);
auto theta = fit["theta"];
assert(theta.length == 2 && theta[0].length == 4000);
assert(theta[0][0] == fit[0, fit.savedWarmup, "theta"]);
auto summary = summarizeDraws(theta);
```

| Expression | What it reads |
| --- | --- |
| `fit["theta"]` | Sampling rows across chains, equivalent to `fit.sampling["theta"]` |
| `fit.warmup["theta"]` | Saved warmup rows, empty in each chain when warmup was discarded |
| `fit.all["theta"]` | Warmup followed by sampling within each chain |
| `fit[0, 0, "theta"]` | First saved value in chain zero, a warmup value in this example |
| `fit.posteriorColumn(1, "theta")` | Strided Phobos range over the second chain's sampling rows |
| `fit["x"].component(0)` | Sampling draws for `x.1` in the [structured model](../tests/models/structured.stan) |
| `fit["grid"].component(1, 0)` | Sampling draws for `grid.2.1` in that model |

### Vectors, matrices and selections

D indices start at zero. Flattened Stan names use one-based coordinates. For the [structured model](../tests/models/structured.stan), pass one component to a scalar summary or select a whole variable to summarize each component. The following example assumes `fit` comes from that model.

```d
import posterior : summarizeDraws;

auto first = summarizeDraws(fit["x"].component(0));
auto selected = fit.select("x", "total");
auto rows = summarizeDraws(selected);
assert(selected.names == ["x.1", "x.2", "total"]);
assert(rows[0].mean == first.mean);
```

Each result corresponds to the name at the same index. Reuse a selection for repeated analyses of the same columns. Calling `summarizeDraws(fit)` includes every column, including sampler diagnostics. See [DPosterior's analysis guide](https://github.com/jmh530/dposterior/blob/v0.1.1/docs/analysis.md#summaries-and-intervals) for quantiles, workspaces and diagnostic definitions.

Use `fit.columnIndex("grid.2.1")` for the numeric column index. A missing name throws. The first allocating NUTS fit builds the name index. Subsequent fits on the same model reuse it with independent buffers. Caller-buffer sampling skips index construction.

### Storage and lifetime

TinyStan stores columns together within each saved row, then rows within each chain. The three dimensions of `fit.shape` are chains, saved rows per chain and columns. `chainValues(chain)`, `warmupValues(chain)` and `posteriorValues(chain)` return flat slices of consecutive rows. A single column advances by `fit.shape[2]` doubles per row.

Views borrow the numerical storage and remain usable after `model.close()` for DStan-allocated results. Writing through a mutable `posteriorColumn` changes what other views of the same buffer read. To keep an independent snapshot of one chain's sampling values before overwriting the buffer, use `import std.array : array;` and `auto snapshot = fit.posteriorColumn(0, "theta").array;`.

### Reusing caller-owned buffers

Construct a result over an existing D buffer with `Draws(values, names, shape, savedWarmup)`. Construction checks the dimensions, name count and warmup boundary. The four descriptors are read-only. To replace a descriptor, assign a newly constructed `Draws`. Element writes such as `fit.values[i] = x` still update the shared storage.

For repeated NUTS fits with caller-owned storage, prepare one DPosterior layout for the model’s column order. Each binding borrows the written prefix. Finish reading its values before reusing the buffer.

```d
import posterior : DrawLayout, Statistic, summarizeDraws;
import std.stdio : writeln;
auto layout = DrawLayout(model.names);
auto buffer = new double[model.requiredCount(settings)];
auto warmup = settings.saveWarmup ? settings.warmup : 0;
foreach (seed; [321u, 322u])
{
    settings.seed = seed;
    auto written = model.sampleInto(buffer, settings);
    auto fit = layout.bind(buffer[0 .. written], settings.chains,
        warmup + settings.draws, warmup);
    auto moments = summarizeDraws!(Statistic.moments)(fit["theta"]);
    writeln(moments.mean);
}
```

When migrating a brace initializer, pass its fields to the constructor in the same order. For immutable draws, qualify the constructor too, for example `auto fit = immutable Draws([1.0], ["theta"], [1, 1, 1]);`. Draws constructed over local arrays and their views may be used for the lifetime of those arrays.

### Migrating from DStan 0.2.0

Keep `import dstan;` and existing calls to `fit[chain, row, name]`, `posteriorColumn` and `sampleInto`. Saved-row order and warmup offsets are unchanged. Rebuild DStan and its consumers together because `Draws` is now defined in `posterior.result`. DUB resolves DPosterior `~>0.1.1` through DStan. Add `import posterior : summarizeDraws;` where you need summaries.

When replacing a loop over `fit.posteriorColumn(0, "theta")`, use `fit["theta"][0]` to keep the same chain. Passing `fit["theta"]` to `summarizeDraws` includes all chains.

## Viewing draws with Mir

Add `dependency "dposterior:mir" version="~>0.1.1"` to your application's `dub.sdl` and import `posterior.mir`. Use `fit["x"].asSlice!1` for a vector or `fit["grid"].asSlice!2` for a matrix. Chain and iteration precede the component axes. Use `fit.asMir` for repeated scalar lookups.

The [Mir example](../examples/mir-draws/source/app.d) runs four chains and saves warmup. Its [column view](../examples/mir-draws/source/columns.d) uses `fit.asMir[name][chain]`. Selecting one chain and a named sampling column gives a posterior series with a stride of `fit.shape[2]` doubles. Writes through this view update the original draws. The optional adapter brings in mir-algorithm. The DStan core requires neither Mir nor an external FFT library.

The checkout's example extends the 0.3.0 table with Monte Carlo error, effective sample sizes and R-hat. Its five type 7 quantiles follow [RStan's default probabilities](https://mc-stan.org/rstan/reference/print.stanfit.html). For the normal model, four chains of 4,000 sampling draws each give the following output with seed 321.

```text
           mean   se_mean       sd     2.5%      25%      50%      75%    97.5%  ess_bulk  ess_tail    Rhat
theta      2.49    0.0127     1.00     0.53     1.82     2.49     3.17     4.47      6210      9947   1.001
lp__      -0.50    0.0073     0.70    -2.51    -0.67    -0.23    -0.05    -0.00      9289     11237   1.000
```

For `theta`, the posterior standard deviation (`sd`) is about 1. The Monte Carlo standard error of the estimated mean (`se_mean`) is about 0.013. The two ESS columns measure effective sample size in the bulk and tails. `Rhat` reports rank-normalized split R-hat with folding. An undefined statistic appears as `nan`. See [DPosterior's diagnostic definitions](https://github.com/jmh530/dposterior/blob/v0.1.1/docs/analysis.md#diagnostics).

Each row uses one call to `summarizeDraws` on a named sampling view. All rows reuse one `McmcWorkspace` and leave the draw order intact. The example includes the log posterior (`lp__`). It displays `x[1]` and `x[2]` for the correlated model. Use `x.1` and `x.2` for column lookup.

The NUTS section counts divergences and transitions reaching the maximum tree depth separately for each chain after warmup. These counts alone cannot establish convergence.

Run `dub test --root=examples/mir-draws` for the layout and summary tests. For the normal model, use the [tutorial commands](getting-started.md) with `--root=examples/mir-draws`. To summarize both `x.1` and `x.2`, keep the filename `correlated.stan` so the example selects the [two-parameter model](../tests/models/correlated.stan). From the repository root, use the same platform setup as the tutorial.

On Ubuntu or macOS, use the tutorial's temporary model directory.

```sh
cp tests/models/correlated.stan "$model_dir/"
dub run --root=examples/mir-draws --compiler="$dc" -- "$model_dir/correlated.stan"
```

On Windows, include the TBB directory.

```powershell
dub run --root=examples/mir-draws --arch=x86_64 "--compiler=$dc" -- "$PWD/tests/models/correlated.stan" $tbb
```

## Interrupts

During sampling, catch `StanException` and check `category == 2` to recognize a user interrupt. Local integration tests sent SIGINT on Ubuntu/WSL and programmatically generated Ctrl+C and Ctrl+Break events in private native Windows consoles. For each event, single-chain and parallel two-chain runs restored the application's prior handler and allowed another run on the same model. The Python interrupt test driver builds a test model in a temporary directory and runs each case in a child process with a timeout. Use a writable temporary path without spaces, as for other TinyStan builds.

## Configure model compilation

`CompileOptions.root` takes precedence over `TINYSTAN`. Otherwise DStan looks in `.tinystan/tinystan-0.3.3` under your home directory (the user profile on Windows). Set `CompileOptions.make` or `MAKE` to select GNU Make. With empty `stancArgs`, compilation inherits `STANCFLAGS` from Make, including settings in `make/local`. A nonempty `stancArgs` replaces that setting. DStan supplies the TinyStan root as an include search directory by default.

If Make cannot start, check `make --version` or set `CompileOptions.make` to the executable path. If Make starts and the build fails, DStan reports its arguments, exit status and combined compiler output. An incomplete source archive can produce `No rule to make target 'src/tinystan.d'` because the Stan Math rules generate that file. Check for `stan/lib/stan_math/make/dependencies` in the extracted release, or verify the `STAN` and `MATH` paths if you override them.

### Incremental model compilation

Set `CompileOptions.incremental` when you want to check Stan sources for changes between builds, especially models with nested includes. The default is `false`. This example uses a model that takes no data.

```d
CompileOptions options;
options.incremental = true;
auto library = compileModel("fit.stan", options);
auto model = Model(library, "{}");
```

Each call still runs Make and stanc. When the generated C++ and build settings match an existing revision, DStan returns its library path without compiling or linking again. A change to a nested include can produce a new revision even if the file timestamp is unchanged. A translation error fails the call. If only your data changed, reuse `library` directly.

Use GNU Make 4 or later, a writable TinyStan installation, and the standard TinyStan rules with a GCC or Clang toolchain. For models with a custom C++ header, use ordinary compilation. Keep the installation and native toolchain stable during builds. If you replace external headers, tools or dependencies in place, use a new build directory or clear the cache before rebuilding. See [how revisions are identified](architecture.md#from-stan-source-to-a-loaded-model).

The `.dstan` directory beside the source retains the generated header, object and library for each revision. Treat these files as trusted native code. DStan does not evict old revisions. To reclaim space, remove the directory only after all processes using those models have exited and no builds are running. A stopped build can leave a temporary directory there.

### Precompiled headers

If you build several models or frequently edit Stan code, TinyStan can precompile the C++ headers those builds share. TinyStan 0.3.3 leaves this off by default. If only your data changes, pass the existing library path directly to `Model` and skip compilation.

On [Ubuntu with GCC](release-checklist.md#precompiled-headers), preparing the header took 30 seconds and used about 875 MiB of disk space. Once it was ready, the median time to build the normal model in a fresh directory fell from 16.01 to 9.04 seconds. At that rate, about five builds that actually compile C++ would recover the setup time. The savings depend on the model and toolchain. Reopening a library or reusing a cached revision contributes no such savings.

Pass `PRECOMPILED_HEADERS=true` to Make through `CompileOptions.makeArgs`. This example also enables [incremental compilation](#incremental-model-compilation).

```d
CompileOptions options;
options.makeArgs = ["PRECOMPILED_HEADERS=true"];
options.incremental = true;
auto library = compileModel("fit.stan", options);
```

Keep passing the same options to `compileModel`. If you already supply other Make arguments, append the setting with `options.makeArgs ~= "PRECOMPILED_HEADERS=true";`. Omit the `incremental` assignment to use precompiled headers with ordinary builds.

| When you call `compileModel` with both settings | What happens |
| --- | --- |
| First build in an installation without a precompiled header | Make prepares the header in the writable TinyStan installation, then builds the model. |
| New model or edit that produces new C++ | The compiler can reuse the shared header while compiling the new revision. |
| Unchanged or reverted source with a matching cached revision | DStan runs Make and stanc, then reuses the library without compiling or linking it again. |

The header belongs to the TinyStan installation. Clearing a model's `.dstan` directory leaves it in place. Keep the compiler and build flags consistent across models. GCC can still find a compatible header after you stop requesting it through Make. For a clean comparison, use separate installations and [verify header use with GCC](../benchmarks/compile/README.md#verify-header-use-with-gcc).

### Rebuilding a model in a running process

With ordinary compilation, DStan asks Make to retranslate a model whose source contains `#`, so edits to nested Stan includes take effect on the next compilation. This also rebuilds a model containing `#` in a comment or string. Other models use Make's timestamp checks. A change to compiler flags alone can leave an existing target up to date.

When only the data changes, keep the path returned by `compileModel` and pass it directly to each new `Model`. This skips Make and avoids repeated compilation for sources with includes. The [compilation benchmark](../benchmarks/compile/README.md) measures both paths.

Give each revision a fresh source basename or stage its model sources in a fresh directory. With the two sources saved as `v1/fit.stan` and `v2/fit.stan`, the following loads both revisions in one process and enables stanc optimization for the second build.

```d
auto first = Model(compileModel("v1/fit.stan"), "{}");
CompileOptions revised;
revised.stancArgs = ["--O1"];
auto second = Model(compileModel("v2/fit.stan", revised), "{}");
```

Supply revision-specific include directories with `--include-paths` in `stancArgs` or `make/local`. Use absolute paths with forward slashes since Make runs in the TinyStan installation. Keep each library at its own path while using it. Windows can lock a loaded DLL, and on Linux the loader can return an earlier model even after `Model.close()`. To rebuild and reuse the original path, exit the process first and rebuild the affected targets. Keep Windows and Linux outputs separate. When changing the C++ toolchain, architecture or flags used to build shared TinyStan dependencies, use a separately built TinyStan installation or rebuild the affected dependencies too.

## Generate the API reference

Run `dub build --build=docs` from the repository root and open `docs/package.html` for the public declarations and examples.
