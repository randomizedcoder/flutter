#!/usr/bin/env bash
# usage: triage.sh <fuzzer-bin-dir> <workdir>
# Replays every crash input and buckets them by a crash signature: the
# sanitizer SUMMARY line, a FUZZ_ASSERT/FML check message, or libFuzzer's
# OOM/timeout/deadly-signal line, plus the first in-tree frame.
# Each replay is capped at 60 s (some inputs deadlock outside libFuzzer's
# -timeout); numbers inside messages are masked so buckets do not split.
set -u
export ASAN_SYMBOLIZER_PATH="${ASAN_SYMBOLIZER_PATH:-$(command -v llvm-symbolizer || true)}"
bin="$1"; work="$2"
for d in "$work"/*/crashes; do
  name=$(basename "$(dirname "$d")")
  [ -n "$(ls -A "$d" 2>/dev/null)" ] || continue
  echo "=== $name"
  for f in "$d"/*; do
    out=$(timeout -k 5 60 "$bin/fuzz_$name" -rss_limit_mb=2048 -timeout=10 "$f" 2>&1)
    [ $? -eq 124 ] && out="REPLAY-TIMEOUT (60 s)"
    sig=$(printf '%s\n' "$out" | grep -m1 -E 'REPLAY-TIMEOUT|SUMMARY:|FUZZ_ASSERT|Check failed|Assertion|out-of-memory|timeout after|deadly signal|terminate called|what\(\)' \
      | sed -E 's/0x[0-9a-f]+/ADDR/g; s/[0-9]+ bytes?/N bytes/g; s/pid [0-9]+//; s/in [0-9]+ secs?//; s/\([0-9]+,[0-9]+\)/(N,N)/g; s/length [0-9]+/length N/g; s/\([0-9]+ vs/(N vs/g; s/__n \(which is [0-9]+\)/__n (which is N)/; s/size\(\) \(which is [0-9]+\)/size() (which is N)/')
    frame=$(printf '%s\n' "$out" | grep -E '^ +#[0-9]+ .* in .*(engine/src/flutter|harness)/' \
      | grep -v -E 'fuzz_common|LLVMFuzzerTestOneInput' | head -1 | sed -E 's/.* in ([^ ]+) .*\/(engine\/src\/flutter\/|harness\/)([^ ]+).*/\1 \3/')
    mode=""
    if [ "$name" = text_input_model ]; then
      m=$(( $(od -An -tu1 -N1 "$f" | tr -d ' ') & 3 ))
      mode="[$(echo wellformed+protocol raw+protocol wellformed+any raw+any | cut -d' ' -f$((m + 1)))] "
    fi
    printf '%s%s | %s\t%s\n' "$mode" "${sig:-NO-REPRO}" "${frame:-?}" "$(basename "$f")"
  done | sort | awk -F'\t' '{k=$1; c[k]++; if(!(k in ex)) ex[k]=$2} END {for (k in c) printf "%5d  %s   e.g. %s\n", c[k], k, ex[k]}' | sort -rn
done
