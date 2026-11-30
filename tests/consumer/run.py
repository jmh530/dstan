"""Build a fresh DUB consumer outside the checkout; optionally run its model."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--compiler", required=True)
parser.add_argument("--build-only", action="store_true")
parser.add_argument("dll_dirs", nargs="*", type=Path)
args = parser.parse_args()
compiler = shutil.which(args.compiler)
if compiler is None:
    parser.error(f"compiler executable not found: {args.compiler}")

fixture = Path(__file__).resolve().parent
repo = fixture.parents[1]
with tempfile.TemporaryDirectory(prefix="dstan-consumer-") as directory:
    project = Path(directory)
    manifest = {
        "name": "dstan-consumer",
        "targetType": "executable",
        "dependencies": {"dstan": {"path": repo.as_posix()}},
    }
    (project / "dub.json").write_text(json.dumps(manifest), encoding="utf-8")
    (project / "source").mkdir()
    shutil.copyfile(fixture / "app.d", project / "source" / "app.d")
    build_env = {**os.environ, "DUB_HOME": str(project / "dub-home")}
    build_env.pop("TINYSTAN", None)
    subprocess.run(["dub", "build", "--arch=x86_64", "--force", "--skip-registry=all",
                    "--compiler=" + os.path.abspath(compiler)], cwd=project, env=build_env, check=True)

    if not args.build_only:
        shutil.copyfile(repo / "tests/models/normal.stan", project / "normal.stan")
        executable = project / ("dstan-consumer.exe" if os.name == "nt" else "dstan-consumer")
        subprocess.run([executable, *(path.resolve() for path in args.dll_dirs)], cwd=project, check=True)
