# DStan release checklist

## Published versions

The following releases are available from the [DUB registry](https://code.dlang.org/packages/dstan). They target TinyStan 0.3.3 with Stan 2.39.0.

| Tag | Commit | Changes |
| --- | --- | --- |
| [v0.1.0](https://github.com/jmh530/dstan/releases/tag/v0.1.0) | `7c7d797` | Initial release. See the [release notes](releases/v0.1.0.md). |
| [v0.1.1](https://github.com/jmh530/dstan/tree/v0.1.1) | `89c270c` | Added SIGINT recovery checks to the Apple silicon workflow and updated the README tutorial link. |
| [v0.1.2](https://github.com/jmh530/dstan/tree/v0.1.2) | `a99df28` | Fixed a GDC 16.2 runtime crash by using a dedicated inference lock. Added tests for the NUTS draw buffer and Laplace Hessian byte limits. Clarified maintainer and code generation credits. |
| [v0.2.0](https://github.com/jmh530/dstan/releases/tag/v0.2.0) | `e9fd6de` | Added opt-in incremental compilation, Mir example summaries and diagnostics, workspace size checks and benchmarks. See the [release notes](releases/v0.2.0.md). |
| [v0.3.0](https://github.com/jmh530/dstan/releases/tag/v0.3.0) | `66f4484` | Shared DPosterior draws, named views and a four-chain tutorial. See the [release notes](releases/v0.3.0.md). |

On December 13, 2026, separate clean DUB projects fetched 0.1.0 and 0.1.2 from the registry on Ubuntu x86-64 under WSL with LDC 1.43.0. Both built and ran the [standalone example](getting-started.md#use-dstan-in-your-own-project) with TinyStan 0.3.3. Each returned 4,000 draws and a posterior mean of 2.47669 for `theta`.

The v0.2.0 tag points to `e9fd6de`. All nine [Windows and Linux jobs](https://github.com/jmh530/dstan/actions/runs/49635919041) and the [Apple silicon workflow](https://github.com/jmh530/dstan/actions/runs/49643099520/job/152968689184) passed on that commit. On native Windows x64 with LDC 1.43.0, a clean application fetched the exact `0.2.0` dependency from DUB, built without TinyStan and ran the tutorial with TinyStan 0.3.3. It returned shape `[1, 4000, 8]` and a posterior mean of 2.47669 for `theta`.

On December 21, 2026, the v0.3.0 tag and DUB registry both identified `66f4484`. With LDC 1.43.0 on native Windows x64 and Ubuntu x86-64 under WSL, fresh applications with empty DUB homes resolved exactly DStan 0.3.0 and DPosterior 0.1.1. Both built with `TINYSTAN` unset and ran the tagged one-chain and four-chain tutorials with TinyStan 0.3.3. Both reproduced the [candidate results](#dstan-030-preparation).

## DStan 0.3.0 preparation

[Release notes](releases/v0.3.0.md) · [Application setup](getting-started.md#use-dstan-in-your-own-project) · [Migration from 0.2.0](manual.md#migrating-from-dstan-020)

The [PR #66 workflow](https://github.com/jmh530/dstan/actions/runs/50727801089) passed on `7a4eb7c`. Its tree matches `231ded6`, the base for these documentation changes.

On December 21, 2026, clean applications on native Windows x64 and Ubuntu x86-64 under WSL used the local DStan candidate via `{"path": "../dstan"}`. Each started with an empty DUB home and resolved DPosterior 0.1.1 as the only external core dependency. With LDC 1.43.0 and `TINYSTAN` unset, both applications built and the DStan core and Mir example unit tests passed. The optional example emitted deprecation warnings from mir-core 1.7.4 for `LLVM_version`.

Each platform compiled its own normal model with TinyStan 0.3.3. Both returned the same displayed results.

| Tutorial | Shape | Mean | Sample SD | R-hat | Bulk ESS | Tail ESS |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Original | `[1, 4000, 8]` | 2.47669 | — | — | — | — |
| Four chains | `[4, 4000, 8]` | 2.49181 | 1.0032 | 1.00051 | 6210.3 | 9947.13 |

The release notes example also ran against the Windows model and reproduced the four-chain summary. All 152 relative links in the README and documentation resolved.

The [shared Draws integration](#shared-draws-integration) has separate full-suite results. The [release preparation PR](https://github.com/jmh530/dstan/actions/runs/50849226117) passed on `822a7a6`. The squash merge `66f4484` had the same tree. All nine [Windows and Linux jobs](https://github.com/jmh530/dstan/actions/runs/50854425202) and the [Apple silicon workflow](https://github.com/jmh530/dstan/actions/runs/50866034818) passed on the tagged commit.

## Shared Draws integration

The core and Mir example use [DPosterior](https://code.dlang.org/packages/dposterior) `~>0.1.1`. Version 0.1.0 introduced `Draws`, `DrawLayout.bind` and `dposterior:mir`. Version 0.1.1 is the first BSD-3-Clause release. DStan re-exports its `Draws` type and uses the optional `dposterior:mir` adapter in the Mir example. Existing saved-row indexing and caller buffers retain their layout. The result type now belongs to `posterior.result`, so rebuild consumers together with DStan.

### Published DPosterior 0.1.1

On December 20, 2026, clean copies of the DStan draft on `dab59ec` resolved DPosterior 0.1.1 from DUB without a sibling checkout on Windows x64 and Ubuntu x86-64 under WSL. DMD 2.114.0 and LDC 1.43.0 passed the core and DIP1000 tests with `TINYSTAN` unset, built standalone consumers and passed the Mir example tests. Fresh selections contained only DPosterior for the core. The Mir example added mir-algorithm 3.22.5, mir-core 1.7.4 and silly 1.1.1.

With LDC 1.43.0 and TinyStan 0.3.3, both platforms passed the full integration suite, ran the standalone consumer with saved warmup and ran the normal and correlated models through the Mir example. The integration and example selections both resolved DPosterior 0.1.1 from the registry.

On Windows x64, DMD 2.112.0, the oldest DMD release in the CI matrix, passed the core, DIP1000 and Mir example tests. All eight DUB projects built with fresh selections from cached registry packages. Each selected DPosterior 0.1.1. Only the Mir example selected Mir.

### Earlier checkout checks

The following checks used the adjacent DPosterior checkout at `828da0d` on Windows x64 and Ubuntu x86-64 under WSL unless otherwise indicated.

- LDC 1.43.0 passed DPosterior core and Mir tests and the DStan Mir example tests. Both LDC and DMD 2.114.0 passed DStan core and DIP1000 tests with `TINYSTAN` unset and built standalone applications with empty DUB homes. DMD documentation link checks passed. The core graph contained DPosterior and excluded Mir and dfft.
- With LDC and TinyStan 0.3.3, both platforms passed the ABI fixtures and interrupt recovery checks with one and two workers. The four-chain Mir example reported a mean of 2.49 and sample standard deviation of 1.00 for the normal model across 16,000 post-warmup draws. The correlated model reported standard deviations of 1.00 and 1.40. Neither model had divergences or maximum depth hits. See the [allocation results](#shared-draws-on-local-dposterior).
- The full TinyStan 0.3.3 integration suite passed on both platforms with LDC. Both returned shape `[1, 4000, 8]`, mean 2.476691555006 and sample standard deviation 1.009324489816 for the normal model. The structured model checked warmup, flattened coordinates, shared metadata and independent buffers. After model closure a write through a borrowed column changed the pooled DPosterior mean for that fit alone.
- The LDC standalone consumer ran two chains with saved warmup on both platforms. After model closure it checked the posterior mean, R-hat, bulk and tail ESS and the offset of each posterior value. Ubuntu also passed the experimental GDC 16.2.0 core and standalone consumer build checks.
- In a separate Ubuntu copy with no sibling checkout, DUB resolved a locally registered snapshot of DPosterior. The core and Mir example tests passed with fresh selections. This exercised local package resolution only.

### Integration and documentation checks

The [PR #65 workflow](https://github.com/jmh530/dstan/actions/runs/50676445165) passed on `18fda7e`. The squash merge `0af75ac` has the same tree.

On Windows x64, DMD 2.114.0 passed the core tests with `TINYSTAN` unset. A temporary application using the local DStan checkout and cached DPosterior 0.1.1 ran the README, [four-chain tutorial](getting-started.md#summarize-four-chains) and [named draw examples](manual.md#reading-draws-by-name) against previously compiled TinyStan 0.3.3 models. The tutorial returned shape `[4, 4000, 8]`, mean 2.49181, sample standard deviation 1.0032 and R-hat 1.00051. The examples checked saved warmup offsets, vector selection, summary order and matrix indexing.

## Mir summary diagnostics after 0.3.0

On native Windows x64 and Ubuntu x86-64 under WSL, LDC 1.43.0 passed the core and Mir example unit tests with `TINYSTAN` unset. The optional example resolved DPosterior 0.1.1 without dfft. The row test checks the column order and compares a fit with saved warmup against the same two chains supplied directly without warmup. A second test uses two ascending chains of 12 draws each so bulk and tail ESS round to distinct values. Reversing the columns in a temporary Windows copy triggered the new assertion.

Both platforms ran the [normal and correlated examples](manual.md#viewing-draws-with-mir) with TinyStan 0.3.3, seed 321 and 16,000 post-warmup draws per model. No chain had divergences or maximum tree depth hits. The table shows the displayed precision.

| Platform | Parameter | Mean | MCSE of mean | SD | Bulk ESS | Tail ESS | R-hat |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Both | `theta` | 2.49 | 0.0127 | 1.00 | 6210 | 9947 | 1.001 |
| Windows | `x[1]` | 0.01 | 0.0137 | 1.00 | 5335 | 7574 | 1.000 |
| Windows | `x[2]` | 0.02 | 0.0192 | 1.40 | 5338 | 7412 | 1.000 |
| Ubuntu | `x[1]` | 0.01 | 0.0138 | 1.00 | 5294 | 7237 | 1.000 |
| Ubuntu | `x[2]` | 0.02 | 0.0194 | 1.40 | 5234 | 6931 | 1.001 |

## Future releases

### Release preparation PR

Complete these steps in one PR before recommending a tag. The tagged checkout should contain the instructions a user needs for that version.

- [ ] Write `docs/releases/vX.Y.Z.md` and link it from the README. Review changes since the previous tag, compatibility, licensing, platform coverage and known limitations.
- [ ] Update the DUB dependency in [Getting started](getting-started.md#use-dstan-in-your-own-project) and check the remaining references to the previous version. Preserve historical release notes and test results.
- [ ] Reconcile the README, platform guides, manual, architecture notes and this checklist with the candidate. State which platforms and features were tested and which remain unverified.
- [ ] Test the tutorial from a clean application using the candidate as a local path dependency. Check documentation links and record the results available during review. Leave registry verification pending until the version is available.
- [ ] Before merging, confirm that the pull request workflow passed for the latest revision of the release preparation PR. Recheck after every push and include the reviewed commit and passing run link in the handoff.

### Before tagging

- [ ] After merging the preparation PR, compare the proposed tag's tree with the reviewed tree. Resolve differences and stale instructions before recommending publication.
- [ ] Verify CI on the exact commit to tag, including the manual [Apple silicon workflow](../.github/workflows/macos.yml) for Apple silicon coverage. Report the commit, run links and any missing results in the release handoff. A queued or cancelled job provides no test evidence.

### Publication and verification

Obtain separate maintainer approval for each publication step.

- [ ] Tag the approved commit and verify the remote tag resolves to it.
- [ ] Publish the GitHub release using the reviewed notes.
- [ ] Confirm publication on DUB. Run the tagged tutorial with the documented version constraint, a fresh application and an empty DUB cache. Check `dub.selections.json` and the model output.
- [ ] Report the results in the release handoff. Add the tag, commit and publication evidence to [Published versions](#published-versions) in the next relevant PR.

## Completed checks

All eight Windows and Ubuntu CI jobs passed on `ac8590d`. Its source archive contained 53 files, including the DUB manifest, the DStan license, both TinyStan headers and their upstream notice. The manifest declares BSD-3-Clause and requires D frontend 2.112.0 or later. [Candidate CI run](https://github.com/jmh530/dstan/actions/runs/47452109359)

| What a user needs to do | What was verified |
| --- | --- |
| Build a D application before installing TinyStan | Core tests and a standalone DUB consumer passed with DMD 2.112.0 (minimum frontend), DMD 2.114.0 and LDC 1.43.0 on both platforms. |
| Compile and load a model | Both platforms built distinct revisions of the same model and loaded them together. Windows also loaded a model with an explicit runtime DLL directory and with spaces in the library path. |
| Supply data and read results | Native D data and per-chain initial values matched explicit JSON at the same seed. The consumer read named posterior draws after closing the model. |
| Use the supported inference methods | The LDC ABI and real-model suites passed on both platforms. Ubuntu compared saved output with TinyStan Python on the same model binary. Tests cover NUTS, optimization, Laplace and the supported single-path Pathfinder calls. |
| Interrupt sampling and use the model again | Ubuntu passed SIGINT checks. Native Windows passed Ctrl+C and Ctrl+Break checks. Each event was tested with one and two workers. |
| Install from a source package | A clean DUB home resolved the exact 0.1.0 dependency from the archive via `dub add-local`. The application built and sampled on both platforms. The archive contained the original license, upstream headers and notice, and no compiled artifacts. |

All eight hosted jobs passed at the platform qualification milestone. The later toolchain checks also compiled fresh normal models on Windows and Ubuntu. CI runs the core tests on Windows and Ubuntu with DMD and LDC, and the real-model suites on both with LDC. [Hosted CI run](https://github.com/jmh530/dstan/actions/runs/46417432545) · [Windows tools](windows.md) · [Ubuntu tools](ubuntu.md) · [macOS checks](macos.md)

## Constraints to carry into the release notes

- Keep Pathfinder to one path with importance resampling disabled. The bundled Stan has a multi-path writer race and a PSIS bounds issue. On a single path, the target-density check detects replayed output. Keep `calculateLp = false` when `draws > elboDraws`. [Replay issue](https://github.com/stan-dev/stan/issues/3463) · [Writer fix](https://github.com/stan-dev/stan/pull/3465) · [PSIS fix](https://github.com/stan-dev/stan/commit/28b5ccbbbf193dcad2b563f1b4515be857d96319)
- Pass the full model-output portion of a numeric optimizer row to Laplace sampling. Recheck the length contract when qualifying a TinyStan release containing the upstream fix. [TinyStan correction](https://github.com/WardBrian/tinystan/commit/4695d409ea95b333049738e08d39262e618c50bb)
- Retain the qualified version checks, build-path guidance, first-use thread limit and process-wide interrupt guidance. Verify both vendored headers and their notice together before qualifying another release. [Architecture](architecture.md)

## Where to find the evidence

The [manual Apple silicon workflow](../.github/workflows/macos.yml) checks the core tests and the normal-model tutorial with LDC 1.43.0 and TinyStan 0.3.3. During review, the workflow YAML and shell commands passed local syntax checks. The output check accepted the expected shape and mean and rejected an incorrect shape and an out-of-range, missing or NaN mean. On macOS 15.8.2 the core tests passed, and the arm64 application loaded the arm64 model library and returned shape `[1, 4000, 8]` with a posterior mean of 2.47669 for `theta`. [First Apple silicon run](https://github.com/jmh530/dstan/actions/runs/47445901312)

The SIGINT probe passed on Apple silicon and Ubuntu under WSL with LDC 1.43.0 and TinyStan 0.3.3. With both one and two workers, sampling reported interrupt category 2, the prior signal handler ran again, and a second fit on the same model succeeded. [Apple silicon SIGINT run](https://github.com/jmh530/dstan/actions/runs/47582244538)

The [manual Apple silicon workflow](../.github/workflows/macos.yml) now runs the C ABI fixtures and the full real-model integration executable. The workflow YAML and all seven shell blocks passed local syntax checks. On Ubuntu x86-64 under WSL with LDC 1.43.0, the Linux ABI fixtures, TinyStan 0.3.3 integration suite and SIGINT recovery with one and two workers passed.

The [Apple silicon integration run](https://github.com/jmh530/dstan/actions/runs/49027407737) passed at `2f80cb4` on macOS 15.8.3 with LDC 1.43.0, Apple Clang 17.0.0, GNU Make 4.4.1 and TinyStan 0.3.3. All four core test modules, the C ABI fixtures, the tutorial and the full real-model suite passed. With one and two workers, the SIGINT probe reported category 2, restored the prior signal handler and sampled again with the same model.

The getting-started tutorial, platform guides and user manual merged in [PR #39](https://github.com/jmh530/dstan/pull/39). The tree at merge commit `ba425db` matched the reviewed branch tip `407c54e`.

[PR #40](https://github.com/jmh530/dstan/pull/40) clarified the exact model library versions and the Windows x86-64 build target. The tree at merge commit `1be412c` matched the reviewed branch tip `2c16b3e`.

The implementation and test records are in the merged changes for [Windows loading](https://github.com/jmh530/dstan/pull/32), [draw access](https://github.com/jmh530/dstan/pull/33), [native input](https://github.com/jmh530/dstan/pull/34), [build revisions](https://github.com/jmh530/dstan/pull/35) and [external applications](https://github.com/jmh530/dstan/pull/36). The [CI workflow](../.github/workflows/test.yml) contains the commands for the ABI fixtures, real models, interrupt tests and Python comparisons.

The README uses a plain Markdown link for the getting-started tutorial. The DUB registry renders plain relative links correctly on the v0.1.0 package page. [Upstream renderer fix](https://github.com/vibe-d/vibe-inet/pull/24)

The Laplace ABI test checks the largest parameter count for which the Hessian byte count fits in `size_t`. At that limit the fixture returns one draw. At one parameter above it, both the draws-only and Hessian-returning calls reject the request. The core and ABI suites passed on native Windows x64 and Ubuntu x86-64 under WSL with LDC 1.43.0. The draws-only test also caught a change that limited the size check to calls that return a Hessian.

The NUTS draw-buffer test checks the largest chain count whose total byte count fits in `size_t` for a fixed number of draws and columns. It verifies the returned element count and rejects one more chain without allocating draws. All four core test modules passed on native Windows x64 and Ubuntu x86-64 under WSL with LDC 1.43.0 and `TINYSTAN` unset.

DStan now uses a dedicated inference lock. The core and ABI suites, including concurrent calls on separate models, passed with LDC 1.43.0 on Windows x64 and Ubuntu x86-64 under WSL and with DMD 2.112.0 on Ubuntu. The Ubuntu LDC real-model integration suite passed. With a temporary C11-preprocessed import, GDC 16.2 also passed the Ubuntu core and ABI suites and the normal-model tutorial. The previous lock on `typeid(Model)` crashed in GDC's runtime on entry to sampling.

DUB reports John Michael Hall as maintainer, and the README credits Codex with generating the implementation under his direction. All four core test modules passed on Windows with LDC 1.43.0.

With the documented C11 import setup, GDC 16.2 passed the core and ABI tests on Ubuntu x86-64 under WSL. The [Debian sid CI step](https://github.com/jmh530/dstan/actions/runs/48909687009/job/150421602516) also passed the core tests and built a fresh downstream consumer at `b14d20a`. A fresh DUB consumer built without TinyStan and sampled a real model with TinyStan 0.3.3. With `DSTAN_GDC_IMPORT_DIR` unset, the core tests and downstream consumer builds passed with LDC 1.43.0 on Windows and Ubuntu and with DMD 2.112.0 on Ubuntu.

The [normal-model benchmark](../benchmarks/normal/README.md) at `c3640d5` ran six times on Ubuntu x86-64 under WSL with LDC 1.43.0 and TinyStan Python 0.3.3, alternating which interface went first. All 60 measured fits used the same library, returned shape `[1, 4000, 8]` and agreed on the mean of `theta` (2.47669) within `1e-10`. Median setup plus first sample took 18.30 ms for DStan and 16.16 ms for Python. Subsequent samples took 12.94 ms and 13.52 ms respectively, with substantial overlap in timing ranges. Named column access and averaging together took 9.4 µs and 89.9 µs. These timings describe one machine and one small model.

With LDC 1.43.0 and `TINYSTAN` unset, all four core test modules and both [Mir example](manual.md#viewing-draws-with-mir) test modules passed on Windows x64 and Ubuntu x86-64 under WSL. The example used mir-stat 0.3.1. Tests checked warmup exclusion, per-chain counts, pooled statistics and preservation of draw order. On Ubuntu with TinyStan 0.3.3, the normal and correlated models each returned four chains with no divergences or maximum depth hits. Across 16,000 posterior draws per model the sample standard deviations were 1.0032 for `theta`, 1.0024 for `x.1` and 1.4046 for `x.2`.

The Mir example now prints the five default RStan quantiles, model and iteration details, and a final `lp__` row. The Ubuntu correlated-model run reported 16,000 post-warmup draws, with medians of 0.01 for `x[1]`, 0.02 for `x[2]` and -0.70 for `lp__`.

DStan checks the byte counts of Pathfinder history matrices and the full BFGS inverse Hessian approximation before inference. The ABI probe tests the largest representable history capacity for a fixed parameter count and the largest representable BFGS dimension. It verifies that DStan accepts each limit and rejects the next value without allocating large matrices. Unit tests cover sparse and dense Pathfinder workspaces and the effect of the iteration limit.

With LDC 1.43.0, core tests with `TINYSTAN` unset and the ABI suites passed on native Windows x64 and Ubuntu x86-64 under WSL. The real-model integration suite passed on Ubuntu with TinyStan 0.3.3. In separate Ubuntu builds, removing either size check caused the corresponding ABI assertion to fail. The probe passed with both checks restored.

The [buffer reuse benchmark](../benchmarks/normal/README.md) compared DStan `sample`, DStan `sampleInto` and TinyStan Python 0.3.3 on Ubuntu x86-64 under WSL with LDC 1.43.0 and an Intel Core Ultra 7 258V. Two series each covered five output shapes, six execution orders and five fits per method. All 900 measured fits passed the shape and mean checks. For each shape, the complete draw buffers had matching SHA-256 digests.

For 4,000 draws and 1,024 columns, median sampling times after the first fit were 34.97 ms with fresh DStan buffers, 17.31 ms with reuse and 18.45 ms with Python. Including setup and buffer preparation, the first fit took 36.02 ms, 37.17 ms and 22.42 ms respectively. The second series measured median peak resident memory of 100.3, 37.6 and 66.6 MiB using Linux `VmHWM` to avoid including the launcher's memory high-water mark. Only the first series supplied timings because machine load varied during the second. These measurements describe one machine and workload.

The ABI probe checks the last representable dense NUTS metric chain count and the next count on 64-bit targets. It also checks that L-BFGS accepts a history capacity that exceeds Pathfinder's contiguous matrix limit. The fixtures report large dimensions while using small buffers.

With LDC 1.43.0 and `TINYSTAN` unset, core and ABI tests passed on native Windows x64 and Ubuntu x86-64 under WSL. In isolated Ubuntu builds, reducing the metric limit by one chain and applying Pathfinder's matrix limit to L-BFGS each failed the corresponding test. The probe passed again with the original library.

The [compilation benchmark](../benchmarks/compile/README.md) ran in three separate processes on Ubuntu x86-64 under WSL with an Intel Core Ultra 7 258V, LDC 1.43.0 in release mode, TinyStan 0.3.3, stanc3 2.39.0, G++ 13.3.0 and GNU Make 4.3. Shared TinyStan dependencies were already built. Each run used a fresh Linux directory, one Make job, `O=3` and no precompiled headers.

| Operation | Observations | Median | Range |
| --- | ---: | ---: | ---: |
| Fresh plain model | 3 | 17.38 s | 12.48–18.65 s |
| Unchanged plain model | 21 | 264.19 ms | 162.76–489.56 ms |
| First model constructor | 3 | 1.32 ms | 1.09–2.76 ms |
| Subsequent constructors | 21 | 13.9 µs | 7.9–285.5 µs |
| Fresh include wrapper | 3 | 16.57 s | 9.65–23.51 s |
| Unchanged include wrapper | 3 | 11.88 s | 10.04–21.12 s |

All unchanged plain builds preserved the library timestamp. Every repeated include build advanced it. All constructor checks passed. Build times varied widely across runs, so these samples do not establish a speed advantage for either full build. Core tests passed with `TINYSTAN` unset on Ubuntu.

A separate single-run check of the instructions in a clean Ubuntu checkout also passed. Its first constructor took 12.92 ms, illustrating the variability of first opens. The table covers only the original three runs.

## Incremental model compilation

`CompileOptions.incremental` defaults to `false`. With it enabled, DStan translates the model on every call and publishes each compiled revision under a separate path in `.dstan`. The [manual](manual.md#incremental-model-compilation) covers requirements and cleanup.

Core tests and the TinyStan 0.3.3 integration suite passed with LDC 1.43.0 on native Windows x64 and Ubuntu x86-64 under WSL. Both integration runs exercised concurrent first builds, reuse, an edit to a nested include with its timestamp restored, an invalid higher-priority include, and two simultaneously loaded revisions. Each run checked cache invalidation and reuse for global C++ flags, private object compiler flags and private library linker flags. Windows used GNU Make 4.4.1 and w64devkit 2.11.0 with Git's shell. Ubuntu used GNU Make 4.3 and G++ 13.3.0. Windows DMD 2.114.0 core tests and Ddoc link checks passed. The Ubuntu ABI suite and standalone consumer build passed. The [Apple silicon suite](https://github.com/jmh530/dstan/actions/runs/49643099520/job/152968689184) also passed the incremental compilation tests on `e9fd6de`.

In a separate Ubuntu check, a linker flag selected by the model stem (`$(notdir $*)`) set the shared library's SONAME. Changing the setting from `first.so` to `second.so` produced a distinct cached library. `readelf -d` confirmed both names, and a third call reused the second revision.

The integration suite uses a small stand-in for the precompiled header prerequisite when precompilation is disabled. A separate Ubuntu run enabled `PRECOMPILED_HEADERS=true` in an isolated TinyStan installation with no existing precompiled header. The first call built the header and model. The next returned the same library path with its modification time unchanged.

In a separate Ubuntu experiment, a Make wrapper wrote a partial library and returned an error. A second run terminated the calling process during the simulated link. Neither attempt published a revision. A subsequent real build succeeded and the next call reused it.

The [compilation benchmark](../benchmarks/compile/README.md) ran twice per mode on Ubuntu under WSL on an Intel Core Ultra 7 258V. The second pair reversed the run order. Each run used a fresh model directory, prebuilt TinyStan 0.3.3 dependencies, LDC 1.43.0 in release mode, stanc3 2.39.0, G++ 13.3.0, one Make job, `O=3` and precompiled headers disabled.

| Operation | Observations per mode | Default median | Incremental median |
| --- | ---: | ---: | ---: |
| Fresh plain model | 2 | 13.15 s | 20.54 s |
| Unchanged plain model | 14 | 246 ms | 346 ms |
| Fresh include wrapper | 2 | 16.68 s | 17.18 s |
| Unchanged include wrapper | 2 | 13.43 s | 368 ms |
| Wrapper after editing the included file | 2 | 13.74 s | 18.21 s |
| Model artifacts after the edit | 2 | 3,883,160 bytes | 6,954,393 bytes |

Unchanged include wrappers took 12.00–14.86 s by default and 368–369 ms with reuse. Both modes rebuilt the edited wrapper and returned the expected new output shape. Full build timings varied too widely to draw conclusions about their relative speed. For unchanged plain models, Make already skips compilation by default, while incremental mode reruns translation and checks the cache.

The default runs retained two libraries. Incremental runs retained three revisions with their generated headers and object files, including the wrapper from before the edit. The totals exclude Stan sources and shared TinyStan dependencies.

## Editing and reverting Stan includes

The extended [compilation benchmark](../benchmarks/compile/README.md) ran twice per mode in a separate series on Ubuntu x86-64 under WSL. The second pair reversed the order. Both pairs used an Intel Core Ultra 7 258V, LDC 1.43.0 in release mode, TinyStan 0.3.3 with prebuilt dependencies, stanc3 2.39.0, G++ 13.3.0, GNU Make 4.3, one job, `O=3` and no precompiled headers.

| Include wrapper operation | Default median | Incremental median |
| --- | ---: | ---: |
| First build | 11.60 s | 13.03 s |
| Rebuild unchanged | 11.57 s | 295 ms |
| Add a generated quantity and rebuild | 10.93 s | 11.35 s |
| Rebuild the edited model unchanged | 10.81 s | 220 ms |
| Restore the original source and rebuild | 12.30 s | 244 ms |
| Open the restored model | 0.345 ms | 0.310 ms |

Incremental builds reused the edited library on the next call and the original library after the revert. Both paths and timestamps matched their earlier builds. The default builds rewrote the same library. Restoring the source took 10.21–14.40 s by default and 238–249 ms with reuse. The last row measures construction alone after the parent process had already used the plain model. With two observations per mode, small timing differences are inconclusive.

| Retained model files | Default bytes | Incremental bytes |
| --- | ---: | ---: |
| Before editing | 3,879,480 | 4,627,737 |
| After editing | 3,883,160 | 6,954,688 |
| After reverting | 3,879,480 | 6,954,688 |

Both runs per mode gave the same file sizes. The edited revision added 2,326,951 bytes to the cache. Reverting added no files and the edited revision remained usable. A fresh process checked each intermediate build so a previous library mapping could not mask a stale result. Only the edited model exposed `copy_theta`.

All four core test modules passed with `TINYSTAN` unset. The summary accepted both earlier report formats in separate runs and rejected mixed modes, mixed formats, duplicate directories and invalid measurements.

## Sampling allocations

### Before shared Draws

The [allocation benchmark](../benchmarks/allocations/README.md) ran on Ubuntu 24.04 x86-64 under WSL with LDC 1.43.0 in release mode, GCC 13.3.0 and TinyStan 0.3.3. Each shape used one chain and one thread. The eight-column model varies the number of saved draws. The wide model adds generated quantities while keeping one sampled parameter.

| Draws | Columns | Output bytes | Model setup GC bytes | GC bytes per `sample` | Native calls per repeated fit | Native bytes requested per repeated fit |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 4,000 | 8 | 256,000 | 1,040 | 258,048 | 277,483 | 3,213,552 |
| 40,000 | 8 | 2,560,000 | 992 | 2,564,096 | 2,307,426 | 28,381,096 |
| 400,000 | 8 | 25,600,000 | 992 | 25,604,096 | 22,636,182 | 280,291,144 |
| 4,000 | 128 | 4,096,000 | 12,048 | 4,100,096 | 285,487 | 14,997,232 |
| 4,000 | 1,024 | 32,768,000 | 65,984 | 32,772,096 | 285,490 | 101,070,576 |

In all 50 pairs, `sample` allocated exactly the GC bytes measured for one standalone output array. With that array already allocated, `sampleInto`, constructing a borrowed `Draws` and reading its posterior `theta` column each measured zero GC bytes on the calling thread. So did `requiredCount`. Setup includes loading the library and preparing column names. The first row ran first in each process.

The separate native probe counted direct allocator calls from linked objects on the calling thread during sampling. Fits two through five agreed for each shape. The first fit in each native process added 12 requests totaling 160 extra bytes. These totals measure cumulative requests and exclude allocations internal to shared libraries. They cannot be used to estimate peak resident memory.

All four core test modules passed with `TINYSTAN` unset. The D-only and combined runs produced identical D measurements and draw hashes in both call orders. All 25 native fits matched the complete D draw buffers for their shapes. With simulated probe output, the runner rejected missing and duplicate fits, negative counters, fits with no observed requests and mismatched draw hashes.

### Shared Draws on local DPosterior

The [shared Draws draft](#shared-draws-integration) used LDC 1.43.0 in release mode on Ubuntu x86-64 under WSL with the existing TinyStan 0.3.3 model libraries and native probes. Each number below is a change in GC bytes on the calling thread. Both call orders gave the same measurements.

| Draws | Columns | Standalone buffer | First `sample` | Each later `sample` | Each manual `Draws(...)` |
| --- | --- | --- | --- | --- | --- |
| 4,000 | 8 | 258,048 | 259,616 | 258,048 | 1,568 |
| 40,000 | 8 | 2,564,096 | 2,565,664 | 2,564,096 | 1,568 |
| 400,000 | 8 | 25,604,096 | 25,605,664 | 25,604,096 | 1,568 |
| 4,000 | 128 | 4,100,096 | 4,126,688 | 4,100,096 | 26,592 |
| 4,000 | 1,024 | 32,772,096 | 32,880,608 | 32,772,096 | 108,512 |

The first `sample` paid for the name index once per model. Fits two through five allocated exactly one output buffer each. Manual construction over caller storage rebuilt the index on every fit. With storage and layout prepared, `sampleInto`, `DrawLayout.bind` and reading the posterior column each measured zero GC bytes. All 50 pairs passed the full-buffer hash checks across repetitions and call orders. The 25 native fits matched the D results.

## Precompiled headers

The [manual](manual.md#precompiled-headers) shows how to enable TinyStan's optional precompiled header. Local checks used Ubuntu 24.04 x86-64 under WSL, an Intel Core Ultra 7 258V, TinyStan 0.3.3, stanc3 2.39.0, GNU Make 4.3, one job and G++ 13.3.0 with `O=3`. Two separate TinyStan installations had the same prebuilt dependencies. Only one contained a precompiled header.

Building the header once took 30.01 s and produced a 917,625,361-byte file in the TinyStan installation. Four fresh Make builds of the normal model per setting took a median of 9.04 s with the header (6.53–12.11 s) and 16.01 s without it (12.30–28.18 s). Each build used a new output directory. GCC's `-H -Winvalid-pch` diagnostics confirmed which header it read. The eight libraries produced identical saved draws for the same seed.

In a separate series, the [compilation benchmark](../benchmarks/compile/README.md#compare-precompiled-headers) ran in incremental mode twice per setting with LDC 1.43.0 in release mode. The second pair reversed the order. The header was ready before timing began. Each cell gives both observations in run order.

| Include wrapper operation | With precompiled header | Without precompiled header |
| --- | ---: | ---: |
| First build | 12.80 s, 8.71 s | 29.75 s, 26.76 s |
| Add a generated quantity and rebuild | 20.51 s, 8.91 s | 45.64 s, 26.88 s |
| Rebuild the edited model unchanged | 680 ms, 347 ms | 1,160 ms, 338 ms |
| Restore the original source and rebuild | 543 ms, 334 ms | 1,168 ms, 359 ms |

All four runs reused the edited library on the unchanged call and restored the original library path and timestamp after reverting. Only the edited model exposed `copy_theta`. Even cache hits varied considerably, so these timings cannot isolate the speedup from precompilation.

The manual's `makeArgs` example compiled the normal model with `PRECOMPILED_HEADERS` unset in the environment. GCC confirmed header reuse, and the second call preserved the library path and timestamp. The [GCC check](../benchmarks/compile/README.md#verify-header-use-with-gcc) showed `!` for the precompiled header in the enabled installation and `.` for the ordinary header in the disabled installation. In a separate copy, GCC also read the ordinary header when `make/local` set `PRECOMPILED_HEADERS=false` despite an exported value of `true`. All four core test modules passed with `TINYSTAN` unset.

Include checklist updates in the PR they describe, using the verification results available before merge.
