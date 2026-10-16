# What counts as CODE on a line, and which occurrences of a token in it
# qualify as a mutation site -- the ONE definition `sites.awk` and
# `mutate.awk` both load (#532, plan 310, lane-mutmask):
#
#     awk -f mutation/mask.awk -f mutation/sites.awk
#     awk -f mutation/mask.awk -f mutation/mutate.awk
#
# Because both scripts load this file, a site exists exactly when
# mutate.awk can apply it. A second reading of what is code, in either
# script, gives sites naming an occurrence mutate.awk cannot find
# (NOT-APPLIED) and occurrences no site names (mutants never generated).
#
# Plain POSIX awk: lenovo-server's `awk` is mawk 1.3.4, the selftests
# run gawk, and both must read this the same way (`selftest-gate.sh`
# reads every fixture under gawk and mawk, and fails if either is missing).
#
# `mk_line(s)` returns `s` with every character that is not code -- the
# inside of a string, char, percent or heredoc literal, and a comment --
# replaced by a space. It is LENGTH-PRESERVING, so a column in the mask
# is a column in the line, and an edit found in the mask can never land
# inside a literal: an edit inside a literal always compiles, which
# would read as a survivor.
#
# It carries state ACROSS lines (an open string, a percent literal's
# nesting, a heredoc body), so a caller feeds it every line of a file in
# order and calls `mk_reset()` at the start of each file. Interpolation
# (`#{...}`) is code, with its own braces counted and one level of
# string inside it masked.
#
# A regex literal (`/.../`) is a literal too, when its `/` starts a
# value: the previous non-blank is not part of one, as for a percent
# literal, so `a / b` stays division. It ends at the end of its line,
# so a `/` misread as one masks one line at most.
#
# **The population is the code a LINUX build compiles**, because the run
# box is Linux: a mutant on a line Linux never compiles can only survive.
# So the branch of `{% if flag?(:darwin) %}` before its `{% else %}`, and
# the else of `{% if flag?(:linux) %}`, are masked whole, with nested
# macro blocks counted so their `{% end %}` does not close the branch.
# Only those two conditions, each alone on its line, are recognised;
# any other macro condition is code on both branches. The gate's own
# lines stay code: Linux evaluates them (`mk_gate`).
#
# Not modelled, and so treated as code: macro bodies other than those
# branches. Both scripts see them identically, so they still agree.

function mk_reset() {
  MK_mode = ""; MK_close = ""; MK_open = ""; MK_depth = 0; MK_interp = 0
  MK_in_i = 0; MK_ibraces = 0; MK_istr = 0; MK_hterm = ""; MK_hpend = 0
  MK_gate = 0; MK_mdepth = 0; MK_dead = 0
}

# One line of the file, masked; see the header. The literal scanning is
# `mk_text`'s, run on every line, dead or not, so a string or heredoc
# opened in a dead branch still closes where Crystal closes it.
function mk_line(s,   dead, out, n, i) {
  dead = MK_dead
  if (MK_mode == "" && !MK_in_i && s ~ /^[ \t]*\{%.*%\}[ \t]*$/ && mk_gate(s)) dead = 0
  out = mk_text(s)
  if (!dead) return out
  n = length(out); out = ""
  for (i = 1; i <= n; i++) out = out " "
  return out
}

