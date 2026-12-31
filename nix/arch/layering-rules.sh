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


# Whether rule 3 has anything to rule ON, as a function so it can be
# driven by a fixture (#518).
#
# **This is the half of a guard that no test aimed at its finding can
# see.** Every fixture for `layering_rule3_violations` asks "does it fire
# when it should"; none of them can ask "does it stay silent where it has
# no standing", because a rule with no subject and a rule with a clean
# subject produce the identical empty answer. So the standing check is
# its own function with its own fixtures, including the one that matters
# in a sandbox: a **missing** directory refuses rather than passes.
#
# `want` was 8 because that is what #518's split produced, and it is a
# decision rather than a discovery -- a ninth section is added by
# changing the caller's argument on purpose, which is a diff somebody
# reviews. **It is 9 as of 2026-09-26**, and the ninth is
# `tools/bindings.cr`, ADR-0024's three decoration tools (slice 7 of
# #250's plan). That refusal is the whole of what this rule cost that
# slice, and it cost it at the right moment: the check went red naming
# the number, rather than the new section quietly joining a population
# the rule then reported green over.
#
# The `${3:-8}` default below is reached by nothing -- every call site,
# here and in `arch-selftest.sh`, passes the number explicitly -- so
# `layering-check.sh:148` is where the decision lives and the default
# is not a second copy of it.
#
# Returns 0 when the rule has standing, 2 with a reason on stderr when it
# does not. Never 1: this is the instrument breaking, not a violation,
# and `arch-lib.sh` reserves that distinction.
layering_rule3_standing() {
  local sections_dir="$1" lines="$2" want="${3:-8}"

  local n
  n=$(find "$sections_dir" -maxdepth 1 -name '*.cr' 2>/dev/null | wc -l)
  if [ "$n" -ne "$want" ]; then
    echo "layering-check: refusing -- expected $want file(s) under" \
      "$sections_dir, found $n. This rule compares sections against each" \
      "other, so with the sections gone it reports green over a population" \
      "its violation cannot appear in. If a section was added or removed on" \
      "purpose, that number is the decision -- change it at the call site." >&2
    return 2
  fi

  # The other half of the same question. A scan that resolved no defs at
  # all has an empty symbol table, and an empty symbol table cannot match
  # a name, so every green it reports afterwards is worthless.
  if ! grep -qE ':[0-9]+: +(private )?def ' "$lines"; then
    echo "layering-check: refusing -- no def lines matched in the mcp tool" \
      "sections, so the symbol table this rule resolves names against is" \
      "empty and it could not report a crossing if one existed." >&2
    return 2
  fi

  return 0
}

