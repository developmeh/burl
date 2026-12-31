#!/usr/bin/env bash
# release-growth.pl on a small tree whose counts are known. v2 raises every
# count over v1, and v3 brings each back, so each can move both ways.
set -uo pipefail

script=${BURL_RELEASE_GROWTH_SCRIPT:-$(cd "$(dirname "$0")" && pwd)/release-growth.pl}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
repo=$work/repo
failed=0

g() { git -C "$repo" -c user.email=t@t -c user.name=t "$@"; }
ok() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; failed=1; }

mkdir -p "$repo/ui/src" "$repo/backend/src"
git init -q "$repo"

# Fifty pieces of state written by one method.
fifty() { for i in $(seq 1 50); do echo "      @s$i = 1"; done; }
twin() {
  echo "    def $1(a)"
  echo "      b = a + 1"
  echo "      c = b + 1"
  echo "      d = c + 1"
  echo "      d"
  echo "    end"
}

# Two functions that differ only in what a heredoc interpolates on a line of
# its own.
heredocs() {
  for n in likes:like_where titles:titles_where; do
    echo "  def self.find_${n%:*}(q)"
    echo '    sql(<<-SQL, q)'
    echo '      SELECT id'
    echo '      FROM notes'
    echo "      #{${n#*:}}"
    echo '      SQL'
    echo "  end"
  done
}
# Two that differ only in a word of a string that is also the parameter's name,
# and two that are one function, the parameter interpolated.
strings() {
  for n in box note; do
    echo "  def self.refuse_$n($n)"
    echo "    v = $n.color"
    echo "    ln = $n.line"
    echo "    raise \"a $n's gradient #{v}\", ln if v"
    echo "    parse(v, ln)"
    echo "  end"
  done
  for n in left right; do
    echo "  def self.say_$n($n)"
    echo "    a = 1"
    echo "    b = 2"
    echo "    c = 3"
    echo "    \"#{$n.join(\",\")} #{a + b + c}\""
    echo "  end"
  done
}

base() {
  cat > "$repo/ui/src/app.cr" <<'CR'
module UI
  class App
    def first
      @one = 1
    end
  end
end
CR
  cat > "$repo/backend/src/core.cr" <<'CR'
module Core
  def self.read
    1
  end
end
CR
}

grown() {
  {
    echo "module UI"
    echo "  class App"
    echo "    def first"
    echo "      @one = 1"
    echo "    end"
    echo "    def fill"
    fifty
    echo "    end"
    echo "    def ready?"
    echo "      fill"
    echo "    end"
    echo "    def save"
    echo "      go rescue nil"
    echo "    rescue ex : DB::Error"
    echo '      log "rescue in a string"'
    echo "      # rescue in a comment"
    echo "      y = 2 # rescue in a trailing comment"
    echo "    end"
    echo "  end"
    twin one
    echo "end"
  } > "$repo/ui/src/app.cr"
  {
    echo "module Core"
    echo "  def self.read"
    echo "    1"
    echo "  rescue"
    echo "    2"
    echo "  rescue SQLite3::Exception"
    echo "    3"
    echo "  end"
    twin two
    heredocs
    strings
    echo "end"
  } > "$repo/backend/src/core.cr"
}

commit() { g add -A && g commit -qm "$1" && g tag "$1"; }
base; commit v1
grown; commit v2
base; commit v3

up=$(perl "$script" "$repo" v1 v2) || { fail "v1 to v2 runs"; up=""; }
down=$(perl "$script" "$repo" v2 v3) || { fail "v2 to v3 runs"; down=""; }

# row OUTPUT LABEL OLD NEW
row() {
  local got
  got=$(printf '%s\n' "$1" | grep -F "  $2" | head -1)
  got=$(printf '%s\n' "${got#*"$2"}" | awk '{ print $1, $2 }')
  [ "$got" = "$3 $4" ]
}
both() { # both LABEL LOW HIGH
  if row "$up" "$1" "$2" "$3"; then ok "$1 goes up"; else fail "$1 goes up"; fi
  if row "$down" "$1" "$3" "$2"; then ok "$1 goes down"; else fail "$1 goes down"; fi
}

both "lines of code, window (no comments or blank lines)" 7 74
both "lines of code, core" 5 51
both "rescue lines, window" 0 2
both "rescue lines, core" 0 2
both "places that catch any error, window" 0 1
both "places that catch any error, core" 0 1
both "places that catch any database error, window" 0 1
both "places that catch any database error, core" 0 1
both "App's methods" 1 4
both "App's pieces of state" 1 51
both "methods that reach 50 or more pieces (upper limit)" 0 2
both "functions with an exact twin (4 lines or more)" 0 4

printf '%s\n' "$up" | grep -qE "pieces of state .* faster than the code" \
  && ok "a count growing past the code is marked" || fail "a count growing past the code is marked"
printf '%s\n' "$up" | grep -qF '"faster than the code": the count grew by a larger share' \
  && ok "the mark is explained under the table" || fail "the mark is explained under the table"
printf '%s\n' "$up" | grep -qE "^  ready\? +- +50$" \
  && ok "reach follows a call" || fail "reach follows a call"
printf '%s\n' "$up" | grep -qF "one in ui/src/app.cr, two in backend/src/core.cr" \
  && ok "a new copy is listed" || fail "a new copy is listed"

printf '%s\n' "$up" | grep -q 'find_likes' \
  && fail "a heredoc's interpolation line tells two functions apart" \
  || ok "a heredoc's interpolation line tells two functions apart"
printf '%s\n' "$up" | grep -q 'refuse_box' \
  && fail "a parameter's name is a word inside a string" \
  || ok "a parameter's name is a word inside a string"
printf '%s\n' "$up" | grep -qF "say_left in backend/src/core.cr, say_right in backend/src/core.cr" \
  && ok "a parameter interpolated into a string is still a parameter" \
  || fail "a parameter interpolated into a string is still a parameter"

# At a release the new side is the tag just written, and the old one the tag before.
auto=$(perl "$script" "$repo" "" v3)
printf '%s\n' "$auto" | grep -qxF "What grew, v2 to v3" \
  && ok "the tag before is found" || fail "the tag before is found"

[ -z "$(g status --porcelain)" ] && ok "nothing is written" || fail "nothing is written"

[ -n "${SHOW:-}" ] && printf "%s\n" "$up" "$down"
exit "$failed"
