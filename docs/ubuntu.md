# Set up DStan on Ubuntu

Run these checks from the DStan checkout in one terminal. You will first build the D library, then compile and sample a fresh Stan model.

## Install the C++ tools

These checks passed on Ubuntu 24.04 x86-64 under WSL. Install the build tools in an Ubuntu terminal.

```sh
sudo apt update
sudo apt install build-essential curl file
```

In WSL, use the Linux D and C++ compilers and a separate TinyStan installation for Linux. [Ubuntu build-essential package](https://packages.ubuntu.com/noble/build-essential)

```sh
uname -sm
cxx=g++
command -v "$cxx"
"$cxx" --version
"$cxx" -dumpmachine
```

The tested toolchain reported `Linux x86_64`, GCC 13.3.0 and target `x86_64-linux-gnu`. LDC used `/usr/bin/cc` to preprocess the TinyStan C header.

## Select D and TinyStan

Install DUB and a D compiler with an ImportC-capable frontend version 2.112.0 or later and its C preprocessor. Put the compiler and DUB on `PATH`. DMD 2.112.0, DMD 2.114.0 and LDC 1.43.0 each passed the core tests and ran a standalone DStan application on Ubuntu x86-64. [DMD downloads](https://dlang.org/download.html) · [LDC releases](https://github.com/ldc-developers/ldc/releases)

Extract the complete `tinystan-0.3.3.tar.gz` release asset to a writable path without spaces. The example below uses DStan's default installation location. Use the release asset rather than GitHub’s automatic source archive, which omits Stan dependencies. Adjust `TINYSTAN` to point to the extracted directory containing `Makefile` and `stan/lib/stan_math`. [TinyStan 0.3.3 release](https://github.com/WardBrian/tinystan/releases/tag/v0.3.3)

```sh
export TINYSTAN="$HOME/.tinystan/tinystan-0.3.3"
make_exe="${MAKE:-make}"
command -v "$make_exe"
"$make_exe" --version
"$make_exe" -s -C "$TINYSTAN" print-CXX
```

Look for `GNU Make` version 3.82 or newer. The tested Ubuntu installation reported 4.3. DStan uses the `--eval` option for sources with Stan includes.

Expect `CXX = g++`. If `print-CXX` shows another compiler selected through `CXX` or TinyStan's `make/local`, set `cxx` to that compiler for the probe below.

## Check the compilers

```sh
model_dir="$(mktemp -d /tmp/dstan-check.XXXXXX)"
printf '%s\n' '#include <optional>' 'int main() { return *std::optional<int>{0}; }' |
    "$cxx" -std=c++17 -x c++ -o "$model_dir/check-cxx" - &&
    "$model_dir/check-cxx" && echo 'C++17 check passed'

dc="$(command -v dmd)"  # For LDC, use ldc2 here.
"$dc" --version
dub --version
dub test --compiler="$dc"
```

Seeing `C++17 check passed` confirms that the compiler found the standard library headers, linked an executable and ran it. The DUB unit tests exercise the D compiler's ImportC setup.

## Compile, load and sample a fresh model

Copy the Stan source into the directory created by the C++ probe so an old model binary cannot satisfy Make's timestamp check. TinyStan can reuse its built dependencies. On first use, its Makefile uses curl to fetch the Stan translator if it is missing. [Normal model](../tests/models/normal.stan) · [D example program](../examples/normal/app.d)

```sh
cp tests/models/normal.stan "$model_dir/normal.stan"
dub run --root=examples/normal --compiler="$dc" -- "$model_dir/normal.stan"
file examples/normal/dstan-normal "$model_dir/normal_model.so"
```

A successful run prints shape `[1, 4000, 8]` and a posterior mean for `theta` near 2.5. TinyStan names the compiled library `normal_model.so`. Check that `file` lists compatible architectures for the executable and the library, with ELF format. If loading fails, inspect the dependencies with `ldd "$model_dir/normal_model.so"`.

Continue with [the D example](getting-started.md#follow-one-run-in-d) to see where the eight columns come from.
