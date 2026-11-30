"""Run borrIR (LLVM IR borrow checker) over the engine subset's per-TU IR.

usage: borrir-driver.py IR_DIR OUTPUT_DIR SELFTEST_BAD_LL SELFTEST_GOOD_LL

IR_DIR is ../../ir.nix's $out/ll. Each .ll has LLVM's #dbg_* debug records
blanked first (borrIR's parser rejects them; blanking keeps line numbers),
then `borrir check --format json` runs per TU, in parallel.

The self-test runs first on two small C++ files built with the same flags.
If borrIR misses the seeded bugs it is blind on this IR, and the driver
exits 1. Findings never fail the build.

Writes:
  report.txt        findings as "engine/src/flutter/x.cc:LINE:COL: error: [E0002] msg"
                    (source locations via !dbg), each with its IR line
  by-rule.txt       finding count per rule
  by-file.txt       finding count per source file
  literal-args.txt  E0004 on string literals (@.str*), kept out of the
                    report: C's const does not survive into IR, so every
                    literal passed to a call looks like a mutable borrow
  parse-errors.txt  E0000: TUs borrIR could not parse (not findings)
  coverage.txt      TUs checked / unparsable / failed
  selftest.txt      the self-test table
"""

import json
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

RULES = {
    "E0000": "IR parse error",
    "E0001": "use after move",
    "E0002": "use after free / double free",
    "E0003": "mutable aliasing (noalias)",
    "E0004": "write through readonly",
    "E0005": "dangling stack escape",
    "E0006": "mutate while borrowed",
    "E0007": "owned heap leak",
    "E0008": "CFG merge ownership conflict",
    "W0001": "provenance lost (inttoptr)",
}

TIMEOUT = 600

LITERAL_BORROW = re.compile(r"immutable borrow `@\.str")

# Build roots stripped from DIFile paths: the Nix sandbox (/build/<src>/)
# and source trees in the store (/nix/store/<hash>-source/), which is where
# the compile DB points.
SANDBOX_ROOT = re.compile(r"^(/build/[^/]+/|/nix/store/[a-z0-9]{32}-source/)")

DBG_RECORD = re.compile(r"^\s*#dbg_\w+\(")
DBG_REF = re.compile(r"!dbg !(\d+)")
METADATA = re.compile(r"^!(\d+) = (?:distinct )?!(\w+)\((.*)\)\s*$")
FIELD = re.compile(r'(\w+): ("(?:[^"\\]|\\.)*"|!\d+|-?\d+)')


def source_path(filename, directory):
    """DIFile -> path relative to the source root, e.g.
    engine/src/flutter/fml/base32.cc.

    Relative names are joined with their directory; the sandbox build root
    (/build/<src>/) or the store source root is stripped.
    """
    path = filename
    if directory and not os.path.isabs(filename):
        path = os.path.normpath(os.path.join(directory, filename))
    return SANDBOX_ROOT.sub("", path)


def strip_dbg_records(text):
    return "\n".join(
        "" if DBG_RECORD.match(line) else line for line in text.split("\n")
    )


def run_borrir(path):
    """Return (results, error). results: one JSON object per checked file."""
    try:
        proc = subprocess.run(
            ["borrir", "check", "--format", "json", "--no-color", path],
            capture_output=True, text=True, timeout=TIMEOUT,
        )
    except subprocess.TimeoutExpired:
        return [], f"timeout after {TIMEOUT}s"

    results = []
    for line in proc.stdout.splitlines():
        if line.startswith("{"):
            results.append(json.loads(line))

    # exit 1 with JSON on stdout just means findings
    if not results:
        return [], f"exit {proc.returncode}: {proc.stderr.strip()[:500]}"
    return results, None


class DebugMap:
    """Resolve !dbg ids in one module to (file, line, col)."""

    def __init__(self, text):
        self.nodes = {}
        for line in text.splitlines():
            if not line.startswith("!"):
                continue
            m = METADATA.match(line)
            if m:
                fields = {k: v.strip('"') for k, v in FIELD.findall(m.group(3))}
                self.nodes[m.group(1)] = (m.group(2), fields)

    def _file(self, scope, depth=0):
        node = self.nodes.get(scope.lstrip("!"))
        if node is None or depth > 32:
            return None
        kind, fields = node
        if kind == "DIFile":
            return source_path(fields.get("filename", ""),
                               fields.get("directory", ""))
        if "file" in fields:
            return self._file(fields["file"], depth + 1)
        if "scope" in fields:
            return self._file(fields["scope"], depth + 1)
        return None

    def resolve(self, ir_text):
        m = DBG_REF.search(ir_text or "")
        if not m:
            return None
        node = self.nodes.get(m.group(1))
        if node is None or node[0] != "DILocation":
            return None
        fields = node[1]
        src = self._file(fields.get("scope", ""))
        if src is None:
            return None
        return src, fields.get("line", "0"), fields.get("column", "0")


