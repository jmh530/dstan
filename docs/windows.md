# Set up DStan on native Windows x64

Start with the [shared prerequisites](getting-started.md#set-up-your-tools), then run these checks from the DStan checkout. The examples use PowerShell syntax. You can use another Windows shell by adapting the variable assignments and command syntax. GNU Make and MinGW-w64 build the Stan model, and the application loads the resulting DLL. If you use a Linux shell in WSL, follow the [Ubuntu guide](ubuntu.md).

## Install the build tools

The commands below use `C:/stan` as the parent directory. The Windows CI job uses the same layout under its temporary directory. [Windows integration workflow](../.github/workflows/test.yml)

### D compiler and preprocessor

The tested LDC setup used `cl.exe` from Visual Studio 2022 Build Tools with the x64 MSVC tools and Windows SDK. [Microsoft C++ Build Tools](https://visualstudio.microsoft.com/visual-cpp-build-tools/)

### GNU Make, C++ and the build shell

Extract `w64devkit-x64-2.11.0.7z.exe` so that `C:/stan/w64devkit/bin` contains `make.exe` and `g++.exe`. Install Git for Windows for its MSYS shell. GNU Make uses that shell internally when building TinyStan, even when you start the build from PowerShell. TinyStan's bundled TBB failed its runtime-version check with the default w64devkit shell and built successfully with Git's shell. [w64devkit 2.11.0](https://github.com/skeeto/w64devkit/releases/tag/v2.11.0) · [Git for Windows](https://gitforwindows.org/)

## Verify the tools

Run these commands from the DStan checkout. Adjust `$root` to match your installation. To check an existing GNU Make and C++ toolchain, skip the line that prepends w64devkit to `PATH`. Set `$sh` to a whitespace-free path to Git's `usr/bin/sh.exe`. The path shown uses the short name for `Program Files`. If that name is unavailable on your machine, use a Git installation in a directory such as `C:/Git`.

DStan uses `make` on `PATH` by default and honors the `MAKE` environment variable. If your GNU Make has another name, set `$env:MAKE` to its executable path before running the checks.

```powershell
$root = 'C:/stan'
$env:TINYSTAN = "$root/tinystan-0.3.3"
$tbb = "$env:TINYSTAN/stan/lib/stan_math/lib/tbb"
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

Set `$dc` to the compiler you installed. The examples use `--arch=x86_64` so the D application can load the x86-64 model DLL built by MinGW-w64. You can omit the flag when x86-64 is already your build target. The unit tests exercise ImportC and run without compiling a Stan model.

```powershell
$dc = (Get-Command dmd.exe).Source   # For LDC, use ldc2.exe here.
& $dc --version
dub --version
dub test --arch=x86_64 "--compiler=$dc"
```

Continue in the same terminal with [Read the model](getting-started.md#read-the-model). The tutorial passes `$tbb` to the example so Windows can find `tbb.dll`.

## If the model fails to load

TinyStan’s `normal_model.so` is a native Windows DLL. To run a precompiled model, pass its library path directly to `Model` and supply the directories containing its runtime DLLs. At load time, paths may contain spaces and accept either slash direction.

If loading fails with Windows error 126, inspect the binary with `objdump -p .\tests\models\normal_model.so | Select-String 'DLL Name:'` and check that Windows can find those DLLs and their dependencies. A different toolchain can produce a model that also needs a MinGW runtime DLL directory.
