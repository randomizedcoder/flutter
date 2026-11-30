"""Run the Clang Static Analyzer over every production TU in the compile DB.

usage: analyzer-driver.py COMPILE_DB_DIR OUTPUT_DIR

Each entry in compile_commands.json is the full clang++ (cc-wrapper)
command without -c/-o (see gen-compile-db.py); the analyser flags are
inserted after the compiler, so it sees exactly the flags the build did.
Only files listed in prod-files.txt are analysed: unit tests are not
reported on.

Writes report.txt (grouped by TU), unique.txt (deduplicated diagnostics:
header findings repeat per TU), count.txt, by-checker.txt and coverage.txt.
"""

import json
import os
import re
import subprocess
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

ANALYZER_FLAGS = [
    "--analyze", "-ferror-limit=0",
    "-Xanalyzer", "-analyzer-output=text",
    "-Xanalyzer", "-analyzer-checker=core,cplusplus,deadcode,security,unix,"
    "nullability,optin.portability,optin.cplusplus,"
    "alpha.core,alpha.cplusplus,alpha.security,alpha.unix",
    # alpha.core.CastToStruct/FixedAddr/Conversion: casts of GObject and
    # integer constants all over the GTK code; analysis-gcc-warnings reports
    # conversions.
    "-Xanalyzer", "-analyzer-disable-checker="
    "security.insecureAPI.DeprecatedOrUnsafeBufferHandling,"
    "alpha.core.CastToStruct,alpha.core.FixedAddr,alpha.core.Conversion",
    # alpha.cplusplus iterator checkers refuse to run without this.
    "-Xanalyzer", "-analyzer-config",
    "-Xanalyzer", "aggressive-binary-operation-simplification=true",
    "-o", "/dev/null",
]

FINDING = re.compile(r":\d+:\d+: warning: ")
CHECKER = re.compile(r"\[([a-zA-Z0-9_.-]+)\]$")
TIMEOUT = 900


def main():
    db_dir, output_dir = sys.argv[1:3]

    with open(os.path.join(db_dir, "compile_commands.json")) as fh:
        db = json.load(fh)
    with open(os.path.join(db_dir, "prod-files.txt")) as fh:
        prod = {line.strip() for line in fh if line.strip()}

    units = [e for e in db if e["file"] in prod]

    def analyze(e):
        args = e["arguments"]
        cmd = [args[0]] + ANALYZER_FLAGS + args[1:]
        try:
            p = subprocess.run(cmd, cwd=e["directory"], capture_output=True,
                               text=True, timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            return e["file"], "timeout", ""
        status = "ok" if p.returncode == 0 or FINDING.search(p.stderr) \
            else f"exit {p.returncode}"
        return e["file"], status, p.stderr

    jobs = int(os.environ.get("NIX_BUILD_CORES") or 0) or os.cpu_count() or 4
    unique = set()
    failed = []
    with open(os.path.join(output_dir, "report.txt"), "w") as report, \
            ThreadPoolExecutor(max_workers=jobs) as pool:
        for path, status, err in pool.map(analyze, units):
            if status != "ok":
                failed.append(f"{path}: {status}")
            hits = [ln for ln in err.splitlines() if FINDING.search(ln)]
            if hits or status != "ok":
                report.write(f"== {path} ({status}) ==\n{err}\n")
            unique.update(hits)

    by_checker = Counter()
    for h in unique:
        m = CHECKER.search(h)
        by_checker[m.group(1) if m else "?"] += 1

    with open(os.path.join(output_dir, "unique.txt"), "w") as fh:
        fh.writelines(h + "\n" for h in sorted(unique))
    with open(os.path.join(output_dir, "count.txt"), "w") as fh:
        fh.write(f"{len(unique)}\n")
    with open(os.path.join(output_dir, "by-checker.txt"), "w") as fh:
        for name, n in by_checker.most_common():
            fh.write(f"{n:6} {name}\n")
    with open(os.path.join(output_dir, "coverage.txt"), "w") as fh:
        fh.write(f"units={len(units)} failed={len(failed)} "
                 f"findings={len(unique)}\n")
        fh.writelines(f + "\n" for f in failed)

    print(f"clang-analyzer: {len(unique)} unique findings, "
          f"{len(units)} TUs, {len(failed)} failed")


if __name__ == "__main__":
    main()