# A macro control line, `{% ... %}` alone on its line: updates the gate
# for the lines after it, and says whether this line is one of the
# gate's own (its `if`, `else`, `elsif` or `end`), which is never dead.
function mk_gate(s,   t) {
  t = s; sub(/^[ \t]*\{%[ \t]*/, "", t); sub(/[ \t]*%\}[ \t]*$/, "", t)
  if (!MK_gate) {
    if (t ~ /^if[ \t]+flag\?\(:darwin\)$/) { MK_gate = 1; MK_mdepth = 0; MK_dead = 1; return 1 }
    if (t ~ /^if[ \t]+flag\?\(:linux\)$/)  { MK_gate = 1; MK_mdepth = 0; MK_dead = 0; return 1 }
    return 0
  }
  if (t ~ /^(if|unless|for|begin)([ \t(]|$)/) { MK_mdepth++; return 0 }
  if (t == "end") {
    if (MK_mdepth > 0) { MK_mdepth--; return 0 }
    MK_gate = 0; MK_dead = 0; return 1
  }
  if (MK_mdepth > 0) return 0
  # After an `elsif` the conditions are no longer the recognised one, so
  # every later branch is code (MK_gate 2).
  if (t == "else") { MK_dead = (MK_gate == 2) ? 0 : !MK_dead; return 1 }
  if (t ~ /^elsif([ \t(]|$)/) { MK_gate = 2; MK_dead = 0; return 1 }
  return 0
}

# Whether the code before a `/` (trailing blanks removed) ends a value,
# which makes the `/` division rather than the start of a regex literal;
# `nx` is the character after the `/`. A method name may end in `?` or
# `!`, so `x? / 2` is division; a `?` or `!` after a blank is a ternary
# or a negation, and starts a value. A reserved word ends no value, so
# `when /a<b/` starts a pattern, unless it follows `.`, `:` or `@` and so
# names a method or a variable.
#
# The list is Crystal 1.21.0's reserved words (`Keyword` in the
# compiler's src/compiler/crystal/syntax/token.cr, the compiler burl
# builds with) less those after which `/` is division or a name.
# `self`, `super`, `nil`, `true`, `false`, `of`, `type`, `for`, `union`,
# `verbatim` and `uninitialized` parse as a value before ` / 2`, and
# after `def` or `macro` the `/` names a method. `end` closes a value:
# `begin; 4; end / 2` compiles as division, and the `if` and `case`
# forms are refused either way. `yield` is either, by spacing, as
# Crystal decides it: `yield / 2` divides and `yield /a/` is a pattern.
# Each was checked with 1.21.0, by `crystal tool format` and for `end`
# by `crystal build --no-codegen`, on 2026-10-16. `nil?` and the other
# `?` forms end a value by the rule above.
function mk_ends_value(pv, nx,   L, p, w) {
  L = length(pv); p = substr(pv, L, 1)
  if (p ~ /[?!]/ && substr(pv, L - 1, 1) ~ /[A-Za-z0-9_]/) return 1
  if (p !~ /[A-Za-z0-9_)\]}]/) return 0
  if (match(pv, /[A-Za-z_][A-Za-z0-9_]*$/)) {
    w = substr(pv, RSTART)
    if (RSTART > 1 && substr(pv, RSTART - 1, 1) ~ /[.:@]/) return 1
    if (w == "yield") return (nx == "" || nx ~ /[ \t]/)
    if (w ~ /^(abstract|alias|alignof|annotation|as|asm|begin|break|case|class|do|else|elsif|ensure|enum|extend|fun|if|in|include|instance_alignof|instance_sizeof|lib|module|next|offsetof|out|pointerof|private|protected|require|rescue|return|select|sizeof|struct|then|typeof|unless|until|when|while|with)$/) return 0
  }
  return 1
}

function mk_closer(c) {
  if (c == "(") return ")"; if (c == "[") return "]"
  if (c == "{") return "}"; if (c == "<") return ">"
  return c
}

