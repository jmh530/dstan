"""Validate paired D allocation measurements and optional TinyStan link counters."""
import argparse
import csv
import hashlib
import io
import json
from pathlib import Path
import subprocess


def native_fits(directory, draws, columns, digest):
    executable = directory / ("profile-normal" if columns == 8 else "profile-wide")
    result = subprocess.run([executable, str(draws), str(columns)], capture_output=True)
    if result.returncode:
        raise RuntimeError(f"{executable} failed ({result.returncode}): {result.stderr.decode()}")
    if hashlib.sha256(result.stdout).hexdigest().upper() != digest:
        raise ValueError("TinyStan and DStan returned different draws")
    fields = ("malloc", "realloc", "new", "new_array")
    fits = []
    for i, line in enumerate(result.stderr.decode().splitlines(), 1):
        row = list(map(int, line.split(",")))
        if (row[:3] != [draws, columns, i] or len(row) != 3 + 2 * len(fields)
                or any(value < 0 for value in row[3:])):
            raise ValueError(f"Invalid native counters: {line}")
        if not any(row[3::2]):
            raise ValueError("No native requests observed. Check the linker wrapping flags.")
        fits.append({name: {"calls": calls, "bytes": size}
                     for name, calls, size in zip(fields, row[3::2], row[4::2])})
    if len(fits) != 5:
        raise ValueError("Expected five native fits")
    return fits


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model_dir", type=Path)
    parser.add_argument("--native", action="store_true", help="also run the GNU linker probes")
    args = parser.parse_args()
    directory = args.model_dir.resolve(strict=True)
    runner = Path(__file__).resolve().parent / ".dub/dstan-benchmark-allocations"
    shapes = [(4000, 8), (40000, 8), (400000, 8), (4000, 128), (4000, 1024)]
    reports = []
    for draws, columns in shapes:
        reports.append({"draws": draws, "columns": columns, "payload": draws * columns * 8,
                        "gc_bytes": []})
    for first, flags in [("sample", []), ("sampleInto", ["--reuse-first"])]:
        command = [runner, directory / "normal_model.so", directory / "wide_model.so", *flags]
        rows = list(csv.DictReader(io.StringIO(subprocess.check_output(command, text=True))))
        if len(rows) != len(shapes) * 5:
            raise ValueError("Unexpected number of D fits")
        for i, row in enumerate(rows):
            report = reports[i // 5]
            if (row.pop("first") != first or int(row.pop("fit")) != i % 5 + 1
                    or any(int(row.pop(key)) != report[key] for key in ("draws", "columns", "payload"))):
                raise ValueError("Unexpected D fit order or dimensions")
            digest = row.pop("sha256")
            if digest != report.setdefault("sha256", digest):
                raise ValueError("D draws differ across repetitions or call orders")
            if i % 5 == 0:
                report["gc_bytes"].append({"first": first, "setup": int(row["setup"]),
                                           "required_count": int(row["required_count"]),
                                           "buffer": int(row["buffer"]), "fits": []})
            report["gc_bytes"][-1]["fits"].append({
                key: int(row[key]) for key in ("sample", "sample_into", "wrap", "bind", "read")})
    if args.native:
        for report in reports:
            report["native_requests"] = native_fits(
                directory, report["draws"], report["columns"], report["sha256"])
    print(json.dumps(reports, indent=2))


if __name__ == "__main__":
    main()
