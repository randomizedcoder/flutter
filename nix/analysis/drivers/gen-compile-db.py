"""Turn CMake's compile_commands.json into one the analysers can use as is.

usage: gen-compile-db.py IN.json OUT_DIR EXTRA_FLAG...

CMake records the build-tree compile commands. Inside the Nix sandbox the
cc-wrapper adds the include paths of every buildInput (rapidjson, abseil,
gtest, libstdc++) behind the compiler's back, so the recorded commands
alone do not parse. This script:

  - splits "command" into "arguments" and appends EXTRA_FLAG... (the
    wrapper's flags, passed by compile-db.nix)
  - drops -o/-c and output files, sets "directory" to OUT_DIR
  - classifies each entry as prod | test | shim from its path, into
    prod-files.txt / test-files.txt (not into the DB itself: clang's
    JSON compilation-database parser rejects unknown keys)

Writes OUT_DIR/compile_commands.json, OUT_DIR/prod-files.txt and
OUT_DIR/test-files.txt.
"""

import json
import os
import shlex
import sys


def kind_of(path):
    base = os.path.basename(path)
    if "/nix/engine/" in path:
        return "shim"
    if ("_unittest" in base or base.endswith("_test.cc")
            or "/testing/" in path):
        return "test"
    return "prod"


def main():
    src, out_dir, *extra = sys.argv[1:]
    with open(src) as fh:
        db = json.load(fh)

    entries = []
    for e in db:
        args = shlex.split(e["command"]) if "command" in e else e["arguments"]
        clean = []
        skip = False
        for a in args:
            if skip:
                skip = False
                continue
            if a in ("-o", "-MF", "-MT", "-MQ"):
                skip = True
                continue
            if a in ("-c", "-MD", "-MMD"):
                continue
            clean.append(a)
        # Keep the source file last.
        clean = [a for a in clean if a != e["file"]] + extra + [e["file"]]
        entries.append({
            "directory": out_dir,
            "file": e["file"],
            "arguments": clean,
        })

    with open(os.path.join(out_dir, "compile_commands.json"), "w") as fh:
        json.dump(entries, fh, indent=1)
    kinds = {e["file"]: kind_of(e["file"]) for e in entries}
    for k, name in (("prod", "prod-files.txt"), ("test", "test-files.txt")):
        with open(os.path.join(out_dir, name), "w") as fh:
            fh.writelines(f + "\n" for f in sorted(kinds) if kinds[f] == k)
    n = {k: sum(v == k for v in kinds.values()) for k in ("prod", "test", "shim")}
    print(f"compile-db: {len(entries)} entries {n}")


if __name__ == "__main__":
    main()
