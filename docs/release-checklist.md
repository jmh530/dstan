# v0.1.0 release checklist

## Baseline after PR #31

On 2026-11-29, `master` and `origin/master` matched at `58d797a`. PR #31 added the upstream link for the existing multi-path restriction. Its merged tree matched the complete local feature tree. The checkout was clean after removing the completed local branch. There were no open PRs or later merges. [PR #31](https://github.com/jmh530/dstan/pull/31)

| Qualification at `58d797a` | Native Windows x64 | Ubuntu/WSL x86-64 |
| --- | --- | --- |
| Core units without a TinyStan build | DMD 2.112.0 (minimum frontend), DMD 2.114.0 and LDC 1.43.0 passed | Same three releases passed |
| TinyStan 0.3.3 headers, C ABI and real-model integration | Headers matched. LDC passed with MSVC fixtures and cached MinGW models using native paths. | Headers matched. LDC passed with rebuilt C fixtures and cached Linux models. |
| Reference and interrupt checks | Earlier native qualification covers Ctrl+C and Ctrl+Break with one and two workers. | Both same-binary TinyStan Python 0.3.3 reference modes passed locally. Hosted integration passed the SIGINT cases. |

All five hosted jobs passed for both revisions, including DMD/LDC on Ubuntu and Windows, the Windows LDC ABI fixture, optional Mir on Ubuntu LDC, and the Linux real-model suite. Hosted Windows real-model testing and hosted minimum-frontend coverage remain qualification work. [PR run](https://github.com/jmh530/dstan/actions/runs/46305776330) · [Master run](https://github.com/jmh530/dstan/actions/runs/46306457283)

An additional local test exposed a native Windows loader defect on master. A model specified as `C:/.../sampling.dll` failed with error 126 when it imported the adjacent `tbb.dll`. The same process setup with backslashes passed. The existing hosted fixture supplied native paths.

## Implementation through PR #31

| Area | Status | Evidence and remaining work |
| --- | --- | --- |
| Correctness, ABI and ownership | Complete and verified for the pinned inference ABI | ImportC header comparison, per-library dispatch and error destruction, moved owners, caller-buffer bounds, incomplete-chain checks and real-model recovery. Loader path qualification is tracked separately. [#27](https://github.com/jmh530/dstan/pull/27) |
| NUTS | Complete and verified | Multi-chain IDs, initial values and metrics, warmup, adaptation controls, refresh and caller-provided draw/tuning buffers. [#2](https://github.com/jmh530/dstan/pull/2), [#11](https://github.com/jmh530/dstan/pull/11) and [#28](https://github.com/jmh530/dstan/pull/28) |
| Optimization | Complete and verified | L-BFGS, BFGS and Newton, tolerances, typed termination and the numeric result row. [#20](https://github.com/jmh530/dstan/pull/20) and [#29](https://github.com/jmh530/dstan/pull/29) |
| Laplace | Complete and verified | Numeric and constrained JSON modes, explicit Jacobian for JSON, optional target density and optional column-major Hessian. Numeric input requires the complete optimizer row for the same model and data. [#19](https://github.com/jmh530/dstan/pull/19) and [#29](https://github.com/jmh530/dstan/pull/29) |
| Pathfinder | Implemented, release policy pending at PR #31 | Configurable single-path unresampled draws, size and completion checks, same-library Python comparison. Equal-count replay prompted the restriction recorded below. Multi-path and PSIS remain disabled on the pin. [#30](https://github.com/jmh530/dstan/pull/30) and [#31](https://github.com/jmh530/dstan/pull/31) |
| Native results and names | Partially implemented | Contiguous D-owned storage, copied flattened names, positional indexing and saved-warmup counts. Independent mutations of shape and storage can make an offset invalid. Core lacks exact named access and per-chain numerical views. [#15](https://github.com/jmh530/dstan/pull/15) |
| Native input encoding | Not implemented | Model data, initial values and constrained JSON modes accept in-memory JSON strings. Native aggregate serialization remains open. |
| Compilation and loading | Partially implemented | Make invocation, pinned version checks, complete compiler output, per-model symbols and nested include invalidation exist. Windows path spelling and revision identity in a long-lived process need coverage. [#1](https://github.com/jmh530/dstan/pull/1) |
| Platforms and CI | Implemented, further qualification required | See the test matrix above. macOS, Apple Silicon and GDC are deferred. |
| End-user workflow and performance | Partially implemented | Normal and Mir examples exist. Check a clean external DUB consumer with native data and named results, including access after close. Comprehensive benchmarks and advanced posterior diagnostics are deferred. |
| Licensing and publication | Partially implemented at PR #31 | The core manifest declared the library and frontend floor. Vendored headers carried a BSD-3-Clause notice. See release preparation below for the subsequent licensing decision. |
| Mir | Optional example complete and verified | A separately packaged example borrows posterior columns. Core has no dependencies. Public Mir adapters and additional statistics are deferred. [#14](https://github.com/jmh530/dstan/pull/14) |

## Upstream constraints

The newest tagged TinyStan release at reassessment was 0.3.3, marked prerelease and built with Stan 2.39.0. Qualify a new upstream release before changing either version check. [TinyStan releases](https://github.com/WardBrian/tinystan/releases)

- **Single-path Pathfinder.** The approved v0.1.0 policy rejects `calculateLp = true` before inference when `draws > elboDraws`. The default is `false`. DStan checks the draw count and the target-density column to catch replay in supported calls. [Stan #3463](https://github.com/stan-dev/stan/issues/3463)
- **Safe restrictions.** Stan fixed the multi-path writer race upstream on December 1, 2026. TinyStan 0.3.3 still embeds Stan 2.39.0, which has both the writer race and the PSIS resampling bounds issue. Keep multi-path and PSIS disabled until a supported release includes the fixes and passes requalification. [Writer fix](https://github.com/stan-dev/stan/pull/3465) · [PSIS fix](https://github.com/stan-dev/stan/commit/28b5ccbbbf193dcad2b563f1b4515be857d96319)
- **Numeric Laplace modes.** TinyStan fixed the numeric mode length on main after v0.3.3. DStan passes the full model-output portion of the optimizer row for the pinned release. Recheck the documented constrained-parameter length when qualifying a release containing the fix. [TinyStan #120](https://github.com/WardBrian/tinystan/issues/120) · [Upstream fix](https://github.com/WardBrian/tinystan/commit/4695d409ea95b333049738e08d39262e618c50bb)
- **Operational limits.** Coordinate process-wide interrupt handlers and establish the TBB thread limit on first use. Build in paths without spaces. Load a distinct binary path for each revision in one process. The ABI supplies flattened output names and order. It does not identify each original declaration, its role or its dimensions. [Architecture](architecture.md)
- **Post-release upstream work.** Explicit cancellation, richer metadata, more general checked sizing and more robust Make recipes can benefit all clients. DStan can ship its qualified subset independently.

## Remaining review sequence

The estimate at `58d797a` was **six substantive PRs**, including the Windows fix. Items 1–5 merged in PRs #32–#36. Release preparation includes the approved single-path Pathfinder restriction.

1. **Windows model loading.** Fix the observed path failure in `source/dstan/internal/library.d`. Preserve scoped DLL search and per-model ownership. Accept when a fresh process loads an adjacent runtime from a forward-slash model path and real models load with explicit DLL directories. Run Windows units, C ABI and real models plus the Linux regression suite. No prerequisite or signature change.
2. **Native numerical results.** In `source/dstan/result.d`, provide checked shape/storage relationships, exact flattened-name lookup and borrowed chain, warmup, posterior and strided column access. Update `examples/normal`, the optional Mir example and `tests/integration/app.d`. Accept when invalid dimensions, overflow, absent names and empty warmup are covered, and multi-chain structured values alias their expected backing elements after close. Preserve row order. Agree any source-breaking restriction on descriptor mutation before implementation. Can start from master independently of the loader fix.
3. **Native D input.** Add a Phobos-only encoder exported by `source/dstan/package.d`. Define supported scalars, structs, string-keyed associative arrays, nested arrays, matrix orientation, nonfinite policy and escaping. Retain raw JSON entry points. Accept when unit tests cover invalid inputs and fixed-seed real-model data and initialization match explicit JSON. Can proceed independently of result access.
4. **Build revisions and installation.** In `source/dstan/compile.d`, the README and integration fixtures, diagnose missing prerequisites and verify a documented distinct-path compilation workflow. Exercise nested includes, changes of flags, two revisions loaded in one process, spaces at load time and supported build paths. Add a build option only if the tested workflow requires one. The upstream Makefile and OS loader constrain cache reuse. Depends on the loader fix for Windows qualification.
5. **Platform and external-consumer qualification.** After items 1–4, exercise `import dstan` from a clean external DUB project with native input, named reads, errors and retained results. Update `.github/workflows/test.yml`, examples, README and architecture with actual coverage for native Windows and Ubuntu, current DMD/LDC, the frontend floor, ABI, real models, Python comparisons and interrupts. Verify core can build without Mir. Record toolchain and runtime requirements. No planned API change.
6. **Package and release candidate.** After qualification and the Pathfinder decision, apply the approved original-code license and author/copyright metadata to the license file and `dub.sdl`. Check package contents and name availability, retain the TinyStan notice, and write versioned install instructions, release notes, limitations and support matrix. Validate a clean package consumer. Tagging, GitHub release and DUB publication each require maintainer authorization.

## Windows loader milestone

Merged in [PR #32](https://github.com/jmh530/dstan/pull/32) at `5f1bf3a`. All five [PR checks](https://github.com/jmh530/dstan/actions/runs/46309438251) passed, including the Windows ABI probe for explicit DLL directories. Native Windows core units passed on the merged checkout with LDC 1.43.0.

The implementation at `d141964` on `fix/windows-model-paths` passed the fresh-process regression that failed on master. Real models also loaded from a path with spaces using forward-slash model and dependency paths. Both native Windows and Ubuntu/WSL passed core units at DMD 2.112.0, DMD 2.114.0 and LDC 1.43.0, plus the LDC ABI and real-model suites. Linux passed both same-binary Python comparisons and both SIGINT cases. Native Windows passed the four Ctrl+C/Ctrl+Break cases and the separately packaged Mir example test.

Follow-up review identified a coverage gap in the Windows ABI job. Its probe now loads an isolated model using an explicit forward-slash DLL directory, checks the loaded runtime's path and verifies that loading fails without the directory both before and after the successful call. The updated ABI probe passed locally on native Windows x64 with LDC 1.43.0.

## Native results milestone

[PR #33](https://github.com/jmh530/dstan/pull/33) merged at `0a8d679`. Its tree matched the reviewed tip `ff76283`. All five [PR checks](https://github.com/jmh530/dstan/actions/runs/46325282284) passed, including the Linux DMD DIP1000 check. After fast-forwarding local master, the core units and DIP1000 result tests passed on native Windows with LDC 1.43.0. The completed local branch was removed.

The maintainer approved read-only `Draws` descriptors with writable numerical elements. Construction checks the layout once. Exact flattened-name lookup, chain and warmup/posterior slices, and strided posterior columns share the existing D storage. Scalar named access also covers optimizer rows. The real-model regression checks the second chain's warmup boundary and a named matrix column's stride and write-through behavior after model closure.

Both native Windows and Ubuntu/WSL passed core units with DMD 2.112.0, DMD 2.114.0 and LDC 1.43.0. LDC passed the TinyStan 0.3.3 ABI, real-model and optional Mir tests on both platforms. The Linux serial and parallel runs matched the same-library Python reference. Independent review identified constructor regressions for stack-backed and immutable draws. The corrected constructors passed DIP1000 caller checks on all three Windows compilers. DMD 2.114.0 rejected attempts to return views of local arrays or the shape of a local descriptor.

## Native input milestone

[PR #34](https://github.com/jmh530/dstan/pull/34) merged at `ea02b4e` with the same tree as the reviewed commit `7c79317`. All five [PR checks](https://github.com/jmh530/dstan/actions/runs/46333865846) passed. After fast-forwarding local master and removing the completed feature branch, the core units and the decimal-comma input regression passed on native Windows with LDC 1.43.0.

`toStanJson` accepts a struct or string-keyed associative array for any in-memory JSON object entry point. It writes rectangular arrays in input order and rejects out-of-range integers, nonfinite numbers, malformed keys and inconsistent dimensions. Raw JSON remains available for upstream representations such as tuples.

Core units passed on native Windows and Ubuntu/WSL with DMD 2.112.0, DMD 2.114.0 and LDC 1.43.0. Both platforms passed the LDC ABI and real-model suites. With identical seeds, native data and distinct per-chain initial values produced the same two chains as explicit JSON. Linux also passed both same-library Python reference comparisons.

## Build revisions and installation milestone

[PR #35](https://github.com/jmh530/dstan/pull/35) merged at `cc4a675` with the same parent and tree as the reviewed commit `8375b89`. Both the [PR checks](https://github.com/jmh530/dstan/actions/runs/46347451661) and the [master run](https://github.com/jmh530/dstan/actions/runs/46349889874) passed. After fast-forwarding local master and removing the completed feature branch, a fresh build of the core unit suite passed on native Windows x64 with LDC 1.43.0.

Native Windows x64 and Ubuntu/WSL x86-64 both loaded two builds of `fit.stan` from different paths in one process. Make-supplied and explicitly overridden stanc include paths selected priors with modes of −2 and 3. Both models returned their expected mode while loaded together. Both platforms also loaded a prebuilt model from a path containing spaces and reported the changed nested include on a failed rebuild.

Core units passed with DMD 2.112.0, DMD 2.114.0 and LDC 1.43.0 on both platforms. The LDC ABI and real-model suites passed against TinyStan 0.3.3, including diagnostics for a missing installation and Make executable. Ubuntu passed both same-library Python reference comparisons. The interrupt fixture compiled with explicit stanc flags and recovered on the same model after SIGINT on Ubuntu and Ctrl+C and Ctrl+Break on native Windows, with one and two workers.

## Platform and external-consumer qualification

Core units and an external DUB consumer passed locally on native Windows x64 and Ubuntu/WSL x86-64 with DMD 2.112.0 (the minimum frontend), DMD 2.114.0 and LDC 1.43.0. The consumer built with a fresh DUB home and registry lookup disabled. Each executable compiled the normal model, checked the Stan error for missing data, sampled with native D input, closed the model and read finite draws by name.

The README sibling-project recipe and normal example ran under LDC on both platforms. DUB resolved only the application and DStan. The LDC ABI, real-model and interrupt suites passed on both platforms, and the Ubuntu serial and parallel Python reference comparisons passed with TinyStan 0.3.3.

Platform and external-consumer qualification is complete. [PR #36](https://github.com/jmh530/dstan/pull/36) merged at `8c46571` with the same tree as reviewed commit `45e0aec`. All eight [PR jobs](https://github.com/jmh530/dstan/actions/runs/46410506105) passed, including the minimum compiler on both platforms and the native Windows and Ubuntu integration suites. After fast-forwarding local master and removing the completed branch, the core units and standalone consumer build passed on native Windows x64 with LDC 1.43.0 and `TINYSTAN` unset.

## Release preparation

The eight jobs also passed on [merged master](https://github.com/jmh530/dstan/actions/runs/46417432545). The two vendored C headers and the BSD-3-Clause notice match the corresponding Git blobs in TinyStan v0.3.3. On December 2, 2026 the DUB registry returned “Package/Version not found” for `dstan`. Check the name again before registration. [TinyStan license](https://github.com/WardBrian/tinystan/blob/v0.3.3/LICENSE) · [DUB registry entry](https://code.dlang.org/packages/dstan)

The licensed source archive contained all 46 tracked files, including the DStan license, the two vendored TinyStan headers and their original notice, with no compiled artifacts. On native Windows x64 and Ubuntu/WSL x86-64, an external application resolved its exact `"dstan": "0.1.0"` dependency from that archive using `dub add-local` in a fresh DUB home with registry lookup disabled. DUB reported the approved license, maintainer credit and copyright notice. LDC 1.43.0 passed the core unit tests and built the application with `TINYSTAN` unset. With TinyStan 0.3.3 available at runtime, the application compiled the normal model, checked the missing-data error, sampled using native D data and read named draws after closing the model on both platforms.

On native Windows x64 and Ubuntu/WSL x86-64, LDC 1.43.0 passed the Pathfinder ABI boundary tests and the real-model replay regression against TinyStan 0.3.3. With eight requested draws and four ELBO draws, a generated-quantity failure on draw five made Stan return eight rows. DStan rejected the replay with the default settings and rejected explicit target evaluation before inference. Supported Pathfinder output also matched TinyStan Python on Ubuntu.

The maintainer approved BSD-3-Clause for the rights contributors hold in original DStan contributions. The DUB recipe identifies `jmh530` as maintainer and uses the collective DStan contributors notice. The README credits Stan, TinyStan and Codex. The [proposed release notes](releases/v0.1.0.md) link the [DStan license](../LICENSE) and [TinyStan notice](../source/dstan/internal/TinyStan-LICENSE.txt). Tagging, release creation and DUB publication each require explicit authorization.

On native Windows and Ubuntu/WSL x86-64, the API reference built with DMD 2.114.0 and LDC 1.43.0, and all four links on its package page opened the corresponding module. The README's two-chain example ran on both platforms with LDC 1.43.0 and TinyStan 0.3.3.

The native Windows setup compiled a fresh `normal.stan` with GNU Make 4.4.1 and GCC 16.2.0 from w64devkit 2.11.0, reusing TinyStan's built dependencies. The example, real-model suite, interrupt tests and standalone consumer passed with only the TBB directory supplied to the loader. [Windows setup](windows.md)

On Ubuntu 24.04 x86-64 under WSL, GNU Make 4.3, GCC 13.3.0 and LDC 1.43.0 passed the C++17 compile-and-run check and core unit tests. The normal model built from fresh source and sampled successfully both directly and through a Stan `#include`. The macOS instructions were shell syntax-checked. Native execution on Intel and Apple silicon remains unverified. [Ubuntu toolchain checks](ubuntu.md) · [macOS toolchain checks](macos.md)

After each merge, fast-forward the clean local base, verify integration, remove only completed local branches and worktrees, retain reusable caches, and update this checklist.
