# semgrep — targeted C++ rules for this subset (../rules/semgrep-cpp.yaml):
# decoders that size allocations from the message, unchecked variant and
# rapidjson accessors, string_view.data() used as a C string, readlink.
#
# Runs offline: local rules only, no registry, no metrics.
#
{ pkgs, analysisLib, src }:

let
  rules = ../rules/semgrep-cpp.yaml;

  runner = pkgs.writeShellApplication {
    name = "run-semgrep";
    runtimeInputs = with pkgs; [ semgrep coreutils jq ];
    text = ''
      source_dir="$1"
      output_dir="$2"

      # semgrep loads a CA bundle at start-up even when fully offline.
      export HOME="$TMPDIR" SEMGREP_ENABLE_VERSION_CHECK=0 SEMGREP_SEND_METRICS=off
      export SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt
      cd "$source_dir"

      semgrep scan --config ${rules} --metrics=off --disable-version-check \
        --no-git-ignore --json --output "$output_dir/report.json" engine/src/flutter || true
      semgrep scan --config ${rules} --metrics=off --disable-version-check \
        --no-git-ignore --text --output "$output_dir/report.txt" engine/src/flutter || true

      # A crash is not "0 findings".
      [ -s "$output_dir/report.json" ] || { echo "semgrep produced no report" >&2; exit 1; }
      jq '.results | length' "$output_dir/report.json" > "$output_dir/count.txt"
      jq -r '.results | group_by(.check_id)[] | "\(length)\t\(.[0].check_id | split(".") | last)"' \
        "$output_dir/report.json" | sort -rn > "$output_dir/by-rule.txt" || true
      jq -r '.results[] | "\(.path):\(.start.line): \(.check_id | split(".") | last)"' \
        "$output_dir/report.json" | sort > "$output_dir/locations.txt" || true
      echo "semgrep: $(cat "$output_dir/count.txt") findings"
    '';
  };
in
analysisLib.mkSourceReport "semgrep" src runner
