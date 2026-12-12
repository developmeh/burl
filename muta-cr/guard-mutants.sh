#!/usr/bin/env bash
# Neuters each guard of one spec suite, one at a time, and requires
# exactly the examples spec/<suite>/mutants.tsv names to go red.
#
#   guard-mutants.sh <shard-dir> [jobs] [suite]
#
# <suite> is a directory under spec/ whose spec files share one top-level
# `describe "<suite>"`; it is `gate` when not given. The gate and the
# runner are made of refusals, so a case that would still pass with its
# guard removed cannot be told from one that works. A mutant that does
# not compile fails its arm: it proves nothing about the guard.
#
# It works on copies of the shard and never edits <shard-dir>. Each job
# has its own Crystal cache, because two `crystal spec` runs sharing one
# cache share one binary path, and the loser runs zero examples.
set -uo pipefail
shard="$(cd "${1:?shard directory}" && pwd)"
jobs="${2:-1}"
[ "$jobs" -ge 1 ] 2>/dev/null || jobs=1
suite="${3:-gate}"
arms="$shard/spec/$suite/mutants.tsv"
[ -s "$arms" ] || { echo "$suite-mutants: REFUSING -- no arms at $arms" >&2; exit 2; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT

# run <dir> <log>: the suite's specs of the shard copy in <dir>; prints
# the labels of the examples that failed, one per line.
run() {
  local dir="$1" log="$2"
  (cd "$dir" && CRYSTAL_CACHE_DIR="$dir/.cache" crystal spec --no-color "spec/$suite/") > "$log" 2>&1
  sed -n "s/^crystal spec spec\\/$suite\\/[^ ]* # $suite //p" "$log" | LC_ALL=C sort -u
}

# The unmutated suite must be green and must run every example, or every
# arm below reads as killed by a suite that did not run.
want="$(cat "$shard"/spec/"$suite"/*_spec.cr | grep -c '^  it "')"
cp -r "$shard" "$work/control"
red="$(run "$work/control" "$work/control.log")"
summary="$(grep -E '^[0-9]+ examples?, ' "$work/control.log" | tail -1)"
if [ -n "$red" ] || [ "$summary" != "$want examples, 0 failures, 0 errors, 0 pending" ]; then
  echo "$suite-mutants: REFUSING -- the unmutated $suite specs are not all run and all green" >&2
  echo "  wanted: $want examples, 0 failures, 0 errors, 0 pending" >&2
  echo "  got:    ${summary:-(no summary line)}" >&2
  tail -30 "$work/control.log" >&2
  exit 2
fi
echo "control: $summary"

# arm <n> <label> <expected> <file> <old> <new>: one mutant, its verdict
# written to $work/verdict-<n>.
arm() {
  local n="$1" label="$2" expected="$3" file="$4" dir="$work/arm-$1"
  cp -r "$work/control" "$dir"
  local count
  count="$(OLD="$5" awk 'BEGIN{o=ENVIRON["OLD"]} {s=$0; while ((i=index(s,o))>0) {c++; s=substr(s,i+length(o))}} END{print c+0}' "$dir/$file")"
  if [ "$count" != 1 ]; then
    printf 'FAIL  %-44s the text to replace occurs %s times in %s\n' "$label" "$count" "$file" > "$work/verdict-$n"
    return
  fi
  OLD="$5" NEW="$6" awk 'BEGIN{o=ENVIRON["OLD"]; r=ENVIRON["NEW"]}
    { if ((i=index($0,o))>0) $0=substr($0,1,i-1) r substr($0,i+length(o)); print }' "$dir/$file" > "$dir/$file.new" \
    && mv "$dir/$file.new" "$dir/$file"
  local got want_set
  got="$(run "$dir" "$dir/log")"
  want_set="$(printf '%s\n' "$expected" | tr '|' '\n' | LC_ALL=C sort -u)"
  if ! grep -qE '^[0-9]+ examples?, ' "$dir/log"; then
    printf 'FAIL  %-44s did not compile or run:\n%s\n' "$label" "$(tail -8 "$dir/log" | sed 's/^/        /')" > "$work/verdict-$n"
  elif [ "$got" = "$want_set" ]; then
    printf 'ok    %-44s red: %s\n' "$label" "$(printf '%s' "$got" | tr '\n' '|')" > "$work/verdict-$n"
  else
    printf 'FAIL  %-44s wanted red: %s\n        got red:    %s\n' "$label" \
      "$(printf '%s' "$want_set" | tr '\n' '|')" "$(printf '%s' "$got" | tr '\n' '|')" > "$work/verdict-$n"
  fi
  rm -rf "$dir"
}

n=0
pids=()
while IFS=$'\t' read -r label expected file old new; do
  case "$label" in ''|'#'*) continue ;; esac
  n=$((n+1))
  # Not this loop's stdin: an arm's suite starts processes, and one that
  # reads or seeks the arms file moves the place the next row is read from.
  arm "$n" "$label" "$expected" "$file" "$old" "$new" < /dev/null &
  pids+=("$!")
  if [ "${#pids[@]}" -ge "$jobs" ]; then wait "${pids[0]}"; pids=("${pids[@]:1}"); fi
done < "$arms"
for p in "${pids[@]}"; do wait "$p"; done

fail=0
for i in $(seq 1 "$n"); do
  if [ ! -s "$work/verdict-$i" ]; then echo "FAIL  arm $i left no verdict"; fail=1; continue; fi
  cat "$work/verdict-$i"
  grep -q '^FAIL' "$work/verdict-$i" && fail=1
done
echo "$suite-mutants: $n arm(s), $([ "$fail" = 0 ] && echo 'every one red exactly where named' || echo 'NOT all as named')"
exit "$fail"
