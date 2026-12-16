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
    revisions = ("include_edit_repeat", "include_revert", "include_revert_open")
    revision_fields = {phase + "_ns" for phase in revisions} | {"before_edit_bytes", "after_revert_bytes"}
    series = None
    sizes = {}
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
        # Reports from the original benchmark have no mode, edit or size fields.
        current = "legacy"
        extended = bool(revision_fields.intersection(run))
        if extended or {"incremental", "artifact_bytes", "include_edit_ns"}.intersection(run):
            if type(run.get("incremental")) is not bool:
                parser.error(f"{path}: expected a boolean incremental flag")
            current = "incremental" if run["incremental"] else "default"
        if series is not None and series != (current, extended):
            parser.error(f"{path}: expected reports from a single build mode and format")
        if series is None:
            series = current, extended
            if current != "legacy":
                samples["include_edit"] = []
                sizes["artifact_bytes"] = []
            if extended:
                samples.update({phase: [] for phase in revisions})
                sizes["before_edit_bytes"] = []
                sizes["after_revert_bytes"] = []
        for field, values in sizes.items():
            size = run.get(field)
            if type(size) is not int or size <= 0:
                parser.error(f"{path}: invalid {field}")
            values.append(size)
        for phase in samples:
            value = run.get(phase + "_ns")
            repeated = phase in ("unchanged", "reopen")
            times = value if repeated else [value]
            if (not isinstance(times, list) or len(times) != (7 if repeated else 1)
                    or any(type(t) is not int or t <= 0 for t in times)):
                parser.error(f"{path}: invalid timings for {phase}")
            samples[phase].extend(times)

    for field, values in sizes.items():
        print(series[0], "median_" + field, median(values))
    print("phase count median_ms min_ms max_ms")
    for phase, times in samples.items():
        stats = (median(times), min(times), max(times))
        print(phase, len(times), *(f"{t / 1e6:.4f}" for t in stats))


if __name__ == "__main__":
    main()
