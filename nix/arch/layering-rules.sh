# The two layering rules as pure functions over a file of subjects.
# Sourced by `layering-check.sh`, which supplies the real producers, and
# by `arch-selftest.sh`, which supplies fixtures whose answers are
# known.
#
# **Split out so the selftest needs no seam in the production path.** A
# check that can be told to read a fixture instead of running its
# producer has a bypass, and a bypass is the thing that silences a rule
# by accident -- the repair looks exactly like the fix. Here the check
# always runs its producer and the selftest always calls these functions
# directly, so neither can be mistaken for the other.

# Files in the backend's require graph that live in a layer the backend
# must not reach.
#
# Input is one path per line, as `crystal tool dependencies -f flat`
# prints it. Output is `<entrypoint> <path> reaches-<layer>`, with no
# line number: a violation that merely moved in the graph must not read
# as a new one.
layering_rule1_violations() {
  local graph="$1" out="$2"
  grep -E '(^|/)ui/src/|burl_ui/|raylib' "$graph" |
    while IFS= read -r path; do
      local layer="raylib"
      case "$path" in *ui/src/* | *burl_ui/*) layer="ui" ;; esac
      echo "backend/src/burl.cr $path reaches-$layer"
    done | sort -u >"$out"
}

# Require statements in raylib-widgets that name burl.
#
# Input is `grep -Hn` output: `<path>:<line>:<text>`.
#
# **Two arms, and each one is the only thing that catches its own
# fixture.** The first version of this had four overlapping alternatives
# -- `burl-backend`, `burl/`, `/burl"`, `../../backend` -- and a mutation
# that deleted one of them did not turn the selftest red, because the
# fixture written for it was caught by a neighbour. An alternation whose
# arms cannot be individually falsified is a guard with holes in it that
# no run will ever show you, so the arms are now two and the selftest
# carries a case that only each one can catch.
#
#   A. the shard, by name: `require "burl-backend"` or `"burl-backend/..."`
#   B. any relative path reaching into the backend's source tree
#
# Matched on a path segment rather than a bare substring: a future
# `burlap_widget.cr` must not be a violation, and a rule that fires on a
# filename is a rule nobody leaves wired.
layering_rule2_violations() {
  local requires="$1" out="$2" strip="${3:-}"
  grep -E 'require[[:space:]]+"(burl-backend([/"]|$)|[^"]*backend/src/)' "$requires" |
    while IFS=: read -r path _ text; do
      [ -n "$strip" ] && path="${path#"$strip"/}"
      echo "$path ${text##*require } requires-burl"
    done | sort -u >"$out"
}
