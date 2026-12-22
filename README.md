# DStan

DStan lets a D program compile a Stan model, run inference, and read the results by parameter name. It runs models inside your process using TinyStan **0.3.3**, which bundles Stan **2.39.0**. DStan checks both versions when it opens a model library and requires an exact match. You can sample with NUTS, find a posterior mode, or draw from a Laplace or single-path Pathfinder approximation. Draws live in ordinary D arrays.

[Run your first model](docs/getting-started.md) to sample a normal distribution and read the posterior mean in D. The [0.3.0 tutorial checks](docs/release-checklist.md#dstan-030-preparation) passed with LDC 1.43.0 on native Windows x64 and Ubuntu x86-64 under WSL. Choose the setup guide for your platform.

| Platform | Toolchain guide |
| --- | --- |
| Native Windows x64 | [Set up D, GNU Make and MinGW-w64](docs/windows.md) |
| Ubuntu x86-64, including WSL | [Set up D, GNU Make and G++](docs/ubuntu.md) |
| macOS | [Set up the macOS toolchain](docs/macos.md). The [0.3.0 integration suite](https://github.com/jmh530/dstan/actions/runs/50866034818) passed on Apple silicon. Intel Macs remain untested. |

## Summarize draws across chains

Starting with 0.3.0, DStan returns [DPosterior](https://code.dlang.org/packages/dposterior)'s `Draws` from NUTS sampling. With the [normal model](docs/getting-started.md#follow-one-run-in-d) loaded, select `theta` by name to summarize all four chains. The view skips saved warmup and reads directly from the model output.

```d
import dstan;
import posterior : summarizeDraws;
import std.stdio : writeln;

SampleOptions options;
options.chains = 4;
auto fit = model.sample(options);
auto s = summarizeDraws(fit["theta"]);
writeln("Mean ", s.mean, "  SD ", s.sd, "  R-hat ", s.rhat);
writeln("Bulk ESS ", s.bulk, "  Tail ESS ", s.tail);
```

DUB fetches DPosterior `~>0.1.1` automatically. Mir is optional. [Try the example](docs/getting-started.md#summarize-four-chains), [explore the draw views](docs/manual.md#reading-draws-by-name) or [migrate from DStan 0.2.0](docs/manual.md#migrating-from-dstan-020). [Project setup](docs/getting-started.md#use-dstan-in-your-own-project) covers both a local checkout and a DUB release.

## Using DStan

- [User manual](docs/manual.md) covers model compilation, native D input, inference options and working with draws.
- [Mir summary example](docs/manual.md#viewing-draws-with-mir) reports quantiles, mean Monte Carlo error, bulk and tail ESS, R-hat and per-chain NUTS counts.
- [Incremental compilation](docs/manual.md#incremental-model-compilation) lets repeated builds reuse a library when the generated C++ and build settings match. This opt-in mode requires GNU Make 4 or later and has been tested on native Windows x64, Ubuntu x86-64 under WSL and Apple silicon.
- [Precompiled headers](docs/manual.md#precompiled-headers) can speed up new model builds and edits. This opt-in setting costs extra time and disk space up front. You can use it with or without incremental compilation.
- [Use DStan in your own project](docs/getting-started.md#use-dstan-in-your-own-project) shows how to add a DUB dependency.
- [DStan 0.3.0 release notes](docs/releases/v0.3.0.md) cover new features, compatibility and platform support.
- [API reference](docs/manual.md#generate-the-api-reference) explains how to build the reference locally.

## Developing DStan

Run `dub test` from the checkout to test the D library. With the platform toolchain configured, run `dub run --root=tests/integration -- "$PWD/tests/models"` on Ubuntu. On Windows, append `$tbb` from the setup guide. [Architecture and test coverage](docs/architecture.md) · [Release checklist](docs/release-checklist.md) · [Roadmap](docs/roadmap.md)

DStan is an independent project. We thank the Stan and TinyStan developers. Codex generated the implementation under the direction of maintainer [John Michael Hall](https://github.com/jmh530). Contributors license their original contributions under BSD-3-Clause to the extent they hold copyright in them. The bundled TinyStan headers retain their upstream notice. [DStan license](LICENSE) · [TinyStan notice](source/dstan/internal/TinyStan-LICENSE.txt)
