# Set up DStan on macOS

Start with the [shared prerequisites](getting-started.md#set-up-your-tools), then run these checks from the DStan checkout in one terminal.

## Install the C++ tools

Pushes and pull requests run CI on Windows and Ubuntu. To test Apple silicon, open [macOS integration](https://github.com/jmh530/dstan/actions/workflows/macos.yml) in GitHub Actions, choose **Run workflow** and select the branch you want to test. For a pull request, check that the run used the commit under review.

The [workflow](../.github/workflows/macos.yml) runs the core tests, C ABI fixtures, tutorial and full real-model integration suite. It also checks SIGINT recovery with one and two workers. The [0.2.0 run](https://github.com/jmh530/dstan/actions/runs/49643099520/job/152968689184) passed on Apple silicon with LDC 1.43.0 and TinyStan 0.3.3, including the incremental compilation tests. For 0.3.0, verify the workflow on the exact commit to tag and record the result in the [release checklist](release-checklist.md#dstan-030-preparation). Intel Macs remain untested.

If the Apple Command Line Tools are missing, run `xcode-select --install`, finish the installer, then check the selected developer directory, SDK and Apple Clang. [Apple Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools)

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

## Point TinyStan at your installation

Set `TINYSTAN` to the directory you extracted during setup. Adjust this example path to match your installation.

```sh
export TINYSTAN="$HOME/.tinystan/tinystan-0.3.3"
make_exe="${MAKE:-make}"
command -v "$make_exe"
"$make_exe" --version
"$make_exe" -s -C "$TINYSTAN" print-CXX
```

Use GNU Make 4 or newer for incremental builds and the full integration suite. Ordinary builds with Stan includes require the `--eval` option introduced in GNU Make 3.82. The normal model alone can pass with an older Make. If your Mac reports 3.81, run `brew install make`, set `export MAKE=gmake`, and repeat the checks above. [Homebrew GNU Make](https://formulae.brew.sh/formula/make)

Expect `CXX = clang++`. If `print-CXX` shows another compiler selected through `CXX` or TinyStan's `make/local`, set `cxx` to that compiler for the probe below.

## Check the compilers

```sh
model_dir="$(mktemp -d /tmp/dstan-check.XXXXXX)"
printf '%s\n' '#include <optional>' 'int main() { return *std::optional<int>{0}; }' |
    "$cxx" -std=c++17 -x c++ -o "$model_dir/check-cxx" - &&
    "$model_dir/check-cxx" && echo 'C++17 check passed'

dc="$(command -v ldc2)"  # For a matching DMD installation, use dmd here.
"$dc" --version
dub --version
dub test --compiler="$dc"
```

Seeing `C++17 check passed` confirms that the compiler found the standard library headers, linked an executable and ran it. The DUB unit tests exercise the D compiler's ImportC setup.

Continue in the same terminal with [Read the model](getting-started.md#read-the-model).

## If the model fails to load

After running the tutorial, check that the D executable and model library both target your architecture. On macOS, expect Mach-O binaries. Use `otool -L` to inspect the model’s shared library dependencies.

```sh
file examples/normal/dstan-normal "$model_dir/normal_model.so"
otool -L "$model_dir/normal_model.so"
```
