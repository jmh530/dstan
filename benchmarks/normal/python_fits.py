"""Measure TinyStan Python in a fresh process for an independent peak RSS."""
import hashlib
import json
from pathlib import Path
import sys
from time import perf_counter_ns

import tinystan


def python_fits(library, repetitions, draws, columns, data):
    start = perf_counter_ns()
    model = tinystan.Model(library)
    setup_ns = perf_counter_ns() - start
    fits = []
    for _ in range(repetitions):
        start = perf_counter_ns()
        fit = model.sample(data, num_chains=1, seed=321, num_warmup=1000,
                           num_samples=draws, num_threads=1)
        sample_ns = perf_counter_ns() - start
        if fit.data.shape != (1, draws, columns):
            raise ValueError(f"Unexpected Python draw shape: {fit.data.shape}")

        start = perf_counter_ns()
        mean = float(fit["theta"].mean())
        read_ns = perf_counter_ns() - start
        digest = hashlib.sha256(fit.data).hexdigest().upper()
        fits.append({"sample_ns": sample_ns, "theta_mean_ns": read_ns,
                     "theta_mean": mean, "sha256": digest})
        del fit
    status = Path("/proc/self/status").read_text().splitlines()
    peak = next(int(line.split()[1]) for line in status if line.startswith("VmHWM:"))
    return {"setup_ns": setup_ns, "buffer_ns": 0, "fits": fits, "peak_rss_kib": peak}


if __name__ == "__main__":
    library, repetitions, draws, columns, data = sys.argv[1:]
    print(json.dumps(python_fits(library, int(repetitions), int(draws), int(columns), data)))
