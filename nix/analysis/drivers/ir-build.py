"""Compile every production TU in the compile DB to LLVM bitcode.

usage: ir-build.py COMPILE_DB_DIR OUT_DIR IRFLAG...

Each TU is compiled with its own compile-DB command plus IRFLAGs (see
../../ir.nix), then `opt -passes=mem2reg` and `llvm-dis`. Output paths are
repo-relative (engine/src/flutter/...):

  OUT_DIR/bc/<path>.bc   OUT_DIR/ll/<path>.ll   OUT_DIR/coverage.txt
"""

import json
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

STORE_SOURCE = re.compile(r"^/nix/store/[a-z0-9]{32}-source/")


def main():
    db_dir, out = sys.argv[1:3]
    irflags = sys.argv[3:]
    with open(os.path.join(db_dir, "compile_commands.json")) as fh:
        db = json.load(fh)
    with open(os.path.join(db_dir, "prod-files.txt")) as fh:
        prod = {line.strip() for line in fh if line.strip()}
    units = [e for e in db if e["file"] in prod]

    def build(e):
        rel = STORE_SOURCE.sub("", e["file"])
        stem = os.path.splitext(rel)[0]
        obj = os.path.join(out, "obj", stem + ".o")
        bc = os.path.join(out, "bc", stem + ".bc")
        ll = os.path.join(out, "ll", stem + ".ll")
        for p in (obj, bc, ll):
            os.makedirs(os.path.dirname(p), exist_ok=True)
        args = e["arguments"]
        steps = [
            [args[0]] + irflags + args[1:-1] + ["-c", "-o", obj, args[-1]],
            ["opt", "-passes=mem2reg", obj, "-o", bc],
            ["llvm-dis", bc, "-o", ll],
        ]
        for cmd in steps:
            p = subprocess.run(cmd, cwd=e["directory"], capture_output=True,
                               text=True)
            if p.returncode != 0:
                return rel, f"{os.path.basename(cmd[0])} failed: " \
                            f"{p.stderr.strip()[:400]}"
        os.remove(obj)
        return rel, None

    jobs = int(os.environ.get("NIX_BUILD_CORES") or 0) or os.cpu_count() or 4
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        results = list(pool.map(build, units))

    failed = [(r, err) for r, err in results if err]
    with open(os.path.join(out, "coverage.txt"), "w") as fh:
        fh.write(f"TUs: {len(units)}  bitcode: {len(units) - len(failed)}  "
                 f"failed: {len(failed)}\n")
        for r, err in failed:
            fh.write(f"failed: {r}: {err}\n")
    print(f"engine-ir: {len(units) - len(failed)}/{len(units)} TUs")


if __name__ == "__main__":
    main()
