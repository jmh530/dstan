# Getting started with DStan

The example asks Stan to draw a number called `theta` from a normal distribution with mean 2.5 and standard deviation 1. We know the answer in advance, so the sample mean gives us a simple check that the model, the D application and the toolchain work together.

## Set up your tools

Start from a DStan checkout in a writable directory whose path contains no spaces. If you need a checkout, run `git clone https://github.com/jmh530/dstan.git` there, then `cd dstan`. DUB and a D compiler build the application. TinyStan, GNU Make and a C++ compiler build the Stan model.

Follow the guide for [Windows](windows.md), [Ubuntu or WSL](ubuntu.md) or [macOS](macos.md). Each guide finishes by running this example. Keep that terminal open so later commands use the same compiler and runtime settings.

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

Stan adapts the sampler during warmup, then keeps 4,000 draws. The printed shape `[1, 4000, 8]` means one chain, 4,000 saved rows and eight columns per row. Seven columns contain sampler diagnostics. The column named `theta` contains the quantity we asked for.

```d
auto theta = result.posteriorColumn(0, "theta");
double sum = 0;
foreach (value; theta) sum += value;
writeln("Posterior mean of theta: ", sum / theta.length);
```

Chain indices start at zero. The draws belong to D, so this code can read them after closing the model. Expect a mean near 2.5. As an experiment, change the input `mu` in your copy of the application and run it again. The sampled mean should follow the new value.

## Use DStan in your own project

Place your application directory beside the `dstan` checkout. In the application directory create `dub.json` with this content.

```json
{
    "name": "stan-example",
    "targetType": "executable",
    "dependencies": {"dstan": {"path": "../dstan"}}
}
```

Create a `source` directory and copy [app.d](../examples/normal/app.d) into it. Copy [normal.stan](../tests/models/normal.stan) into the application directory beside `dub.json`. From that directory, build and run the application in the terminal you used for setup.

**Ubuntu (or a locally verified macOS toolchain)**

```sh
dub build --compiler="$dc" --skip-registry=all
dub run --compiler="$dc" -- normal.stan
```

**Native Windows x64**

```powershell
dub build --arch=x86_64 "--compiler=$dc" --skip-registry=all
dub run --arch=x86_64 "--compiler=$dc" -- normal.stan $tbb
```

The local dependency works during release preparation. Once version 0.1.0 is published to the DUB registry, you can replace the path dependency with `"dstan": "0.1.0"`. [Proposed release notes](releases/v0.1.0.md)

To try two chains, change their starting values or reuse the draw buffer, continue with [NUTS sampling in the manual](manual.md#nuts-sampling).