def check_tu(ir_dir, rel, tmp):
    """Check one TU. Returns (rel, findings, parse_errors, error)."""
    with open(os.path.join(ir_dir, rel), errors="replace") as f:
        text = f.read()

    stripped = os.path.join(tmp, rel.replace("/", "__"))
    with open(stripped, "w") as f:
        f.write(strip_dbg_records(text))

    results, error = run_borrir(stripped)
    if error:
        return rel, [], [], error

    dmap = None
    findings, parse_errors = [], []
    for res in results:
        for d in res.get("diagnostics", []):
            span = d.get("span", {})
            if d["code"] == "E0000":
                parse_errors.append(
                    f"{rel}:{span.get('line', 0)}: {d['message']}"
                )
                continue
            if dmap is None:
                dmap = DebugMap(text)
            loc = dmap.resolve(span.get("text"))
            if loc:
                where = "{}:{}:{}".format(*loc)
            else:
                where = f"{rel}:{span.get('line', 0)}:{span.get('col', 0)}"
            findings.append({
                "where": where,
                "code": d["code"],
                "severity": d.get("severity", "error"),
                "function": d.get("function", "?"),
                "message": d.get("message", ""),
                "ir": (span.get("text") or "").strip(),
                "help": d.get("help"),
            })
    return rel, findings, parse_errors, None


def collect(paths_by_rel, ir_dir, tmp):
    jobs = int(os.environ.get("NIX_BUILD_CORES") or 0) or os.cpu_count() or 1
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        return list(pool.map(lambda r: check_tu(ir_dir, r, tmp), paths_by_rel))


# Self-test table. gate=False rows record known borrIR behaviour: a change
# is reported but does not fail the build.
SELFTEST = [
    {
        "description": "use after free is reported",
        "file": "bad", "function": "use_after_free", "code": "E0002",
        "expected": True, "gate": True,
    },
    {
        "description": "double free is reported",
        "file": "bad", "function": "double_free", "code": "E0002",
        "expected": True, "gate": True,
    },
    {
        "description": "free after last use: no use-after-free",
        "file": "good", "function": "use_after_free", "code": "E0002",
        "expected": False, "gate": True,
    },
    {
        "description": "single free: no double free",
        "file": "good", "function": "double_free", "code": "E0002",
        "expected": False, "gate": True,
    },
    {
        "description": "#dbg records stripped: module parses",
        "file": "bad", "function": None, "code": "E0000",
        "expected": False, "gate": True,
    },
    {
        "description": "known false positive: NULL-check early return "
                       "reported as a leak",
        "file": "good", "function": "use_after_free", "code": "E0007",
        "expected": True, "gate": False,
    },
]


SOURCE_PATH_CASES = [
    {
        "description": "absolute store source path (compile-DB layout)",
        "filename": "/nix/store/kjzdis6nc1fm0dpyridzx4v7mlxdg883-source/"
                    "engine/src/flutter/fml/base32.cc",
        "directory": "/nix/store/g9la2wx6fc9r0nripdqil24k2bijknjg-db",
        "expected": "engine/src/flutter/fml/base32.cc",
    },
    {
        "description": "relative header climbs out of the directory",
        "filename": "../../fml/logging.h",
        "directory": "/nix/store/kjzdis6nc1fm0dpyridzx4v7mlxdg883-source/"
                     "engine/src/flutter/shell",
        "expected": "engine/src/fml/logging.h",
    },
    {
        "description": "sandbox build root is stripped",
        "filename": "fl_value.cc",
        "directory": "/build/source/engine/src/flutter/shell/platform/linux",
        "expected": "engine/src/flutter/shell/platform/linux/fl_value.cc",
    },
    {
        "description": "dependency header in the store is kept",
        "filename": "/nix/store/x-glib-2.90.1-dev/include/glib-2.0/glib.h",
        "directory": "",
        "expected": "/nix/store/x-glib-2.90.1-dev/include/glib-2.0/glib.h",
    },
    {
        "description": "store path that is not a -source tree is kept",
        "filename": "/nix/store/kjzdis6nc1fm0dpyridzx4v7mlxdg883-shim/a.h",
        "directory": "",
        "expected": "/nix/store/kjzdis6nc1fm0dpyridzx4v7mlxdg883-shim/a.h",
    },
    {
        "description": "no directory: filename unchanged",
        "filename": "gen.cc", "directory": "",
        "expected": "gen.cc",
    },
    {
        "description": "non-sandbox absolute path is not stripped",
        "filename": "a.cc", "directory": "/home/u/proj",
        "expected": "/home/u/proj/a.cc",
    },
]


