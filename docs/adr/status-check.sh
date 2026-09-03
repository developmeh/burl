#!/usr/bin/env bash
# Verifies that docs/adr/README.md's Status column still agrees with
# each ADR's own Status section (#234). Same shape as #228's
# docs/diagrams/manifest.sh, one directory over: a hand-written derived
# view of files nothing checked against them, discovered stale by
# accident (#227 found 0026 *and* 0027 both still reading Proposed in
# the table while their own files had said Accepted for up to a day).
#
# **What this cannot check, and the sighting that proves it.** It asks
# whether two hand-written statements agree. It cannot ask whether
# either is true, and on 2026-09-03 that stopped being theoretical:
# 0023 and 0024 both opened "Nothing is built" while eleven units of
# the first and one of the second were in the tree, this script was
# green for a fortnight, and it was right to be -- the column and the
# file said the same thing, and the thing they said was false. Both
# wrong together is the one failure a two-place consistency check
# cannot see. Green here means *consistent*, not *true*; nothing in
# this repository checks the other half, and a generated column would
# not have either, because what a Status claims is a judgement about
# whether a decision held rather than something readable off a tree.
#
# Unlike the diagrams manifest, there is nothing to *write* here -- the
# table is prose a person chooses, not a hash a tool can regenerate (see
# the commit message for why a generated column was rejected). So this
# script has one job, not two: read both sides and fail naming any pair
# that disagrees. `check` is still the name, for the same reason
# `diagrams-check` kept its verb -- so a caller never has to remember
# which of two scripts does the reading.
#
# An ADR's Status section is not always one line. Several read as a
# short history: the original line, then a later bolded paragraph
# ("**Superseded -- ... by 0011.**", "**Rejected -- ...**") marking a
# real status change, sometimes followed by further prose that is not a
# status change at all -- 0009's Status section literally contains a
# stray paragraph starting "Accepted on the strength of..." *after* the
# bold "Superseded" paragraph, kept as historical argument rather than a
# reversal. So the rule below is narrower than "last paragraph that
# starts with a status word": only the section's first paragraph, and
# any later paragraph that opens with `**` immediately followed by one
# of the five MADR status words, count. Everything else is prose the
# ADR is allowed to write without moving its own status column.
set -uo pipefail
cd "$(dirname "$0")"

readme="README.md"
rc=0

statuses="Accepted Proposed Rejected Superseded Deprecated"
is_status_word() {
  local w="$1" s
  for s in $statuses; do
    [ "$w" = "$s" ] && return 0
  done
  return 1
}

# Read an ADR file's own current status: the keyword at the start of its
# `## Status` section, overridden by the keyword of the *last* paragraph
# in that section which opens with `**<Word>` for one of the five words
# above.
file_status() {
  local f="$1" section
  section="$(awk '
    /^## Status[ \t]*$/ { grab=1; next }
    grab && /^## / { exit }
    grab { print }
  ' "$f")"
  printf '%s\n' "$section" | awk '
    BEGIN { RS=""; FS="\n"; status="" }
    {
      p = $0
      if (NR == 1) {
        t = p
        sub(/^\*\*/, "", t)
        if (match(t, /^[A-Za-z]+/)) status = substr(t, RSTART, RLENGTH)
        next
      }
      if (substr(p, 1, 2) == "**") {
        t = p
        sub(/^\*\*/, "", t)
        if (match(t, /^[A-Za-z]+/)) {
          kw = substr(t, RSTART, RLENGTH)
          if (kw == "Accepted" || kw == "Proposed" || kw == "Rejected" || kw == "Superseded" || kw == "Deprecated") status = kw
        }
      }
    }
    END { print status }
  '
}

# Read the table: for every row whose first cell links an ADR (`[NNNN](NNNN-*.md)`),
# record the leading status word of its last cell. A row that names a
# number without a markdown link -- the "0023, 0024 — Reserved" row --
# links nothing and is deliberately invisible to this check, since no
# docs/adr/0023-*.md exists to compare it against either.
declare -A table_status
declare -A table_count

while IFS=$'\t' read -r num status; do
  [ -z "$num" ] && continue
  table_count[$num]=$(( ${table_count[$num]:-0} + 1 ))
  table_status[$num]="$status"
done < <(awk -F'|' '
  /^\|/ && NF >= 3 {
    link = $2
    # $NF is the text after the last "|", which for a well-formed row is
    # empty; the status cell is the second-to-last field.
    status = $(NF - 1)
    gsub(/^[ \t]+|[ \t]+$/, "", link)
    gsub(/^[ \t]+|[ \t]+$/, "", status)
    if (substr(link, 1, 1) != "[") next
    close_br = index(link, "]")
    if (close_br < 3) next
    num = substr(link, 2, close_br - 2)
    if (num !~ /^[0-9]{4}$/) next
    sub(/^\*\*/, "", status)
    kw = ""
    if (match(status, /^[A-Za-z]+/)) kw = substr(status, RSTART, RLENGTH)
    printf "%s\t%s\n", num, kw
  }
' "$readme")

# --- per-file pass: every docs/adr/NNNN-*.md against its table row ---

n=0
for f in [0-9][0-9][0-9][0-9]-*.md; do
  [ -e "$f" ] || continue
  n=$((n + 1))
  num="${f%%-*}"
  fstatus="$(file_status "$f")"

  if [ -z "${table_count[$num]:-}" ]; then
    echo "MISSING docs/adr/$f: $readme has no table row linking [$num](...) -- a new ADR nobody added to the table (own Status: $fstatus)" >&2
    rc=1
    continue
  fi
  if [ "${table_count[$num]}" -gt 1 ]; then
    echo "DUP docs/adr/$f: $readme links $num from ${table_count[$num]} rows, not one" >&2
    rc=1
  fi

  tstatus="${table_status[$num]}"
  if [ "$fstatus" != "$tstatus" ]; then
    echo "MISMATCH docs/adr/$f: file's own Status line says $fstatus, but $readme's table row for $num says $tstatus" >&2
    rc=1
  fi
done

# --- the other direction: a table row linking a file that isn't there ---

for num in "${!table_status[@]}"; do
  if ! ls "$num"-*.md >/dev/null 2>&1; then
    echo "DANGLING $readme: table links [$num](...) but no docs/adr/$num-*.md exists" >&2
    rc=1
  fi
done

if [ "$rc" -eq 0 ]; then
  echo "ok: $n ADR(s), $readme's Status column agrees with every file"
fi
exit "$rc"
