"""Summarize independent runs of the DStan compilation benchmark."""
import argparse
import json
from pathlib import Path
from statistics import median


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports", type=Path, nargs="+")
    args = parser.parse_args()
    phases = ("fresh", "unchanged", "first_open", "reopen", "include_fresh", "include_repeat")
    samples = {phase: [] for phase in phases}
    directories = set()
    for path in args.reports:
        try:
            run = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as error:
            parser.error(f"{path}: {error}")
        directory = run.get("directory") if isinstance(run, dict) else None
        if not isinstance(directory, str) or not directory:
            parser.error(f"{path}: expected a benchmark directory")
        if directory in directories:
            parser.error(f"{path}: duplicate benchmark directory")
        directories.add(directory)
        for phase in phases:
            value = run.get(phase + "_ns")
            repeated = phase in ("unchanged", "reopen")
            times = value if repeated else [value]
            if (not isinstance(times, list) or len(times) != (7 if repeated else 1)
                    or any(type(t) is not int or t <= 0 for t in times)):
                parser.error(f"{path}: invalid timings for {phase}")
            samples[phase].extend(times)

    print("phase count median_ms min_ms max_ms")
    for phase, times in samples.items():
        stats = (median(times), min(times), max(times))
        print(phase, len(times), *(f"{t / 1e6:.4f}" for t in stats))


if __name__ == "__main__":
    main()
