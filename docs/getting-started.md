# Getting started with DStan

In this example, `theta` follows a normal distribution with mean 2.5 and standard deviation 1. You’ll draw 4,000 samples in D and check that their mean is close to 2.5.

## Set up your tools

This guide assumes you already have DUB and either DMD or LDC installed and on your path. Your compiler needs D frontend version 2.112.0 or later and a C preprocessor for the TinyStan header.

1. Clone DStan into a writable directory whose path contains no spaces. Run `git clone https://github.com/jmh530/dstan.git`, then `cd dstan`. DUB fetches DPosterior `~>0.1.1` on the first build.
2. Download the complete release asset `tinystan-0.3.3.tar.gz` and extract it into a writable path without spaces. The extracted directory should contain `Makefile`, `src/version.hpp` and `stan/lib/stan_math`. GitHub’s automatic source archives omit the Stan dependencies. [TinyStan 0.3.3 release](https://github.com/WardBrian/tinystan/releases/tag/v0.3.3)
3. Follow the guide for [Windows](windows.md), [Ubuntu or WSL](ubuntu.md) or [macOS](macos.md) to set the `TINYSTAN` path and check your compilers. TinyStan uses GNU Make and a C++17 compiler to build the model. Use GNU Make 3.82 or newer for models with Stan includes.

Keep the setup terminal open and return here. On pushes and pull requests, CI runs the core tests and builds a standalone DUB application with DMD 2.112.0, DMD 2.114.0 and LDC 1.43.0 on Windows and Ubuntu. Separate LDC jobs compile and run real models on both systems. [CI workflow](../.github/workflows/test.yml)

## Read the model

Open [normal.stan](../tests/models/normal.stan). The `data` block declares the number the application supplies. The `parameters` block declares the number Stan will sample. The `model` block gives its distribution.

```stan
data {
  real mu;
}
parameters {
  real theta;
}
model {
  theta ~ normal(mu, 1);
}
```

## Run the example

From the DStan checkout, run the example with the compiler you selected during setup. On first use, TinyStan builds its dependencies and downloads the Stan translator with `curl` if it is missing. The compiled library is named `normal_model.so` and sits beside the Stan source.

**Ubuntu or macOS**

```sh
model_dir="$(mktemp -d /tmp/dstan-example.XXXXXX)"
cp tests/models/normal.stan "$model_dir/normal.stan"
dub run --root=examples/normal --compiler="$dc" -- "$model_dir/normal.stan"
```

**Native Windows (PowerShell example)**

The Windows toolchain in this guide builds an x86-64 model DLL. The command selects the same target for the D application. You can omit `--arch=x86_64` from the Windows commands if your DUB build already targets x86-64.

```powershell
dub run --root=examples/normal --arch=x86_64 "--compiler=$dc" -- "$PWD/tests/models/normal.stan" $tbb
```

Stan adapts the sampler during warmup, then keeps 4,000 draws. The printed shape `[1, 4000, 8]` means one chain, 4,000 saved rows and eight columns per row. Seven columns contain sampler diagnostics. The eighth contains `theta`. The next line reports its sample mean, which should be close to 2.5.

## Follow one run in D

In the [example application](../examples/normal/app.d), `args[1]` is the Stan file you supplied on the command line. `compileModel` returns the path to its compiled library. `Model` opens the library and supplies the model data. Here `toStanJson` turns a D associative array into the JSON object Stan expects. Windows also receives its DLL directories through the remaining arguments.

```d
auto model = Model(compileModel(args[1]), toStanJson(["mu": 2.5]), 123, args[2 .. $]);
SampleOptions options;
options.seed = 321;
options.draws = 4000;
auto result = model.sample(options);
model.close();
```

The application reads the draws by column name and computes their mean in D.

```d
auto theta = result.posteriorColumn(0, "theta");
double sum = 0;
foreach (value; theta) sum += value;
writeln("Posterior mean of theta: ", sum / theta.length);
```

Chain indices start at zero. The draws belong to D, so this code can read them after closing the model. As an experiment, change the input `mu` in your copy of the application and run it again. The sampled mean should follow the new value.

## Summarize four chains

This step uses the shared `Draws` type introduced in DStan 0.3.0. If you are following the [0.2.0 tutorial](https://github.com/jmh530/dstan/blob/6aa3f1e028f5c846a5111bdb9eac213a9ddb9ec0/docs/getting-started.md), use its one-chain example.

In the [normal example](../examples/normal/app.d), add `options.chains = 4;` before `model.sample(options)`. Keep `model.close();` and the line that prints the shape and names. Replace the calculation starting at `auto theta` with the following code.

```d
import posterior : summarizeDraws;

auto theta = result["theta"];
auto summary = summarizeDraws(theta);
writeln("Posterior mean of theta: ", summary.mean);
writeln("Posterior SD of theta: ", summary.sd);
writeln("R-hat: ", summary.rhat);
writeln("Bulk ESS: ", summary.bulk, "  Tail ESS: ", summary.tail);
```

Run the same command again. Expect shape `[4, 4000, 8]`, a mean near the supplied value of `mu` (2.5 in the original example) and a sample standard deviation near 1. The earlier loop reads chain zero. Here `theta[0]` gives that chain and `summarizeDraws(theta)` uses all 16,000 posterior draws, preserving the chain boundaries for diagnostics.

R-hat compares variation within and between chains. For this example it should be close to 1. Bulk and tail effective sample sizes (ESS) describe how much independent information the draws provide about the center and tails of the distribution. See [DPosterior's diagnostics guide](https://github.com/jmh530/dposterior/blob/v0.1.1/docs/analysis.md#diagnostics) for details and [the DStan manual](manual.md#reading-draws-by-name) for warmup and vector parameters.

## Use DStan in your own project

Create a new application directory in a writable path without spaces. Save the following as `dub.json`. The version string selects DStan 0.3.0 from the [DUB registry](https://code.dlang.org/packages/dstan). To use a local checkout, including before the release is available on DUB, place the application directory beside the `dstan` checkout and replace `"0.3.0"` with `{"path": "../dstan"}`.

```json
{
    "name": "stan-example",
    "targetType": "executable",
    "dependencies": {"dstan": "0.3.0"}
}
```

Create a `source` directory and copy [app.d](../examples/normal/app.d) into it. Either the original one-chain program or the [four-chain variant](#summarize-four-chains) works. Copy [normal.stan](../tests/models/normal.stan) into the application directory beside `dub.json`. From that directory, build and run the application in the terminal you used for setup.

**Ubuntu or macOS**

```sh
dub build --compiler="$dc"
dub run --compiler="$dc" -- normal.stan
```

**Native Windows x64**

```powershell
dub build --arch=x86_64 "--compiler=$dc"
dub run --arch=x86_64 "--compiler=$dc" -- normal.stan $tbb
```

Check `dub.selections.json`. The `dstan` entry should show `0.3.0` for a registry install or the checkout path for a local build. DUB also resolves `dposterior` automatically. For the original program, expect shape `[1, 4000, 8]` and a mean near 2.5.

To try two chains, change their starting values or reuse the draw buffer, continue with [NUTS sampling in the manual](manual.md#nuts-sampling).
