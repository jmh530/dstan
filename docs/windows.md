# Compile and run your first model on native Windows x64

DUB builds the D application with a D compiler and its ImportC preprocessor. To compile a `.stan` file, TinyStan also needs **GNU Make and a 64-bit C++17 compiler**. In the setup below, `make.exe` and `g++.exe` come from w64devkit and are on the current PowerShell session's `PATH`. As in the CmdStan installation guide, you can verify the tools by checking their versions and then compiling and sampling a small model. [CmdStan installation guide](https://mc-stan.org/docs/cmdstan-guide/installation.html)

## Install the tested toolchain

Use a writable directory without spaces for TinyStan and the DStan checkout. The commands below use `C:/stan` as the parent directory. The Windows CI job uses the same layout under its temporary directory. [Windows integration workflow](../.github/workflows/test.yml)

1. Install Windows x64 LDC 1.43.0 and put its `bin` directory on `PATH` for `ldc2.exe` and `dub.exe`. The verified setup used Visual Studio 2022 Build Tools with the x64 MSVC tools and Windows SDK. LDC found `cl.exe` there to preprocess DStan's TinyStan C header. [LDC 1.43.0](https://github.com/ldc-developers/ldc/releases/tag/v1.43.0) · [Microsoft C++ Build Tools](https://visualstudio.microsoft.com/visual-cpp-build-tools/) · [DStan compiler requirements](../README.md#build-the-d-library)
2. Extract `w64devkit-x64-2.11.0.7z.exe` so that `C:/stan/w64devkit/bin` contains `make.exe` and `g++.exe`. Install Git for Windows for its MSYS shell. TinyStan's bundled TBB failed its runtime-version check with the default w64devkit shell and built successfully with Git's shell. [w64devkit 2.11.0](https://github.com/skeeto/w64devkit/releases/tag/v2.11.0) · [Git for Windows](https://gitforwindows.org/)
3. Extract the complete release asset `tinystan-0.3.3.tar.gz` so that `C:/stan/tinystan-0.3.3` contains `Makefile`, `src/version.hpp` and `stan/lib/stan_math`. GitHub's automatic source archives omit the Stan dependencies. On first use, Make downloads the Stan translator with `curl` if `bin/stanc.exe` is missing. [TinyStan 0.3.3 release](https://github.com/WardBrian/tinystan/releases/tag/v0.3.3)

## Verify the tools in PowerShell

Run these commands from the DStan checkout. Adjust `$root` to match your installation. To check an existing GNU Make and C++ toolchain, skip the line that prepends w64devkit to `PATH`. Set `$sh` to a whitespace-free path to Git's `usr/bin/sh.exe`. The path shown uses the short name for `Program Files`. If that name is unavailable on your machine, use a Git installation in a directory such as `C:/Git`.

DStan uses `make` on `PATH` by default and honors the `MAKE` environment variable. If your GNU Make has another name, set `$env:MAKE` to its executable path before running the checks.

```powershell
$root = 'C:/stan'
$env:TINYSTAN = "$root/tinystan-0.3.3"
$env:PATH = "$root/w64devkit/bin;$env:PATH"
$sh = 'C:/Progra~1/Git/usr/bin/sh.exe'
$env:MAKEFLAGS = "SHELL=$sh O=1"
$dc = (Get-Command ldc2.exe).Source
$makeExe = if ($env:MAKE) { $env:MAKE } else { 'make.exe' }

Get-Command $makeExe, g++.exe -CommandType Application | Select-Object Name, Source
& $makeExe --version
g++ --version
g++ -dumpmachine
& $makeExe -C $env:TINYSTAN --no-print-directory print-CXX print-SHELL
```

Check that the executable paths belong to the toolchain you intended to use. With w64devkit 2.11.0, the output should show GNU Make 4.4.1, GCC 16.2.0 and target `x86_64-w64-mingw32`. TinyStan's Makefile should report `CXX = g++` and the Git shell you selected.

Check the D toolchain separately. The unit tests exercise ImportC and run without compiling a Stan model.

```powershell
& $dc --version
dub --version
dub test --arch=x86_64 "--compiler=$dc"
```

## Compile, load and sample

Use a fresh checkout for the first run, or copy `tests/models/normal.stan` into a fresh directory without spaces and pass that file below. This exercises the compiler even if you have an older compiled model elsewhere. Make can reuse TinyStan's existing libraries and precompiled header.

```powershell
$tbb = "$env:TINYSTAN/stan/lib/stan_math/lib/tbb"
dub run --root=examples/normal --arch=x86_64 "--compiler=$dc" -- "$PWD/tests/models/normal.stan" $tbb
```

The build writes `normal_model.so` beside the source. It is a native Windows DLL. The example loads it, draws one chain, and prints a shape of `[1, 4000, 8]` and a posterior mean for `theta` near 2.5. [Example program](../examples/normal/app.d) · [Stan model](../tests/models/normal.stan)

The argument `$tbb` tells the Windows loader where to find `tbb.dll`. It was the only additional DLL directory needed for this build. To run a precompiled model, pass its library path directly to `Model` and supply the directories containing its runtime DLLs. At load time, paths may contain spaces and accept either slash direction.

If loading fails with Windows error 126, inspect the binary with `objdump -p .\tests\models\normal_model.so | Select-String 'DLL Name:'` and check that Windows can find those DLLs and their dependencies. A different toolchain can produce a model that also needs a MinGW runtime DLL directory.
