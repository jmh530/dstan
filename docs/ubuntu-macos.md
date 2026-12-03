# Check the DStan toolchain on Ubuntu or macOS

Start with your platform below, then run the shared checks from the DStan checkout in the same terminal. DUB builds the D application. TinyStan uses GNU Make and a C++17 compiler to turn a Stan program into a model library. The final check compiles a fresh model, loads it and samples one chain. [CmdStan installation guide](https://mc-stan.org/docs/cmdstan-guide/installation.html)

## Ubuntu

These checks passed on Ubuntu 24.04 x86-64 under WSL. To install GNU Make, G++ and the `curl` and `file` utilities used below, run `sudo apt update` followed by `sudo apt install build-essential curl file`. In WSL, use the Linux D and C++ compilers and a separate TinyStan installation for Linux. [Ubuntu build-essential package](https://packages.ubuntu.com/noble/build-essential)

```sh
uname -sm
cxx=g++
command -v "$cxx"
"$cxx" --version
"$cxx" -dumpmachine
```

The tested toolchain reported `Linux x86_64`, GCC 13.3.0 and target `x86_64-linux-gnu`. LDC used `/usr/bin/cc` to preprocess the TinyStan C header.

## macOS

These are local verification instructions for Intel and Apple silicon Macs. DStan v0.1.0 has no qualified macOS configuration. If the Apple Command Line Tools are missing, run `xcode-select --install`, finish the installer, then check the selected developer directory, SDK and Apple Clang. [Apple Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools)

```sh
uname -sm
xcode-select -p
xcrun --sdk macosx --show-sdk-path
xcrun --find clang++
cxx=clang++
command -v "$cxx"
"$cxx" --version
"$cxx" -dumpmachine
```

The selected SDK should resolve to a directory and the compiler banner should identify Apple Clang for this setup. Match the D and C++ target architectures. A native Apple silicon shell reports `arm64` (also called `aarch64`) and an Intel shell reports `x86_64`. An Apple silicon Mac can also run an Intel shell under Rosetta. Keep builds for the two architectures in separate TinyStan and model directories.

## Verify GNU Make, C++17 and the D compiler

Install LDC and DUB for your platform and put their `bin` directory on `PATH`. DStan requires an ImportC-capable D frontend 2.112.0 or later and its C preprocessor. The Ubuntu checks used LDC 1.43.0. Extract the complete `tinystan-0.3.3.tar.gz` release asset to a writable path without spaces. The example below uses DStan's default installation location. Adjust `TINYSTAN` for your own installation. [LDC releases](https://github.com/ldc-developers/ldc/releases) · [TinyStan 0.3.3 release](https://github.com/WardBrian/tinystan/releases/tag/v0.3.3)

```sh
export TINYSTAN="$HOME/.tinystan/tinystan-0.3.3"
make_exe="${MAKE:-make}"
command -v "$make_exe"
"$make_exe" --version
"$make_exe" -s -C "$TINYSTAN" print-CXX
```

Look for `GNU Make` in the version output. Ubuntu reported version 4.3. With default compiler options, DStan uses `--eval` when a Stan source contains `#`, including `#include` directives. This requires GNU Make 3.82 or newer. The normal example has no includes and does not exercise this option. If your Mac reports 3.81, Homebrew provides a newer GNU Make with `brew install make`. Set `export MAKE=gmake` and repeat the checks above to select it for DStan as well. [GNU Make 3.82 release notes](https://raw.githubusercontent.com/mirror/make/3.82/NEWS) · [Homebrew GNU Make](https://formulae.brew.sh/formula/make)

TinyStan normally prints `CXX = g++` on Ubuntu and `CXX = clang++` on macOS. If `print-CXX` shows another compiler selected through `CXX` or TinyStan's `make/local`, set `cxx` to that compiler for the probe below.

```sh
model_dir="$(mktemp -d /tmp/dstan-check.XXXXXX)"
printf '%s\n' '#include <optional>' 'int main() { return *std::optional<int>{0}; }' |
    "$cxx" -std=c++17 -x c++ -o "$model_dir/check-cxx" - &&
    "$model_dir/check-cxx" && echo 'C++17 check passed'

dc="$(command -v ldc2)"
"$dc" --version
dub --version
dub test --compiler="$dc"
```

Seeing `C++17 check passed` confirms that the compiler found the standard library headers, linked an executable and ran it. The DUB unit tests exercise the D compiler's ImportC setup. Check the default target printed by LDC against the C++ target above.

## Compile, load and sample a fresh model

Copy the Stan source into the directory created by the C++ probe so an old model binary cannot satisfy Make's timestamp check. TinyStan can reuse its built dependencies. On first use, its Makefile uses curl to fetch the Stan translator if it is missing. [Normal model](../tests/models/normal.stan) · [D example program](../examples/normal/app.d)

```sh
cp tests/models/normal.stan "$model_dir/normal.stan"
dub run --root=examples/normal --compiler="$dc" -- "$model_dir/normal.stan"
file examples/normal/dstan-normal "$model_dir/normal_model.so"
```

A successful run prints shape `[1, 4000, 8]` and a posterior mean for `theta` near 2.5. The pinned Makefile uses the suffix `_model.so` on both platforms. Check that `file` lists compatible architectures for the executable and the library, with ELF format on Ubuntu or Mach-O on macOS. If loading fails, inspect the model's shared library dependencies with `ldd "$model_dir/normal_model.so"` on Ubuntu or `otool -L "$model_dir/normal_model.so"` on macOS.