# A section of `Burl::MCP::Tools` naming a def or constant that a
# *different* section defines (#518).
#
# Input is `grep -Hn ''` over `backend/src/burl/mcp/tools.cr` and
# `backend/src/burl/mcp/tools/`, subfolders included: `<path>:<line>:<text>`.
# A file in `tools/<section>/` is part of that section. Output is
# `<path> <name> reaches-<section>`, with no line number, so a crossing
# that merely moved does not read as a new one.
#
# ## Why this rule is about REACH and not about requires
#
# The eight sections are reopenings of one `class Tools`, so none of them
# would ever *need* to require a sibling in order to compile. "Does a
# section require another section" is therefore a rule that could never
# fail, and this file's whole argument is that an arm nobody can falsify
# is a hole with no run to show it. What a reader actually has to hold is
# which private helpers are everybody's -- so the rule is which names a
# section reaches for, and the remedy is always to move the def into
# `tools/shared.cr`, never to add a require.
#
# `tools.cr` and `tools/shared.cr` are the two files whose names any
# section may reach: the first holds the dispatch table and the header
# constants, the second is defined as "what more than one section needs".
#
# ## It reads interpolations, and that is the whole of its accuracy
#
# **Crystal puts code inside strings.** The first scan written for this
# split blanked string literals wholesale, so `"#{term_example(key)}"`
# was invisible to it and its answer came back one def short; the only
# tell was that the result was tidier than the codebase deserved. So each
# line is read twice -- once with string bodies blanked and any comment
# cut, once as the contents of every `#{...}` -- and the two are unioned.
#
# **Both halves are load-bearing and the selftest has a fixture for
# each.** Blanking the prose is what stops the word `call` in *"on the
# second call"* being read as a call to `#call`; reading the
# interpolations is what keeps a real one. A version with either half
# missing passes the other half's fixture.
#
# ## Which way it fails
#
# **Confident, and this is the honest label.** It is a lexical scan, not
# the compiler: a name reached through `send`, a macro, or a method whose
# definition it did not match is invisible, so it can report green over a
# tree that crosses. It cannot go red wrongly on prose -- that is what
# the blanking is for -- so a red here is always real and a green is
# weaker than it looks. Phase 2's syntax importer is what closes it.
layering_rule3_violations() {
  local lines="$1" out="$2" strip="${3:-}"
  awk -v STRIP="$strip" '
    function names(text, arr,   i, n, rest, code) {
      # The contents of every #{...}: code, wherever it sits.
      code = ""
      rest = text
      while ((i = index(rest, "#{")) > 0) {
        rest = substr(rest, i + 2)
        n = index(rest, "}")
        if (n == 0) break
        code = code " " substr(rest, 1, n - 1)
        rest = substr(rest, n + 1)
      }
      # The line with string bodies blanked and any comment cut.
      gsub(/"[^"]*"/, "\"\"", text)
      sub(/#.*$/, "", text)
      gsub(/[^A-Za-z0-9_?!]/, " ", text)
      gsub(/[^A-Za-z0-9_?!]/, " ", code)
      return split(text " " code, arr, " ")
    }
    {
      path = $0
      sub(/:.*/, "", path)
      rest = substr($0, length(path) + 2)
      text = rest
      sub(/^[0-9]+:/, "", text)
      section = path
      if (match(section, /\/mcp\/tools\/[^\/]+\//)) {
        # Files under `tools/<section>/` belong to that section.
        section = substr(section, RSTART + 11, RLENGTH - 12)
      } else {
        sub(/.*\//, "", section)
        sub(/\.cr$/, "", section)
      }

      # In a section folder a name is reachable bare only from a reopened
      # `class Tools`. Another type declared there is reached by its own name.
      open = 1
      if (path ~ /\/mcp\/tools\/[^\/]+\//) {
        if (match(text, /^    (private )?(abstract )?(class|module|struct|record) +[A-Za-z0-9_]+/)) {
          type = substr(text, RSTART, RLENGTH)
          sub(/.* /, "", type)
          intools[path] = (type == "Tools")
          if (type != "Tools") {
            if (!(type in owner)) owner[type] = section
            isdef[N + 1] = 1
          }
        }
        open = intools[path]
      }

      order[++N] = N
      p[N] = path; s[N] = section; t[N] = text

      if (text ~ /^ +(private )?def /) {
        d = text
        sub(/^ +(private )?def (self\.)?/, "", d)
        sub(/[^a-z0-9_?!].*$/, "", d)
        if (open && d != "" && !(d in owner)) owner[d] = section
        isdef[N] = 1
      }
      if (text ~ /^      [A-Z][A-Z0-9_]* +=/) {
        c = text
        sub(/^      /, "", c)
        sub(/ .*$/, "", c)
        if (open && !(c in owner)) owner[c] = section
        isdef[N] = 1
      }
    }
    END {
      for (i = 1; i <= N; i++) {
        if (s[i] == "tools" || s[i] == "shared") continue
        if (isdef[i]) continue
        n = names(t[i], w)
        for (j = 1; j <= n; j++) {
          nm = w[j]
          if (!(nm in owner)) continue
          o = owner[nm]
          if (o == s[i] || o == "shared" || o == "tools") continue
          path = p[i]
          if (STRIP != "") sub("^" STRIP "/", "", path)
          print path " " nm " reaches-" o
        }
      }
    }
  ' "$lines" | sort -u >"$out"
}

# Where raylib-compose names a raylib type or requires raylib-cr, outside
# its renderer adapter (#571: "no raylib type is named in the shard
# outside its renderer adapter").
#
# Input is `grep -Hn ''` over every `.cr` under `raylib-compose/src`:
# `<path>:<line>:<text>`. Output is `<path> <token> names-raylib`, with no
# line number, on this file's rule that a violation which merely moved
# must not read as new.
#
# Two arms, each with a selftest fixture only it catches:
#
#   A. a raylib identifier: `Raylib`, `Raygui` or `Rlgl` followed by `::`
#      or `.`, on a word boundary, so the shard's own `RaylibCompose::` and
#      `RaylibWidgets::` are not violations (raygui joined with #571 slice
#      2, when the adapter began calling it);
#   B. `require "raylib-cr..."`.
#
# **The adapter is exempt by its one path, not by its name**:
# `raylib-compose/src/raylib-compose/raylib_adapter.cr`, compared exactly
# after the repo root is stripped. The first version exempted any line
# whose path merely contained `/raylib_adapter.cr:`, so a second file of
# that name anywhere in the shard -- or a directory named so -- was
# exempt too, and nothing said so (the support seat, on 1307f63e).
#
# **A comment is cut at the first `#` that does not open an
# interpolation.** The first version cut at the first `#` of any kind,
# which is also where `#{` starts, so `raise "bad #{Raylib.get_mouse_x}"`
# scored 0 -- measured with this function by the support seat, and it is
# the selftest's `rc-interp` fixture now.
#
# **It still fails confident, for two reasons.** It is lexical, so a
# name reached through a macro or an alias is invisible to it. And a `#`
# inside a string literal that is not an interpolation -- `"#fff"` --
# still reads as a comment, so a raylib name after one on the same line
# is dropped. A red is always real; a green is weaker than it looks.
RULE4_ADAPTER="raylib-compose/src/raylib-compose/raylib_adapter.cr"

layering_rule4_violations() {
  local lines="$1" out="$2" strip="${3:-}"
  while IFS=: read -r path _ text; do
    [ -n "$strip" ] && path="${path#"$strip"/}"
    [ "$path" = "$RULE4_ADAPTER" ] && continue
    printf '%s\n' "$text" |
      sed -E 's/#([^{].*)?$//' |
      grep -oE '(^|[^A-Za-z0-9_])(Raylib|Raygui|Rlgl)(::|\.)[A-Za-z_]*|require[[:space:]]+"raylib-cr[^"]*"' |
      sed -E 's/^[^A-Za-z]//; s/[[:space:]]+/ /g; s/ /_/g' |
      while IFS= read -r token; do
        echo "$path $token names-raylib"
      done
  done <"$lines" | sort -u >"$out"
}

# Whether rule 4 has anything to rule ON: the adapter exists in the
# population, at its one path, and arm A matches in it. **A rule that
# looks for an absence needs a case producing a presence**, and the
# adapter is that case: if the pattern stops matching raylib there, it
# cannot match it anywhere, and every green after that is worthless.
layering_rule4_standing() {
  local lines="$1" strip="${2:-}"
  local found=0 path text
  while IFS=: read -r path _ text; do
    [ -n "$strip" ] && path="${path#"$strip"/}"
    [ "$path" = "$RULE4_ADAPTER" ] || continue
    if grep -qE '(^|[^A-Za-z0-9_])Raylib(::|\.)' <<<"$text"; then
      found=1
      break
    fi
  done <"$lines"
  if [ "$found" -ne 1 ]; then
    echo "layering-check: refusing -- raylib-compose's adapter" \
      "($RULE4_ADAPTER) is missing from the population or names no raylib" \
      "identifier this rule's pattern matches, so the pattern could not see" \
      "a raylib name outside the adapter either." >&2
    return 2
  fi
  return 0
}


# Lines of raylib-compose that name burl (Open line 321, found by lane-571
# at #571 slice 7): rule 4 covers raylib names only, so a
# `require "burl-backend"` in the kit passed every check.
#
# Input is the same `grep -Hn ''` population as rule 4 -- every line of
# the shard, **the adapter included**: the adapter may name raylib, but
# nothing in the kit may name burl.
#
# Two arms, each with a selftest fixture only it catches:
#
#   A. a require naming burl: a `burl-...` or `burl/...` shard, or a
#      relative path into burl's own source trees (`backend/src/`,
#      `ui/src/`);
#   B. the `Burl` namespace used in code: `Burl::` or `Burl.` on a word
#      boundary. **This is the arm that matters.** The kit is compiled
#      inside burl-ui's program, where `Burl::UI::Fonts` is already
#      loaded, so a kit file can name it with no require at all and
#      still compile. Arm A cannot see that; only arm B can.
#
# Comments are cut exactly as rule 4 cuts them, with the same two known
# weaknesses: it is lexical, and a `#` inside a non-interpolating string
# still reads as a comment. A red is always real; a green is weaker than
# it looks.
layering_rule5_violations() {
  local lines="$1" out="$2" strip="${3:-}"
  while IFS=: read -r path _ text; do
    [ -n "$strip" ] && path="${path#"$strip"/}"
    printf '%s\n' "$text" |
      sed -E 's/#([^{].*)?$//' |
      grep -oE 'require[[:space:]]+"(burl[-/][^"]*|[^"]*(backend|ui)/src/[^"]*)"|(^|[^A-Za-z0-9_])Burl(::|\.)[A-Za-z_]*' |
      sed -E 's/^[^A-Za-z]//; s/[[:space:]]+/ /g; s/ /_/g' |
      while IFS= read -r token; do
        echo "$path $token names-burl"
      done
  done <"$lines" | sort -u >"$out"
}

# Whether rule 5's pattern can see anything at all, here, with this grep.
#
# The kit legitimately names no burl, so -- unlike rule 4's adapter --
# the live population holds no presence to stand on, and an empty answer
# from a pattern that has stopped matching would read as a clean kit. So
# the presence is supplied: one canned line per arm, run through the
# same function. If either comes back empty the rule refuses rather than
# reporting green over a population it could not have seen into.
layering_rule5_standing() {
  local work="$1"
  printf '%s\n' \
    'raylib-compose/src/raylib-compose/x.cr:1:require "burl-backend"' \
    >"$work/rule5-probe-a"
  printf '%s\n' \
    'raylib-compose/src/raylib-compose/x.cr:1:  x = Burl::UI::Fonts' \
    >"$work/rule5-probe-b"
  layering_rule5_violations "$work/rule5-probe-a" "$work/rule5-probe-a.out"
  layering_rule5_violations "$work/rule5-probe-b" "$work/rule5-probe-b.out"
  if [ ! -s "$work/rule5-probe-a.out" ] || [ ! -s "$work/rule5-probe-b.out" ]; then
    echo "layering-check: refusing -- rule 5's pattern did not match its own" \
      "canned presence lines (a burl require, a Burl:: name), so it could not" \
      "see a burl name in raylib-compose either. Check the grep in use." >&2
    return 2
  fi
  return 0
}


# Lines of burl-md that name burl, burl-ui or raylib (plan 308; proposed
# by burl-44 and ruled by the coordinator, 2026-10-05). burl-md is the
# grammar and model that backend/ adapts, so the dependency runs one
# way: backend requires burl-md, and burl-md names nothing of burl's and
# nothing that draws. Rule 1 cannot see the reverse direction -- it asks
# what backend requires -- so a `require "burl-backend"` in burl-md, or
# a `Burl::Blocks` named with no require at all inside burl-mcp's
# program, would pass every other check.
#
# Input is `grep -Hn ''` over every `.cr` under `burl-md/src`. Three
# arms, each with a selftest fixture only it catches; A and B are rule
# 5's, copied rather than shared, because the two shards' own names
# differ (`burl-md` is itself a `burl-` name and is not a violation):
#
#   A. a require naming burl: a `burl-...` or `burl/...` shard other
#      than burl-md itself, or a relative path into burl's own source
#      trees (`backend/src/`, `ui/src/`);
#   B. the `Burl` namespace used in code: `Burl::` or `Burl.` on a word
#      boundary, which `BurlMd::` is not. Inside burl-mcp's program
#      `Burl::Blocks` is already loaded, so burl-md could name it with no
#      require and still compile; only this arm sees that;
#   C. anything that draws: a `raylib...` require, or `Raylib`, `Raygui`,
#      `RaylibWidgets` or `RaylibCompose` used in code. Plan 308 rules
#      that burl-md "owns grammar and model, not drawing".
#
# Comments are cut exactly as rules 4 and 5 cut them, with the same two
# known weaknesses: it is lexical, and a `#` inside a non-interpolating
# string still reads as a comment. A red is always real; a green is
# weaker than it looks.
#
# The fourth argument names the shards whose own requires are allowed, as
# an ERE alternation; it defaults to burl-md, and rule 8 passes
# `burl-md|burl-recipe` to hold burl-recipe to the same three arms.
layering_rule6_violations() {
  local lines="$1" out="$2" strip="${3:-}" allow="${4:-burl-md}"
  while IFS=: read -r path _ text; do
    [ -n "$strip" ] && path="${path#"$strip"/}"
    printf '%s\n' "$text" |
      sed -E 's/#([^{].*)?$//' |
      grep -oE 'require[[:space:]]+"(burl[-/][^"]*|[^"]*(backend|ui)/src/[^"]*|raylib[^"]*)"|(^|[^A-Za-z0-9_])(Burl|Raylib|Raygui|RaylibWidgets|RaylibCompose)(::|\.)[A-Za-z_]*' |
      sed -E 's/^[^A-Za-z]//; s/[[:space:]]+/ /g; s/ /_/g' |
      grep -vE "^require_\"($allow)(/[^\"]*)?\"\$" |
      while IFS= read -r token; do
        echo "$path $token names-burl-or-raylib"
      done
  done <"$lines" | sort -u >"$out"
}

# Whether rule 6's pattern can see anything at all, here, with this grep.
# burl-md legitimately names none of it, so -- as for rule 5 -- the
# presence is supplied: one canned line per arm, and the rule refuses if
# any comes back empty rather than reporting green over a population it
# could not have seen into.
layering_rule6_standing() {
  local work="$1" arm
  printf '%s\n' 'burl-md/src/burl-md/x.cr:1:require "burl-backend"' >"$work/rule6-probe-a"
  printf '%s\n' 'burl-md/src/burl-md/x.cr:1:  x = Burl::Blocks' >"$work/rule6-probe-b"
  printf '%s\n' 'burl-md/src/burl-md/x.cr:1:  x = Raylib::Color' >"$work/rule6-probe-c"
  for arm in a b c; do
    layering_rule6_violations "$work/rule6-probe-$arm" "$work/rule6-probe-$arm.out"
    if [ ! -s "$work/rule6-probe-$arm.out" ]; then
      echo "layering-check: refusing -- rule 6's pattern did not match its own" \
        "canned presence line for arm $arm, so it could not see that name in" \
        "burl-md either. Check the grep in use." >&2
      return 2
    fi
  done
  return 0
}

# Lines of burl-recipe that name burl, ui or raylib (ADR-0064, plan 430).
#
# The recipe language is a library the backend uses, and it reaches a
# notebook only through the host interface the backend implements
# (ADR-0064, section 9). So, as for burl-md, the backend may require it
# and it may name nothing of the backend's. A `Burl::Notes` named with
# no require at all would still compile inside burl-mcp's program, which
# is why arm B matters here too. Rule 6's three arms apply unchanged; the
# only difference is that burl-recipe's own requires, and burl-md's,
# which supplies its link grammar, are allowed.
layering_rule8_violations() {
  layering_rule6_violations "$1" "$2" "${3:-}" 'burl-md|burl-recipe'
}

# Whether rule 8's pattern can see anything here: rule 6's standing
# check, over lines spelled as burl-recipe's, through rule 8's own
# allowance, so a widened allowance that swallowed an arm refuses.
layering_rule8_standing() {
  local work="$1" arm
  printf '%s\n' 'burl-recipe/src/burl-recipe/x.cr:1:require "burl-backend"' >"$work/rule8-probe-a"
  printf '%s\n' 'burl-recipe/src/burl-recipe/x.cr:1:  x = Burl::Notes' >"$work/rule8-probe-b"
  printf '%s\n' 'burl-recipe/src/burl-recipe/x.cr:1:  x = Raylib::Color' >"$work/rule8-probe-c"
  for arm in a b c; do
    layering_rule8_violations "$work/rule8-probe-$arm" "$work/rule8-probe-$arm.out"
    if [ ! -s "$work/rule8-probe-$arm.out" ]; then
      echo "layering-check: refusing -- rule 8's pattern did not match its own" \
        "canned presence line for arm $arm, so it could not see that name in" \
        "burl-recipe either. Check the grep in use." >&2
      return 2
    fi
  done
  return 0
}


# Lines of ui/src that ask the backend for the guidance cascade (plan
# 281 item 133, from #525). Paul ruled on 2026-09-23 that "the MCP sees
# the cascade but the user does not": the UI shows only the selected
# note's OWN guidance, and never what it inherits, what blocks it, or
# its precedence. `app.cr` and `app_guidance.cr` say that is enforced by
# data -- `ui/` never calls `Guidance#cascade`, so it has nothing of the
# cascade to draw -- and until this rule nothing checked that sentence.
#
# Input is `grep -Hn ''` over every `.cr` under `ui/src`. Two arms, each
# with a selftest fixture only it catches:
#
#   A. a call to `cascade`: `.cascade` or `&.cascade`, on a word
#      boundary, so `.cascades` and `.cascade_x` are not;
#   B. the result's type by name, `Cascade` as a constant (bare, or
#      `Guidance::Cascade`), which a UI could hold or build without the
#      call ever appearing in its own lines.
#
# Case matters: `ON DELETE CASCADE` and the word "cascades" are SQL and
# prose, and the UI's comments use both. Comments are cut as rules 4-6
# cut them, with their two known weaknesses: it is lexical (a call made
# through a macro or `send` is invisible), and a `#` inside a
# non-interpolating string still reads as a comment. A red is always
# real; a green is weaker than it looks.
#
# One awk pass rather than rule 6's loop of seds per line: ui/src is
# over 100k lines, and a few processes per line took minutes.
layering_rule7_violations() {
  local lines="$1" out="$2" strip="${3:-}"
  awk -v STRIP="$strip" '
    {
      path = $0
      sub(/:.*/, "", path)
      text = substr($0, length(path) + 2)
      sub(/^[0-9]+:/, "", text)
      if (STRIP != "" && index(path, STRIP "/") == 1) path = substr(path, length(STRIP) + 2)
      # The comment cut rules 4-6 make: from the first `#` that does not
      # open an interpolation.
      if (match(text, /#([^{].*)?$/)) text = substr(text, 1, RSTART - 1)
      while (match(text, /\.cascade([^A-Za-z0-9_?!]|$)|(^|[^A-Za-z0-9_])(Guidance::)?Cascade([^A-Za-z0-9_]|$)/)) {
        tok = substr(text, RSTART, RLENGTH)
        text = substr(text, RSTART + RLENGTH)
        sub(/^[^.A-Za-z]/, "", tok)
        sub(/[^A-Za-z]$/, "", tok)
        print path " " tok " reads-the-cascade"
      }
    }
  ' "$lines" | sort -u >"$out"
}

# Whether rule 7's pattern can see anything at all, here, with this grep.
# ui/src legitimately names neither arm, so -- as for rules 5 and 6 --
# the presence is supplied: one canned line per arm, and the rule refuses
# if either comes back empty rather than reporting green over a
# population it could not have seen into.
layering_rule7_standing() {
  local work="$1" arm
  printf '%s\n' 'ui/src/burl_ui/x.cr:1:  c = guidance.cascade(id)' >"$work/rule7-probe-a"
  printf '%s\n' 'ui/src/burl_ui/x.cr:1:  @held : Burl::Guidance::Cascade? = nil' >"$work/rule7-probe-b"
  for arm in a b; do
    layering_rule7_violations "$work/rule7-probe-$arm" "$work/rule7-probe-$arm.out"
    if [ ! -s "$work/rule7-probe-$arm.out" ]; then
      echo "layering-check: refusing -- rule 7's pattern did not match its own" \
        "canned presence line for arm $arm, so it could not see that name in" \
        "ui/src either. Check the grep in use." >&2
      return 2
    fi
  done
  return 0
}

# The files that read `note_hashes` by SQL, with how many such lines each
# holds (BATCH-TREE, security-coordinator's condition). Inside a write
# window a stored hash may be behind until `Merkle.settle` has run, so a
# new reader has to be looked at: does it call it first, or can it never
# run on a write's connection? Then raise its file's number here.
# `migrate.cr` is left out: it runs at open, in no write window. `bell`'s
# second read asks only whether a note has a hash and never reads it.
RULE9_READERS="bell:2 conflicts_undo:1 fork_fresh:1 import_vouch:1 \
mcp/tools/recipe_run/sent_recipe:1 merkle:8 note_log:2 note_rows:3 \
recipe/trigger_watch:1 seen:4"

# Input is `grep -Hn ''` over every `.cr` under `backend/src`. Lexical, as
# the rules above: SQL that breaks the line between `FROM` or `JOIN` and
# the table's name is not seen.
layering_rule9_violations() {
  local lines="$1" out="$2" strip="${3:-}"
  awk -v STRIP="$strip" -v NAMED="$RULE9_READERS" '
    BEGIN {
      n = split(NAMED, pairs, " ")
      for (i = 1; i <= n; i++) {
        split(pairs[i], p, ":")
        named["backend/src/burl/" p[1] ".cr"] = p[2]
      }
    }
    {
      path = $0
      sub(/:.*/, "", path)
      text = substr($0, length(path) + 2)
      sub(/^[0-9]+:/, "", text)
      if (STRIP != "" && index(path, STRIP "/") == 1) path = substr(path, length(STRIP) + 2)
      if (path == "backend/src/burl/migrate.cr" || text ~ /^[[:space:]]*#/) next
      seen[path] = 1
      if (text ~ /(FROM|JOIN)[[:space:]]+note_hashes/) found[path]++
    }
    END {
      # A named file is held to its number only when it is in the input.
      for (path in seen)
        if (found[path] + 0 != named[path] + 0)
          print path " note_hashes read-" found[path] + 0 "-times-named-" named[path] + 0
    }
  ' "$lines" | sort -u >"$out"
}

# The files that open a SAVEPOINT, with how many such lines each holds
# (BATCH-TREE, security-coordinator's condition). None may be opened while
# a write window has marks open: rolling back takes a hash back and leaves
# its mark settled. A new one has to show it cannot run inside
# `Notes#atomically`, then be named here.
RULE10_SAVEPOINTS=""

# Input as rule 9's.
layering_rule10_violations() {
  local lines="$1" out="$2" strip="${3:-}"
  awk -v STRIP="$strip" -v NAMED="$RULE10_SAVEPOINTS" '
    BEGIN {
      n = split(NAMED, pairs, " ")
      for (i = 1; i <= n; i++) {
        split(pairs[i], p, ":")
        named["backend/src/burl/" p[1] ".cr"] = p[2]
      }
    }
    {
      path = $0
      sub(/:.*/, "", path)
      text = substr($0, length(path) + 2)
      sub(/^[0-9]+:/, "", text)
      if (STRIP != "" && index(path, STRIP "/") == 1) path = substr(path, length(STRIP) + 2)
      if (text ~ /^[[:space:]]*#/) next
      seen[path] = 1
      if (text ~ /(^|[^A-Za-z_])SAVEPOINT [A-Za-z_#]/ && text !~ /(RELEASE|TO) SAVEPOINT/) found[path]++
    }
    END {
      for (path in seen)
        if (found[path] + 0 != named[path] + 0)
          print path " opens-savepoint-" found[path] + 0 "-times-named-" named[path] + 0
    }
  ' "$lines" | sort -u >"$out"
}
