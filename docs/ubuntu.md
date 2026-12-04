# Set up DStan on Ubuntu

Start with the [shared prerequisites](getting-started.md#set-up-your-tools), then run these checks from the DStan checkout in one terminal.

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

## Point TinyStan at your installation

Set `TINYSTAN` to the directory you extracted during setup. Adjust this example path to match your installation.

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

Continue in the same terminal with [Read the model](getting-started.md#read-the-model).

## If the model fails to load

After running the tutorial, check that the D executable and model library both target your architecture. On Ubuntu, expect ELF binaries. Use `ldd` to inspect the model’s shared library dependencies.

```sh
file examples/normal/dstan-normal "$model_dir/normal_model.so"
ldd "$model_dir/normal_model.so"
```
