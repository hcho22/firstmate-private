#!/usr/bin/env bash
# Replays the Full suite verdict step's real run: script (extracted from ci.yml at a commit)
# under real bash + jq, with a needs payload shaped like toJSON(needs) for every job full-suite needs.
# usage: replay-verdict.sh <commit> <macos-result> [skip_macos]
set -u
commit=$1 mac=$2 skip=${3:-}
yml=$(git show "$commit:.github/workflows/ci.yml")
read -r -d '' RB <<'R'
require "yaml"; require "json"
d = YAML.load(STDIN.read); j = d["jobs"]["full-suite"]
needs = Array(j["needs"]).to_h { |id| [id, {"result" => (id == "macos-stock-bash" ? ARGV[0] : "success"), "outputs" => {}}] }
step = j["steps"].find { |s| s["run"].to_s.include?("Full suite passed") }
puts JSON.generate({"run" => step["run"], "needs" => needs})
R
payload=$(printf '%s' "$yml" | ruby -e "$RB" "$mac")
run=$(jq -r .run <<<"$payload"); needs=$(jq .needs <<<"$payload")
failed=$(jq -r '[.[].result] | (index("failure") != null or index("cancelled") != null)' <<<"$needs")
env FM_CI_FULL=true FM_CI_SKIP_MACOS="$skip" FM_CI_NEEDS="$needs" FM_CI_LANES_FAILED="$failed" bash -c "$run"
