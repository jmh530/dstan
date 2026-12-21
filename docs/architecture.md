# How DStan runs a model

A D application imports `dstan`. Three public types and functions describe most of the journey from source to draws. `compileModel` builds a native library from a Stan file. `Model` owns one instance of that model and runs inference. `Draws` gives the application access to the resulting numbers after inference finishes. For a worked example, see [Getting started](getting-started.md).

## From Stan source to a loaded model

Compilation and loading are separate steps. `compileModel` runs TinyStan’s Makefile and returns the library path. A failed build reports the command arguments, exit status and combined compiler output. If the application already has the library, it can pass its path straight to `Model`. Model libraries execute native code in the application process, so their sources, binaries and build flags must be trusted.

Give each revision loaded in one process its own path. Ordinary builds use Make's timestamps and can reuse a model after a change of flags. The operating system can also keep an old library mapped after the model closes. Separate build directories let two versions run side by side. [Rebuilding a model](manual.md#rebuilding-a-model-in-a-running-process)

[Incremental builds](manual.md#incremental-model-compilation) run stanc on the original source and use a separate directory for each revision. A temporary Makefile requests the same library target as the native build. Its recipes record the translation, compilation and link settings on the header, object and library targets respectively. Static pattern rules match TinyStan's target patterns so private flags that depend on the model stem (`$*`) resolve consistently. Make builds the shared prerequisites, including the optional precompiled model header, before DStan reads their metadata.

The SHA-256 key covers the generated header, build rules and paths, arguments, selected environment settings, C++ compiler versions and targets, and the names, byte sizes and modification times of stanc and shared build inputs. The generated header incorporates the Stan compiler version and the results of resolving includes. This assumes a stable TinyStan installation. The key does not track every transitive C++ header or arbitrary changes to external build tools.

When TinyStan declares a [precompiled header](manual.md#precompiled-headers) as a prerequisite, its path, size and modification time contribute to the revision key. Rebuilding that shared header can therefore cause a cache miss even when the Stan source is unchanged. The Ubuntu x86-64 tests verified that GCC used the header and that an unchanged second call reused the model library.

Incremental callers serialize within a process and take a file lock on `.dstan.lock` in the TinyStan installation. Different models can share native prerequisites. A miss compiles and links in the staging directory under `.dstan`, then renames that directory to the revision key. Failed builds leave published libraries alone. A terminated process can leave an unpublished staging directory, which subsequent calls ignore. Leave the lock file in place and coordinate ordinary Make builds and edits to the installation separately.

On native Windows x64, Ubuntu x86-64 under WSL and Apple silicon, the integration suite checked concurrent first builds, changes to nested includes with preserved timestamps, invalid includes earlier in the search path, and simultaneous use of two revisions. The suite also verified that changing global C++ flags or private flags on the object or library target selects a new revision. The [compilation benchmark](../benchmarks/compile/README.md) compares elapsed time and retained file sizes.

The D compiler imports TinyStan’s two vendored C headers. The private loader derives function-pointer types from those declarations and checks the library’s versions before resolving inference functions. The supported pair is TinyStan 0.3.3 and Stan 2.39.0. Each open library has its own function addresses and allocator. POSIX resolves symbols locally and eagerly. Windows uses absolute wide-character paths and briefly serializes registrations of DLL directories. Runtime dependencies must stay available while the model is open.

## Ownership and threading

Keep a `Model` local to one thread and finish active calls before closing it. The owner disables copying. Calling `close()` destroys the foreign model before releasing the library, and calling it again is safe. Scope exit also cleans up a local owner when an exception unwinds the stack. DStan copies output names and error messages while the model is still open and frees each native error through the library that created it.

`toStanJson` writes native D data into a string using Phobos. It checks that nested arrays are rectangular and writes matrices row by row. TinyStan parses the completed text. DStan keeps inputs and buffers alive until the native call returns. Model construction has its own seed because transformed data can use randomness before inference starts.

NUTS, optimization, Laplace and Pathfinder acquire the same private lock because Stan temporarily installs a process-wide interrupt handler. Chains within one sampling call can still run in parallel. Applications embedding another Stan interface must coordinate its calls too. An interrupt during sampling raises `StanException` with category 2. The integration tests cover SIGINT on Ubuntu and on macOS running on Apple silicon, as well as Ctrl+C and Ctrl+Break in native Windows consoles. Each test samples again with the same model after the interrupt. Console-free Windows hosts remain untested.

Set the thread limit on first use. Stan Math initializes a persistent TBB thread pool, and another active TBB control can lower its limit. On Windows, DStan keeps the model’s TBB runtime DLL loaded until process exit for multi-chain or multi-threaded calls so workers can finish safely after the model closes.

## What a draw contains

Picture one table per chain. Each saved iteration is a row. In NUTS, the first seven columns are diagnostics and the rest hold flattened model outputs in Stan’s order. For example, the Stan element `grid[2, 1]` appears under the name `grid.2.1`. These labels support exact lookup but cannot tell you whether the original declaration was a matrix or an array of vectors.

All tables occupy one contiguous D array. The offset is `(chain * savedDraws + draw) * columns + column`. Saved warmup comes first in each chain. A single chain is a contiguous slice, while successive values of one parameter are one row width apart. This layout lets Phobos ranges and optional Mir views borrow the same storage.

DStan re-exports `Draws` from the Phobos-only core of DPosterior. The first allocating NUTS fit builds an index of names and rectangular groups. The model retains this index for later NUTS fits without retaining earlier observations. Laplace and Pathfinder build their own indexes because they have different diagnostic columns. Each result's sampling, warmup and Mir views share its index and borrow its numerical storage. Caller-buffer methods retain their original storage contract.

See [Reading draws by name](manual.md#reading-draws-by-name) for the public API and [shared Draws checks](release-checklist.md#shared-draws-integration) for the integration results.

## Checks at the native boundary

DStan checks sizes before passing a pointer to TinyStan and checks completion when it returns. These checks depend on the pinned implementation. Expand a method below for the constraints that matter when changing its binding.

<details>
<summary>NUTS and adaptation</summary>

Stan 2.39.0 can log a step-size initialization error and return from adaptive NUTS before writing a chain. TinyStan can then return success. DStan places NaN in the final saved row's `divergent__` slot in each chain before dispatch and checks it after a successful return. The pinned writer appends complete rows, and that diagnostic is boolean. This detects unwritten rows even in reused storage with O(chains) work and no extra output allocation. All NUTS metrics require the unconstrained dimension to fit TinyStan's signed integer conversion.

Metric sizing uses the unconstrained parameter count reported by the loaded model. TinyStan 0.3.3 squares that count in a signed 32-bit integer for a dense metric, even with null metric input and output buffers. DStan rejects dense sampling above 46,340 unconstrained parameters before allocating draws or entering the sampler. Available memory can limit dense sampling at much smaller sizes.

The initial inverse metric borrows one contiguous input block per chain. DStan validates the exact length, alignment, finite entries and separation from the writable draw prefix, then roots the input for the synchronous call. Empty input passes a null pointer. TinyStan's per-chain readers copy the values into Stan during initialization. Stan validates diagonal positivity and dense symmetry and positive definiteness.

`sampleWithAdaptation` allocates separate D-owned buffers for posterior draws (and any saved warmup), final nominal step sizes, and diagonal or dense inverse metrics. The metric buffers use the same checked per-chain dimensions as metric input. Stan writes its structured tuning state after warmup even when warmup draws are discarded. TinyStan writes dense blocks in column-major order. DStan passes a null metric output for the unit metric and null tuning outputs for ordinary sampling. All output storage stays rooted through the synchronous call. A missing or invalid final step size in any chain causes the adaptation call to fail.

The flat index is `(chain * savedDraws + draw) * columns + column`. With saved warmup, `savedDraws` is the sum of warmup and post-warmup iterations per chain. `Draws.savedWarmup` records the first posterior row index in each chain. All seven diagnostic columns precede model outputs. TinyStan reports flattened constrained output names in output order, including transformed parameters and generated quantities. The number of unconstrained parameters cannot size this buffer. DStan checks capacity and the signed-int per-chain limit in upstream 0.3.3, and checks the total byte count across all chains before either allocation or a caller-buffer write.

`sampleInto` borrows exclusive, aligned storage for one call. Its private trusted bridge registers the local input and output pointers as a temporary GC scan range and removes it on exit. The upstream sampler writes synchronously and releases its writers before returning. An error can leave a partially written prefix. `sample` keeps a D-owned slice and copied names usable after model closure. TinyStan copies each Stan draw vector into that storage. The interface avoids result CSV, parsing and a subsequent full-buffer copy.

Adaptive NUTS uses dual averaging for step size and a window schedule for diagonal and dense metric updates. Stan 2.39.0 uses unsigned 32-bit sums and lookahead when doubling the slow window. DStan checks active schedules in wider arithmetic, including each doubling up to the final window. A representable schedule longer than warmup still takes Stan's short-warmup fallback. Unit metrics, disabled adaptation and warmup shorter than 20 skip the metric schedule checks.

`sampleWithAdaptationInto` uses the same synchronous native writer as the allocating overload. Only the checked prefixes of the three caller buffers are borrowed. No output pointers are retained, and a zero-length metric block passes null. Each chain's step size and last metric entry are marked before dispatch to detect missing structured output even in previously filled buffers.

</details>

<details>
<summary>Optimization and Laplace</summary>

Sampling and optimization share one process-wide DStan lock while TinyStan installs its interrupt handler. DStan validates the algorithm before calling TinyStan. L-BFGS (the default), BFGS and Newton default to one requested thread and write a single final row. The row width is two diagnostic columns plus the number of flattened model names returned by the library. Stan 2.39.0 writes the log objective and numeric stopping code first. `OptimizationResult.termination` interprets recognized codes and preserves the original value in `values[1]`. Both quasi-Newton algorithms accept five convergence tolerances. Newton uses its own fixed objective-change criterion. Its synchronous writer copies the complete row into a D-owned array, and DStan roots that array and the optional JSON initialization string until the call returns. The result remains usable after model closure.

Full BFGS uses a dense inverse Hessian. DStan checks that its square matrix fits in a buffer of doubles. Stan 2.39.0's L-BFGS optimizer keeps pairs of separately allocated vectors in a circular buffer (`stan/optimization/lbfgs_update.hpp`). DStan requires a positive history capacity. Pathfinder's check for a contiguous parameter-by-history matrix applies only to Pathfinder. These dimension checks do not guarantee that enough memory is available.

Newton requires a nonempty Hessian for Eigen's eigensolver. Stan 2.39.0's `grad_hess_log_prob` stores Hessian row offsets in signed 32-bit integers. For `p` unconstrained parameters, the last row starts at `(p - 1) * p`, which first exceeds `int.max` at 46,342. DStan checks both bounds before calling TinyStan.

Laplace sampling accepts a complete optimizer result or a constrained JSON mode and uses the same inference lock as NUTS and optimization. For an optimizer result, DStan checks the result names and width against the receiving model. The caller supplies a mode for the same model and data since matching column names alone cannot establish that provenance. TinyStan 0.3.3's header describes a minimum mode length based on constrained parameters, but its `unconstrain_parameters` implementation copies `num_params` doubles, including transformed parameters and generated quantities. DStan passes the full model-output portion after the two optimizer diagnostics and keeps that storage rooted until the synchronous call returns. For a JSON mode, TinyStan transforms the supplied parameters to unconstrained coordinates and the caller selects the Jacobian adjustment explicitly. This form also works with externally estimated modes. Both forms produce one contiguous row per draw with no warmup. Disabling target evaluation leaves NaN in `log_p__` and preserves the approximation density. Draw and Hessian buffers are allocated by DStan.

Stan computes a Hessian for both Laplace methods, so DStan checks that the square of the unconstrained parameter count fits in a buffer of doubles for either method. `laplaceSample` passes a null Hessian output pointer. `laplaceSampleWithHessian` allocates and roots the additional D-owned output through the call. Stan writes the Hessian of the selected log objective at the unconstrained mode before factoring its negative for sampling. TinyStan 0.3.3 routes the `Hessian` key to `io::filtered_writer` in `src/buffer.hpp`, whose matrix overload iterates columns on the outside and rows on the inside. DStan returns this column-major buffer directly.

</details>

### Pathfinder

For `p` unconstrained parameters and history capacity `m`, Stan 2.39.0 allocates two `p × m` matrices. The active history length `h` grows to at most `min(m, maxIterations)`. Stan factors `h × h` matrices and uses a `2h × p` workspace when `2h < p` or a dense `p × p` approximation otherwise. DStan checks each matrix's byte count before calling TinyStan. The checks bound individual allocations and make no guarantee about available memory.

DStan supports a single unresampled path. The multi-path writer in the pinned Stan release has a shutdown race, even with a single worker. Single-path inference has a different risk. If generated quantities fail late in a run, Stan can replay earlier draws and still report success. DStan checks the row count and target-density column before returning the result. [Supported Pathfinder options](manual.md#pathfinder)

<details>
<summary>Pathfinder writer and replay checks</summary>

Single-path Pathfinder passes one path and disables PSIS resampling, selecting TinyStan 0.3.3's single-path writer. The synchronous call shares the inference lock and roots the optional initialization string and D-owned output. Stan writes one row at a time with three diagnostics followed by the flattened model outputs, including generated quantities.

In a `STAN_THREADS` build, Stan 2.39.0's multi-path service constructs a `stan::callbacks::concurrent_writer` even when one worker is requested. Its background thread reads `continue_writing_` while `wait()` writes the same plain `bool` without synchronization. ThreadSanitizer on Ubuntu/WSL x86-64 reported the read at line 73 and the write at line 139 of [`concurrent_writer.hpp`](https://github.com/stan-dev/stan/blob/v2.39.0/src/stan/callbacks/concurrent_writer.hpp#L73) with only writer construction and `wait()`. The single-path service writes directly. DStan rejects `paths > 1` before calling TinyStan on this version, regardless of the requested thread count.

Stan 2.39.0 retains the draws used for its best ELBO (evidence lower bound) estimate. With `E = elboDraws` and `D = draws`, a successful path writes the first `min(E, D)` of those draws, then any remaining requested draws. Setting `calculateLp = false` skips target evaluation only for the additional draws. If `D > E`, a domain error during final output can cause Stan to append all `E` ELBO rows after writing as many as `D - 1` rows and report success. DStan therefore reserves `D + E - 1` rows per path in that case and `D` otherwise. For single-path calls it checks the path ID in the last requested row and the first spare row. The writer sets this column to the supplied path ID and unwritten storage contains NaN, so a short or overlong result raises an exception.

With the default 25 ELBO draws and a request of 50 output draws, an error on draw 26 can produce 25 original rows followed by the same 25 parameter draws. TinyStan's success status and the path IDs are identical to those of an ordinary 50-row result. DStan defaults `calculateLp` to `false` and checks that each additional row has NaN in `lp__`. Since Stan selects the retained ELBO block using the mean of its log-density ratios, a block with a NaN target density cannot be selected. A replay with the requested row count therefore puts a computed target density in the additional rows. DStan rejects `calculateLp = true` before inference when `D > E`, where enabling target evaluation would remove that distinction. When `D <= E`, Stan writes only retained ELBO draws and never enters the replay handler.

</details>

## What has been tested

The [0.3.0 candidate checks](release-checklist.md#dstan-030-preparation) passed on native Windows x64 and Ubuntu x86-64 under WSL with LDC 1.43.0. They covered the core and Mir example tests and both tutorial variants with a local DStan dependency and DPosterior 0.1.1 from DUB. The [published DUB package](release-checklist.md#published-versions) reproduced both tutorials on the same platforms.

Native Windows x64 and Ubuntu/WSL x86-64 passed the core and standalone consumer tests with DMD 2.112.0, DMD 2.114.0 and LDC 1.43.0. LDC also passed the C ABI fixtures and real-model suites on both platforms. The fixtures test the native argument and buffer contracts. Real models exercise compilation, loading, inference, interrupts and result access after closing a model. Ubuntu additionally compares output with TinyStan Python using the same compiled model.

On Apple silicon, the [0.3.0 integration run](https://github.com/jmh530/dstan/actions/runs/50866034818) passed the core tests, C ABI fixtures, normal-model tutorial and full real-model suite with LDC 1.43.0 and TinyStan 0.3.3. The SIGINT probe verified signal handler restoration and reuse of the same model with one and two workers. Intel Macs remain untested.

On Ubuntu, GDC 16.2 passed the core and ABI tests and the normal-model tutorial with a C11-preprocessed TinyStan header. See the [experimental GDC setup](ubuntu.md#experimental-gdc-16-setup).

[Release evidence](release-checklist.md) · [CI commands](../.github/workflows/test.yml)
