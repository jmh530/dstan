# v0.1.0 release checklist

## Baseline, 2026-11-29

Starting revision `87a3028` includes the initial line-search step for optimization and Pathfinder, both history-size controls, and the resampling roadmap decision. The checkout was clean. There were no open repository issues or pull requests at reassessment. All five jobs on the [baseline master run](https://github.com/jmh530/dstan/actions/runs/46267662475) passed, including Linux integration and the Ubuntu/Windows DMD 2.114.0 and LDC 1.43.0 matrix. The declared minimum D frontend is 2.112.0.

The public entry point is `import dstan;`. The default DUB library has no dependencies. Source inspection and local tests cover Make-based compilation, per-library ImportC dispatch, scoped model ownership, JSON input, multi-chain NUTS, adaptation results, caller-provided draws, three optimizers, Laplace with optional Hessian, and unresampled Pathfinder. Results own their D memory and preserve native row order. Core currently accepts raw JSON, exposes mutable result descriptors and requires manual column lookup.

The local baseline passed on Ubuntu/WSL x86-64 and native Windows x64 with LDC 1.43.0: core unit tests without TinyStan, C ABI fixtures and real-model inference. Both vendored headers matched the release. The same-binary serial and parallel Python comparisons ran on Linux. Native Windows used MSVC-built ABI fixtures and w64devkit GCC 16.2.0 model libraries. No baseline DStan test failure was observed. Hosted Windows currently runs the ABI fixtures; native real-model qualification is recorded separately.

## Correctness and upstream constraints

- The initial audit found that an adaptive NUTS chain could leave its output untouched while `sampleInto` reported the full count. It also identified an unchecked native signed conversion of the NUTS free-parameter count and a loader that accepted an unqualified embedded Stan version. The first correctness milestone adds per-chain completion checks, a dimension guard and verification of the embedded version.
- Model ownership remains scoped and noncopyable. Errors and handles must be destroyed through their originating library. Paths and symbol tables are library-specific. GC scan ranges end with synchronous calls. The inference lock covers DStan callers only. Stan installs process-wide interrupt handlers and its first TBB configuration can persist. Other in-process Stan users must coordinate. See the [architecture notes](architecture.md).
- The latest tagged TinyStan distribution found was [v0.3.3](https://github.com/WardBrian/tinystan/releases/tag/v0.3.3), marked prerelease by upstream, with Stan 2.39.0. The supported pair remains exact. Stan 2.40.0 also predates the [PSIS bounds fix](https://github.com/stan-dev/stan/commit/28b5ccbbbf193dcad2b563f1b4515be857d96319). Keep PSIS disabled.
- Count checks detect partial Pathfinder output. Equal-count replay after a generated-quantity domain error can still appear successful. Treat this as a release disclosure and maintainer decision before shipping Pathfinder. Track [Stan #3463](https://github.com/stan-dev/stan/issues/3463); duplicate-value heuristics cannot establish what happened.
- Numeric Laplace modes require the full flattened output width, including transformed parameters and generated quantities. Matching names and widths do not establish model/data identity. Keep the existing full-width check while [TinyStan #120](https://github.com/WardBrian/tinystan/issues/120) remains open.
- Public result shape and storage can currently be changed independently. A malformed descriptor can map distinct coordinates to the same offset. Resolve this in the result milestone before API stabilization. Compilation still has upstream path restrictions and same-path library reloads can reuse a mapped image.

## Proposed review sequence and acceptance criteria

| Priority | Milestone | Acceptance |
| --- | --- | --- |
| 1 | Correctness and ownership | Reject unwritten NUTS chains, unsafe dimensions and unqualified libraries. Exercise reused storage, moved owners, loader failure and real-model numerical behavior. Record independent review. |
| 2 | NUTS configuration | Forward starting chain ID, adaptation schedule and refresh with checked ranges and preserved defaults. Test adaptation enabled/disabled and compare with the pinned interface. Assess caller-supplied adaptation buffers against lifetime and overlap rules. |
| 3 | Optimization and Laplace | Cover useful remaining tolerances, radius, ID, refresh and thread controls. Preserve numeric termination codes, distinguish iteration limits, evaluate a JSON mode and selectable densities; verify mode provenance requirements and Hessian layout. |
| 4 | Safe Pathfinder controls | Check single-path ID, optimizer iterations, ELBO draw count, recovery capacity, log-density output, tolerances and thread settings. Compare all rows against TinyStan Python. Reject multi-path requests on the pinned version. |
| 5 | Native results | Enforce shape/storage invariants with checked arithmetic. Provide exact named lookup and borrowed chain, warmup, posterior and strided column access. Test structured outputs and document which declaration information flattening loses. |
| 6 | Native input | Encode D scalars, structs, associative arrays and nested fixed/dynamic arrays with explicit orientation, precision, escaping and nonfinite policy. Compare against raw JSON using real models; keep core dependency-free. |
| 7 | Build and installation | Diagnose missing tools/versions, test distinct compiled revisions in one process and document invalidation inputs. Adopt the smallest reliable cache/invalidation design demonstrated by tests. |
| 8 | Platform qualification | Re-run core, ABI and real-model checks on fresh Linux and native Windows environments. Exercise DMD, LDC, the minimum frontend, multiple chains, runtime lifetime and interrupts. Separate optional Mir jobs and record actual CI results. |
| 9 | End-user workflow | Run a clean external DUB consumer through native inputs, sampling, named access and result use after close. Measure compile/load/inference/access separately against the same binary in Python. Add inexpensive diagnostics only when justified. |
| 10 | Packaging and release | Obtain license and metadata approval, preserve upstream notices, verify package contents and name, document the supported pair, limitations and release notes. Require maintainer authorization for tag, release and DUB publication. |

Each milestone needs a focused commit, relevant executed tests and a separate diff review. Update this checklist with the outcome. macOS, GDC, public Mir adapters, automated installation, comprehensive posterior diagnostics and PSIS are optional for this release.

**Milestone 1 status.** Merged in [PR #27](https://github.com/jmh530/dstan/pull/27) after independent review. Core units, C ABI and real-model integration passed with LDC 1.43.0 on native Windows and Ubuntu/WSL. The Linux serial and parallel numerical reference comparisons and one- and two-worker SIGINT recovery passed. The Windows baseline passed the four Ctrl+C/Ctrl+Break cases. Review identified a first-chain fixture echo that could mask a skipped one-draw chain; the corrected fixture covers one and two saved draws with both allocated and prefilled caller storage.

**Milestone 2 status.** Merged in [PR #28](https://github.com/jmh530/dstan/pull/28). Implemented the starting chain ID, dual-averaging and window settings, refresh interval, and caller-provided NUTS adaptation buffers. Unit, ABI and real-model checks passed on Ubuntu/WSL and native Windows x64 with LDC 1.43.0. The Linux same-binary Python comparisons covered chains 7 and 8. One- and two-worker SIGINT recovery passed on Linux. Independent review corrected the chain-ID documentation and retained the native negative-refresh logging behavior, checked by the final ABI probes on both platforms.

**Milestone 3 status.** Merged in [PR #29](https://github.com/jmh530/dstan/pull/29). Optimization exposes RNG ID, initialization radius, five quasi-Newton convergence tolerances, refresh, thread count and typed termination. Laplace supports constrained JSON modes, selectable target density, refresh and threads. Numeric modes retain full-width validation. Mode provenance remains the caller's responsibility so a result can be used with the same model and data after reopening it. Caller-provided Laplace buffers are deferred pending a use case and overlap rules for numeric modes and outputs. Unit, ABI and real-model suites passed with LDC 1.43.0 on Ubuntu/WSL and native Windows x64. The Linux runs also passed same-binary Python comparisons. Independent review prompted real-model tests for malformed JSON, missing parameters and invalid constrained values, followed by successful inference on the same model.

**Milestone 4 status.** Single-path Pathfinder exposes initialization, L-BFGS, ELBO, density, progress and thread settings. The maintainer disabled multi-path calls for TinyStan 0.3.3 after a minimal Stan-only ThreadSanitizer reproduction of the writer shutdown race. The separate equal-count recovery issue remains a release decision. The next milestone covers result invariants and native parameter access.

## Maintainer gates

- Choose the license for original DStan code and approve package author/copyright metadata. Preserve the upstream BSD-3-Clause notice for the C headers.
- Decide whether the documented equal-count replay risk warrants experimental status, further restrictions or disabling the affected Pathfinder interface before release.
- Approve public API changes affecting existing callers, the final support matrix and publication. The DUB registry had no entry for `dstan` at reassessment; recheck availability when publishing.