function mk_text(s,   n, i, c, nx, out, j, t, d, k, prev) {
  n = length(s); out = ""
  # A heredoc body is wholly literal, and so is its terminator line's
  # leading whitespace; the terminator itself ends it.
  if (MK_mode == "here") {
    t = s; gsub(/^[ \t]+|[ \t]+$/, "", t)
    if (t == MK_hterm) { MK_mode = ""; MK_hterm = "" }
    for (i = 1; i <= n; i++) out = out " "
    return out
  }
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1); nx = substr(s, i + 1, 1)

    # --- inside an interpolation: code, until its own closing brace ---
    if (MK_in_i) {
      if (MK_istr) {                         # a string inside #{...}
        if (c == "\\") { out = out "  "; i++; continue }
        if (c == "\"") MK_istr = 0
        out = out " "; continue
      }
      if (c == "\"") { MK_istr = 1; out = out " "; continue }
      if (c == "{") MK_ibraces++
      if (c == "}") {
        if (MK_ibraces == 0) { MK_in_i = 0; out = out " "; continue }
        MK_ibraces--
      }
      out = out c; continue
    }

    # --- inside a string, percent or regex literal ---
    if (MK_mode == "str" || MK_mode == "pct" || MK_mode == "rx") {
      if (c == "\\") { out = out " "; if (i < n) out = out " "; i++; continue }
      if (MK_interp && c == "#" && nx == "{") {
        MK_in_i = 1; MK_ibraces = 0; MK_istr = 0; out = out "  "; i++; continue
      }
      if (MK_mode == "pct" && MK_open != MK_close && c == MK_open) MK_depth++
      if (c == MK_close) {
        if (MK_mode == "pct" && MK_depth > 0) MK_depth--
        else MK_mode = ""
      }
      out = out " "; continue
    }

    # --- code ---
    if (c == "#") { while (i <= n) { out = out " "; i++ }; break }
    if (c == "\"") { MK_mode = "str"; MK_close = "\""; MK_open = "\""; MK_depth = 0; MK_interp = 1; out = out " "; continue }
    if (c == "'") {
      # A char literal: 'x', '\x', '\u{...}'. Its closing quote is found
      # by the escape rules, never by the next quote -- '\'' and '\\'
      # are where a regex reading went wrong.
      j = i + 1
      if (substr(s, j, 1) == "\\") {
        if (substr(s, j + 1, 1) == "u" && substr(s, j + 2, 1) == "{") {
          k = index(substr(s, j + 3), "}"); j = (k ? j + 2 + k : n)
        } else j = j + 1
      }
      j = j + 1
      if (substr(s, j, 1) == "'") { for (k = i; k <= j; k++) out = out " "; i = j; continue }
      out = out c; continue                   # not a char literal after all
    }
    if (c == "%") {
      # A percent literal is `%` then a delimiter, optionally after one
      # of q Q w i r, with nothing between -- `a % b` is modulo. It must
      # also start a value: the previous non-blank is not part of one.
      prev = out; sub(/[ \t]+$/, "", prev); prev = substr(prev, length(prev), 1)
      t = nx; d = substr(s, i + 2, 1); k = 1
      if (t ~ /[qQwir]/ && d ~ /[(\[{<|]/) { k = 2; t = d }
      if (t ~ /[(\[{<|]/ && prev !~ /[A-Za-z0-9_)\]}]/) {
        MK_mode = "pct"; MK_open = t; MK_close = mk_closer(t); MK_depth = 0
        MK_interp = (k == 1 || nx == "Q" || nx == "r")
        for (j = 0; j <= k; j++) out = out " "; i = i + k; continue
      }
    }
    if (c == "/") {
      # `//` is integer division, never an empty pattern.
      if (nx == "/") { out = out "//"; i++; continue }
      prev = out; sub(/[ \t]+$/, "", prev)
      if (!mk_ends_value(prev, nx)) {
        MK_mode = "rx"; MK_open = "/"; MK_close = "/"; MK_depth = 0; MK_interp = 1
        out = out " "; continue
      }
    }
    if (c == "<" && nx == "<" && match(substr(s, i), /^<<[-~][A-Z][A-Za-z0-9_]*/)) {
      MK_hterm = substr(s, i + 3, RLENGTH - 3); MK_hpend = 1
    }
    out = out c
  }
  # A regex literal ends with its line (see the header).
  if (MK_mode == "rx") MK_mode = ""
  # A heredoc opened on this line: its body starts on the next.
  if (MK_hpend) { MK_hpend = 0; MK_mode = "here" }
  return out
}

# Lines whose tokens are never sites: an operator DEFINITION (`def <=`,
# `def ==`), where the token is a method name and not a comparison.
function mk_line_skipped(raw) {
  return raw ~ /^[ \t]*(private +|protected +)?(def|macro) +(self\.)?[<>=!\[]/
}

# The column of the `want`-th QUALIFYING occurrence of `tok` in the
# masked line m (raw is the line itself), or 0. `mk_count` is how many
# there are. A symbol token does not qualify inside a longer operator
# (`<=>`, `<<`, `>>`, `=>`, `->`, `===`, `||=`, `&&=`); a word token does
# not qualify inside a longer word, after `.`, `:` or `@`, or before `?`
# or `!`; and the `<` of `class X < Y` is inheritance.
function mk_find(m, raw, tok, want,   i, n, L, before, after, seen, inh) {
  if (mk_line_skipped(raw)) return 0
  n = length(m); L = length(tok); seen = 0
  inh = (tok == "<" && raw ~ /^[ \t]*(private +)?(abstract +)?(class|struct) +[A-Z]/)
  for (i = 1; i <= n - L + 1; i++) {
    if (substr(m, i, L) != tok) continue
    before = (i == 1) ? " " : substr(m, i - 1, 1)
    after  = substr(m, i + L, 1); if (after == "") after = " "
    if (tok == "if" || tok == "unless" || tok == "true" || tok == "false") {
      if (before ~ /[A-Za-z0-9_.:@]/ || after ~ /[A-Za-z0-9_?!]/) continue
    } else {
      if (before ~ /[<>=!]/ || after ~ /[<>=]/) continue
      if (tok == ">" && before == "-") continue
    }
    if (inh) { inh = 0; continue }
    if (++seen == want) return i
  }
  return 0
}
function mk_count(m, raw, tok,   k) {
  for (k = 0; mk_find(m, raw, tok, k + 1); k++) ;
  return k
}
