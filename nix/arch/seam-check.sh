#!/usr/bin/env bash
# `checks.burl-seams`: which files write each piece of App's state, with
# a ratchet on the ones more than one file writes (#518 phase 0, B item).
#
# Usage: bash seam-check.sh <repo-root> [--map]
#
# `--map` prints the whole seam map sorted by writer count and asserts
# nothing; that is what `just seams` runs. Without it this is the gate.
#
# ## What this measures, and why it is the better instrument for the
# ## question the dropped layering rule was reaching for
#
# The third layering rule was going to be argued from which files
# *mention* backend types. That counts names. This counts **shared
# mutable state**, which is what coupling actually is: an ivar several
# files write is a seam whether or not those files name a backend type,
# and an ivar one file writes is not a seam however many types it names.
#
# ## Which way it fails
#
# Safe in its lexical imprecisions and confident in one: a write through
# a macro or a setter is invisible to a grep. `seam-rules.sh` argues both
# at length, including why the population is deliberately over-inclusive
# and why scoping it to declared ivars was tried and rejected.
set -uo pipefail

root="${1:?usage: seam-check.sh <repo-root> [--map]}"
mode="${2:-}"

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./arch-lib.sh
. "$here/arch-lib.sh"
# shellcheck source=./seam-rules.sh
. "$here/seam-rules.sh"

: "${ARCH_STORE:="$here/store"}"
export ARCH_STORE
arch_init

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The files that reopen App. Found rather than listed: a new `app_*.cr`
# is covered the day it is written, and a list here is a thing that goes
# stale silently -- which is the failure this whole directory exists to
# make impossible.
# Repo-relative throughout. A violation keyed by an absolute path would
# differ between the sandbox and every worktree, so the baseline would be
# unusable everywhere except the machine that recorded it -- and it would
# look like 209 new violations rather than like a path problem.
cd "$root" || exit 2
grep -rl 'class App' ui/src --include='*.cr' | sort >"$work/files"
arch_population "files reopening class App" "$work/files"

seam_writes "$work/files" "$work/writes"
seam_reads "$work/files" "$work/reads"

# The instrument's own sensitivity. If the scan finds no writes at all
# then the pattern has stopped matching Crystal's assignment syntax, and
# every green this rule reports afterwards would be meaningless. Cheap,
# and it is the assertion #528 did not have.
arch_population "ivar writes across those files" "$work/writes"

if [ "$mode" = "--map" ]; then
  seam_map "$work/writes" "$work/reads" "$work/map"
  echo
  printf 'writers\treaders\tivar\n'
  cut -f1,2,3 "$work/map"
  exit 0
fi

seam_multi_writers "$work/writes" "$work/multi"
echo "  $(cut -d' ' -f1 "$work/multi" | sort -u | wc -l) ivar(s) written by more than one file"

arch_rule "app state is written in one file" "$work/multi"

# Every opening of class App names its part, and a part keeps its state.
grep -rlE '^[[:space:]]*class App([[:space:]]|$)' ui/src --include='*.cr' | sort >"$work/opening"
arch_population "files opening class App" "$work/opening"
seam_parts "$work/opening" "$work/faults" "$work/owned"
arch_population "pieces of state that a part owns" "$work/owned"
if [ -s "$work/faults" ]; then
  seam_parts_report "$work/faults" >&2
  arch_rc=1
fi

exit "$arch_rc"
