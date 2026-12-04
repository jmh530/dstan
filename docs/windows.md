# Set up DStan on native Windows x64

DUB builds the D application with your choice of DMD or LDC. The examples use PowerShell syntax. You can use another Windows shell by adapting the variable assignments and command syntax. GNU Make and MinGW-w64 build the Stan model, and the application loads the resulting DLL. If you use a Linux shell in WSL, follow the [Ubuntu guide](ubuntu.md).

## Install the build tools

Use a writable directory without spaces for TinyStan and the DStan checkout. The commands below use `C:/stan` as the parent directory. The Windows CI job uses the same layout under its temporary directory. [Windows integration workflow](../.github/workflows/test.yml)

### D compiler and preprocessor

Install DMD or LDC for Windows x64 and make the compiler and DUB available on `PATH`. DMD 2.112.0, DMD 2.114.0 and LDC 1.43.0 each passed the core tests and ran a standalone DStan application. DStan uses ImportC to read the TinyStan C header, so the compiler also needs a C preprocessor. The tested LDC setup used `cl.exe` from Visual Studio 2022 Build Tools with the x64 MSVC tools and Windows SDK. [DMD downloads](https://dlang.org/download.html) · [LDC 1.43.0](https://github.com/ldc-developers/ldc/releases/tag/v1.43.0) · [Microsoft C++ Build Tools](https://visualstudio.microsoft.com/visual-cpp-build-tools/)

### GNU Make, C++ and the build shell

Extract `w64devkit-x64-2.11.0.7z.exe` so that `C:/stan/w64devkit/bin` contains `make.exe` and `g++.exe`. Install Git for Windows for its MSYS shell. GNU Make uses that shell internally when building TinyStan, even when you start the build from PowerShell. TinyStan's bundled TBB failed its runtime-version check with the default w64devkit shell and built successfully with Git's shell. [w64devkit 2.11.0](https://github.com/skeeto/w64devkit/releases/tag/v2.11.0) · [Git for Windows](https://gitforwindows.org/)

### TinyStan

Extract the complete release asset `tinystan-0.3.3.tar.gz` so that `C:/stan/tinystan-0.3.3` contains `Makefile`, `src/version.hpp` and `stan/lib/stan_math`. GitHub's automatic source archives omit the Stan dependencies. On first use, Make downloads the Stan translator with `curl` if `bin/stanc.exe` is missing. [TinyStan 0.3.3 release](https://github.com/WardBrian/tinystan/releases/tag/v0.3.3)

## Verify the tools

Run these commands from the DStan checkout. Adjust `$root` to match your installation. To check an existing GNU Make and C++ toolchain, skip the line that prepends w64devkit to `PATH`. Set `$sh` to a whitespace-free path to Git's `usr/bin/sh.exe`. The path shown uses the short name for `Program Files`. If that name is unavailable on your machine, use a Git installation in a directory such as `C:/Git`.

DStan uses `make` on `PATH` by default and honors the `MAKE` environment variable. If your GNU Make has another name, set `$env:MAKE` to its executable path before running the checks.

```powershell
$root = 'C:/stan'
$env:TINYSTAN = "$root/tinystan-0.3.3"
$env:PATH = "$root/w64devkit/bin;$env:PATH"
$sh = 'C:/Progra~1/Git/usr/bin/sh.exe'
$env:MAKEFLAGS = "SHELL=$sh O=1"
$makeExe = if ($env:MAKE) { $env:MAKE } else { 'make.exe' }

Get-Command $makeExe, g++.exe -CommandType Application | Select-Object Name, Source
& $makeExe --version
g++ --version
g++ -dumpmachine
& $makeExe -C $env:TINYSTAN --no-print-directory print-CXX print-SHELL
```

Check that the executable paths belong to the toolchain you intended to use. With w64devkit 2.11.0, the output should show GNU Make 4.4.1, GCC 16.2.0 and target `x86_64-w64-mingw32`. TinyStan's Makefile should report `CXX = g++` and the Git shell you selected.

Set `$dc` to the compiler you installed, then use the same selection for the unit tests and the example. The unit tests exercise ImportC and run without compiling a Stan model.

```powershell
$dc = (Get-Command dmd.exe).Source   # For LDC, use ldc2.exe here.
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

Continue with [the D example](getting-started.md#follow-one-run-in-d) to see how the program reads the sampled values.
