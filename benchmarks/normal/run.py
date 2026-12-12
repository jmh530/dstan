"""Compare sequential normal-model fits through DStan and TinyStan Python."""
import argparse
import json
import math
from importlib.metadata import version
from pathlib import Path
import platform
import subprocess
import sys
from time import perf_counter_ns

import tinystan


def dstan_fits(library, repetitions):
    runner = Path(__file__).resolve().parent / ".dub/dstan-benchmark-normal"
    return json.loads(subprocess.check_output([runner, library, str(repetitions)], text=True))


def python_fits(library, repetitions):
    start = perf_counter_ns()
    model = tinystan.Model(str(library))
    setup_ns = perf_counter_ns() - start
    fits = []
    for _ in range(repetitions):
        start = perf_counter_ns()
        fit = model.sample('{"mu":2.5}', num_chains=1, seed=321, num_warmup=1000,
                           num_samples=4000, num_threads=1)
        sample_ns = perf_counter_ns() - start
        if fit.data.shape != (1, 4000, 8):
            raise ValueError(f"Unexpected Python draw shape: {fit.data.shape}")

        start = perf_counter_ns()
        mean = float(fit["theta"].mean())
        read_ns = perf_counter_ns() - start
        fits.append({"sample_ns": sample_ns, "theta_mean_ns": read_ns, "theta_mean": mean})
        del fit
    return {"setup_ns": setup_ns, "fits": fits}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("library", type=Path, help="normal_model.so built from tests/models/normal.stan")
    parser.add_argument("--compiler", required=True, type=Path, help="path to ldc2")
    parser.add_argument("--repetitions", type=int, default=5)
    parser.add_argument("--order", choices=("dstan-first", "python-first"), default="dstan-first",
                        help="which interface runs its fits first (default: dstan-first)")
    args = parser.parse_args()
    if args.repetitions < 1:
        parser.error("--repetitions must be positive")
    library = args.library.resolve(strict=True)
    compiler = args.compiler.resolve(strict=True)
    tiny_version = version("tinystan")
    if tiny_version != "0.3.3":
        parser.error(f"Expected TinyStan Python 0.3.3, found {tiny_version}")

    root = Path(__file__).resolve().parent
    banner = subprocess.check_output([compiler, "--version"], text=True).splitlines()[0]
    subprocess.run(["dub", "build", "--build=release", f"--compiler={compiler}"],
                   cwd=root, stdout=sys.stderr, check=True)
    if args.order == "dstan-first":
        d = dstan_fits(library, args.repetitions)
        py = python_fits(library, args.repetitions)
    else:
        py = python_fits(library, args.repetitions)
        d = dstan_fits(library, args.repetitions)
    if len(d["fits"]) != args.repetitions:
        raise ValueError("Unexpected DStan repetition count")
    for i, (left, right) in enumerate(zip(d["fits"], py["fits"]), 1):
        a, b = left["theta_mean"], right["theta_mean"]
        if not (abs(a - 2.5) < 0.1 and math.isclose(a, b, rel_tol=0, abs_tol=1e-10)):
            raise ValueError(f"Fit {i}: unexpected posterior means (DStan {a}, Python {b})")

    print(json.dumps({"platform": platform.platform(), "compiler": banner,
                      "python": platform.python_version(), "tinystan": tiny_version,
                      "library": str(library), "order": args.order,
                      "dstan": d, "tinystan_python": py}, indent=2))


if __name__ == "__main__":
    main()