def test_source_path():
    ok = True
    for row in SOURCE_PATH_CASES:
        got = source_path(row["filename"], row["directory"])
        if got != row["expected"]:
            ok = False
            print(f"source_path FAIL: {row['description']}: "
                  f"expected {row['expected']!r}, got {got!r}", file=sys.stderr)
    return ok


def selftest(bad, good, tmp, out):
    seen = {}
    for name, path in (("bad", bad), ("good", good)):
        ir_dir, rel = os.path.split(path)
        _, findings, parse_errors, error = check_tu(ir_dir, rel, tmp)
        if error:
            print(f"borrir self-test: {name}: {error}", file=sys.stderr)
            return False
        hits = {(f["function"].lstrip("@"), f["code"]) for f in findings}
        if parse_errors:
            hits.add((None, "E0000"))
        seen[name] = hits

    ok = True
    lines = []
    for row in SELFTEST:
        hits = seen[row["file"]]
        if row["function"] is None:
            got = any(code == row["code"] for _, code in hits)
        else:
            got = (row["function"], row["code"]) in hits
        if got == row["expected"]:
            status = "PASS"
        elif row["gate"]:
            status = "FAIL"
            ok = False
        else:
            status = "CHANGED"
        lines.append(
            f"{status:8} {row['file']:5} {row['code']} "
            f"expected={row['expected']!s:5} got={got!s:5} {row['description']}"
        )

    with open(os.path.join(out, "selftest.txt"), "w") as f:
        f.write("\n".join(lines) + "\n")
    print("\n".join(lines))
    return ok


def main():
    ir_dir, out, bad, good = sys.argv[1:5]

    if not test_source_path():
        sys.exit(1)

    with tempfile.TemporaryDirectory() as tmp:
        if not selftest(bad, good, tmp, out):
            print("borrir self-test failed: borrIR is blind on this IR "
                  "(see selftest.txt)", file=sys.stderr)
            sys.exit(1)

        rels = sorted(
            os.path.relpath(os.path.join(d, f), ir_dir)
            for d, _, files in os.walk(ir_dir)
            for f in files if f.endswith(".ll")
        )
        results = collect(rels, ir_dir, tmp)

    by_rule, by_file = Counter(), Counter()
    unparsable, failed = [], []
    literals = 0
    with open(os.path.join(out, "report.txt"), "w") as report, \
         open(os.path.join(out, "literal-args.txt"), "w") as lits, \
         open(os.path.join(out, "parse-errors.txt"), "w") as perr:
        for rel, findings, parse_errors, error in results:
            if error:
                failed.append(f"{rel}: {error}")
                continue
            if parse_errors:
                unparsable.append(rel)
                perr.write("\n".join(parse_errors) + "\n")
                continue
            for f in findings:
                if f["code"] == "E0004" and LITERAL_BORROW.search(f["message"]):
                    literals += 1
                    lits.write(f"{f['where']}: {f['message']} "
                               f"[in {f['function']}]\n")
                    continue
                by_rule[f["code"]] += 1
                by_file[f["where"].split(":")[0]] += 1
                report.write(
                    f"{f['where']}: {f['severity']}: [{f['code']}] "
                    f"{f['message']} [in {f['function']}]\n"
                    f"    ir: {f['ir']}\n"
                )
                if f["help"]:
                    report.write(f"    help: {f['help']}\n")

    with open(os.path.join(out, "by-rule.txt"), "w") as f:
        for code, n in by_rule.most_common():
            f.write(f"{n:7} {code} {RULES.get(code, '')}\n")

    with open(os.path.join(out, "by-file.txt"), "w") as f:
        for path, n in by_file.most_common():
            f.write(f"{n:7} {path}\n")

    checked = len(rels) - len(unparsable) - len(failed)
    with open(os.path.join(out, "coverage.txt"), "w") as f:
        f.write(f"TUs: {len(rels)}  checked: {checked}  "
                f"unparsable: {len(unparsable)}  failed: {len(failed)}\n")
        for rel in unparsable:
            f.write(f"unparsable: {rel}\n")
        for line in failed:
            f.write(f"failed: {line}\n")

    print(f"borrir: {checked}/{len(rels)} TUs checked, "
          f"{sum(by_rule.values())} findings, "
          f"{literals} string-literal E0004 in literal-args.txt")


if __name__ == "__main__":
    main()
