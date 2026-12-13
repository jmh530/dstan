"""Compare fresh and reused normal-model draw buffers with TinyStan Python."""
import argparse
import json
import math
from importlib.metadata import version
from pathlib import Path
import platform
import subprocess
import sys


ORDERS = {
    "dstan-first": ("dstan", "dstan_into", "tinystan_python"),
    "python-first": ("tinystan_python", "dstan_into", "dstan"),
    "reuse-first": ("dstan_into", "dstan", "tinystan_python"),
    "reuse-python": ("dstan_into", "tinystan_python", "dstan"),
    "dstan-python": ("dstan", "tinystan_python", "dstan_into"),
    "python-dstan": ("tinystan_python", "dstan", "dstan_into"),
}


def validate(results, repetitions):
    reference = None
    for method, result in results.items():
        if len(result["fits"]) != repetitions:
            raise ValueError(f"Unexpected repetition count for {method}")
        for i, fit in enumerate(result["fits"], 1):
            mean = fit["theta_mean"]
            if reference is None:
                reference = fit
            if not (abs(mean - 2.5) < 0.1 and
                    math.isclose(mean, reference["theta_mean"], rel_tol=0, abs_tol=1e-10)):
                raise ValueError(f"{method} fit {i}: unexpected posterior mean {mean}")
            if fit["sha256"] != reference["sha256"]:
                raise ValueError(f"{method} fit {i}: draw buffers differ")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("library", type=Path, help="normal_model.so or wide_model.so")
    parser.add_argument("--compiler", required=True, type=Path, help="path to ldc2")
    parser.add_argument("--repetitions", type=int, default=5)
    parser.add_argument("--draws", type=int, default=4000, help="saved draws, at least 4000")
    parser.add_argument("--columns", type=int, default=8, help="total columns, use wide_model.so above 8")
    parser.add_argument("--order", choices=ORDERS, default="dstan-first")
    args = parser.parse_args()
    if args.repetitions < 1:
        parser.error("--repetitions must be positive")
    if args.draws < 4000 or args.columns < 8:
        parser.error("expected at least 4000 draws and 8 columns")
    if args.draws * args.columns > 2**31 - 1:
        parser.error("draw buffer exceeds TinyStan's signed per-chain limit")
    library = args.library.resolve(strict=True)
    compiler = args.compiler.resolve(strict=True)
    tiny_version = version("tinystan")
    if tiny_version != "0.3.3":
        parser.error(f"Expected TinyStan Python 0.3.3, found {tiny_version}")

    root = Path(__file__).resolve().parent
    banner = subprocess.check_output([compiler, "--version"], text=True).splitlines()[0]
    subprocess.run(["dub", "build", "--build=release", f"--compiler={compiler}"],
                   cwd=root, stdout=sys.stderr, check=True)
    data = {"mu": 2.5}
    if args.columns > 8:
        data["extra"] = args.columns - 8
    common = [library, str(args.repetitions), str(args.draws), str(args.columns), json.dumps(data)]
    results = {}
    for method in ORDERS[args.order]:
        if method == "tinystan_python":
            command = [sys.executable, root / "python_fits.py", *common]
        else:
            command = [root / ".dub/dstan-benchmark-normal", *common, method]
        results[method] = json.loads(subprocess.check_output(command, text=True))
    validate(results, args.repetitions)
    print(json.dumps({"platform": platform.platform(), "compiler": banner,
                      "python": platform.python_version(), "tinystan": tiny_version,
                      "library": str(library), "order": args.order, "methods": ORDERS[args.order],
                      "draws": args.draws, "columns": args.columns,
                      "output_bytes": args.draws * args.columns * 8, **results}, indent=2))


if __name__ == "__main__":
    main()
