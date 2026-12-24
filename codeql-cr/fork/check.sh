#!/usr/bin/env bash
# check.sh DIR [MESSAGE_FILE]: refuses a copy of codeql-cr that holds a
# reference that means something only inside burl, or that must not leave
# it. Every file, every file name and the commit message are read.
#
# Exit 0 with nothing refused, 1 with one "refused [rule] ..." line a
# match, 2 for a usage problem. It reads words, not meaning: the file list
# and any new text are still read by a person before a copy is published.
set -euo pipefail

[ $# -ge 1 ] && [ -d "$1" ] || { echo "usage: check.sh DIR [MESSAGE_FILE]" >&2; exit 2; }
dir=$(cd "$1" && pwd)
message=${2:-/dev/null}
[ -r "$message" ] || { echo "check.sh: cannot read $message" >&2; exit 2; }
message=$(realpath "$message")

cd "$dir"
text=$(mktemp -d)
trap 'rm -rf "$text"' EXIT
find . -path ./.git -prune -o -type f -print | sed 's|^\./||' | sort >"$text/names"
cp "$message" "$text/message"

found=0
refuse() {
  local rule=$1 line
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    echo "refused [$rule] $line"
    found=1
  done
}

# A person whose patch is in the copy is credited in the commit message, and
# that line holds their name and address.
credit='^commit message [0-9]+:Co-Authored-By: '

# hits RULE PATTERN [grep flags]: the pattern in any file, name or message.
hits() {
  local rule=$1 pattern=$2
  shift 2
  refuse "$rule" < <(
    grep -rnE "$@" --exclude-dir=.git -e "$pattern" . | sed 's|^\./||' || true
    grep -nE "$@" -e "$pattern" "$text/names" | sed 's|^|file name |' || true
    grep -nE "$@" -e "$pattern" "$text/message" | sed 's|^|commit message |' \
      | { if [ "$rule" = email ]; then grep -viE "$credit"; else cat; fi; } || true
  )
}

hits home-path '/(home|Users)/'
hits note-number '\b(notes?|REVIEW|TRIAGE|SLICE) #?[0-9]+|\brulings?\b|\bruled\b' -i
hits burl-link 'burl://'
hits plan-number '\bplans? #?[0-9]+|\bfix step [0-9]+' -i
hits machine '\b(deskbox|gaming-rig|macbuilder|the desk|build box|the laptop|S24)\b|coordinator' -i
hits email '[[:alnum:]._%+-]+@[[:alnum:]-]+\.[[:alpha:]]{2,}'
hits finding '\b(unpatched|zero[- ]day|0day|embargo(ed)?|proof of concept|still (vulnerable|exploitable))\b' -i
hits cache '\bcachix\b|ninjapanzer-builds' -i
# What stays in burl, and anything that points there.
hits left-out 'burl-names|\bresolved/'
# Nothing says a tool wrote any of it. A person's co-author line may stand.
hits attribution 'co-authored-by:.*(claude|anthropic)|claude-session:|generated with' -i

# A person. The copyright line of the license is the one place a name stays.
refuse person < <(
  { grep -rnwiE --exclude-dir=.git 'paul|scarrone|ninjapanzer|paulscoder' . | sed 's|^\./||' \
      | grep -vE '^LICENSE:[0-9]+:Copyright \(c\) [0-9]{4} Paul Scarrone$' || true
    grep -nwiE 'paul|scarrone|ninjapanzer|paulscoder' "$text/names" | sed 's|^|file name |' || true
    grep -nwiE 'paul|scarrone|ninjapanzer|paulscoder' "$text/message" | sed 's|^|commit message |' \
      | grep -viE "$credit" || true
  }
)

# In the replay set, a table cell that starts "not counted" says why in
# these words and no others.
if [ -d replay ]; then
  refuse not-counted < <(
    grep -rnE '\| *not counted' replay | while IFS= read -r line; do
      rest=${line//| not counted: no fixed version to compare with |/|}
      grep -qE '\| *not counted' <<<"$rest" && echo "$line"
    done || true
  )
fi

# A ground-truth row or program, or a mutant, that names burl's own code
# could name a flaw in a burl that is not released yet. The pack names
# (burl/crystal-...) are the one use of the word.
if [ -d truth ]; then
  refuse burl-flaw < <(
    grep -rniE 'burl|backend/|\bui/src\b' truth \
      | grep -vE "^truth/check-manifest\\.sh:[0-9]+: *if grep -qi 'burl' " \
      | sed -E 's#burl/crystal-[a-z-]+##g' \
      | grep -iE '^[^:]+:[0-9]+:.*(burl|backend/|\bui/src\b)' || true
  )
fi

refuse link < <(find . -path ./.git -prune -o -type l -print | sed 's|^\./||')

[ "$found" = 0 ] || exit 1
echo "check: $(wc -l <"$text/names") files, nothing refused"
