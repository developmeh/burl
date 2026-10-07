# Mutant-site counter, operator set v1 (#532).
#
# Input:  grep -Hn '' <file>...   over the population
# Output: path:line:OPERATOR:token   -- one line per site, density 1
#
# Interpolation bodies are lifted out BEFORE string literals are blanked,
# the way `layering_rule3_violations` does it: Crystal puts code inside
# strings, and a scan that blanks them wholesale cannot see `"#{a == b}"`.
#
# Counting is sequential and DESTRUCTIVE -- each operator's gsub consumes
# its own matches before the next runs -- so `<=` is never also counted as
# `<`, and no site is counted twice.  gsub returns the number of
# substitutions, which is the count.
function scan(text, path, lineno,   i, n, rest, code, t) {
  code = ""
  rest = text
  while ((i = index(rest, "#{")) > 0) {
    rest = substr(rest, i + 2)
    n = index(rest, "}")
    if (n == 0) break
    code = code " " substr(rest, 1, n - 1)
    rest = substr(rest, n + 1)
  }
  gsub(/"[^"]*"/, "\"\"", text)
  gsub(/'[^']*'/, "''", text)
  sub(/[ \t]#[^{].*$/, "", text)
  sub(/^[ \t]*#.*$/, "", text)

  t = text " ;; " code
  tally(t, path, lineno, text)
}

function tally(t, path, lineno, raw,   k, n) {
  # Tokens that merely CONTAIN a comparison or connector.
  gsub(/<=>/, " SPACESHIP ", t); gsub(/<>/, " SQLNE ", t); gsub(/<</, " SHOVEL ", t)
  gsub(/>>/,  " RSHIFT ", t);    gsub(/=>/, " ARROW ", t)
  gsub(/->/,  " PROC ", t);      gsub(/\|\|=/, " OREQ ", t)
  gsub(/&&=/, " ANDEQ ", t);     gsub(/===/, " CASEEQ ", t)

  # `class X < Y` is inheritance; `def <=`/`def ==` DEFINE the operator.
  if (raw ~ /^[ \t]*(abstract +)?(class|struct) +[A-Z]/) sub(/</, " INHERIT ", t)
  if (raw ~ /^[ \t]*(private +)?(def|macro) +(self\.)?[<>=!\[]/) return

  # NUM_LITERAL, and only on a screaming-snake constant's value.
  # NOT every integer: array indices, bit widths and version numbers yield
  # mutants that crash everything or change nothing, and both are noise.
  # NOT integers in comparisons either -- `x < 2` is already a
  # CMP_BOUNDARY site, and mutating the bound and the operator are the
  # same defect class, so counting both would double the population for
  # one question.
  if (raw ~ /^[ \t]*[A-Z][A-Z0-9_]*[ \t]*=[ \t]*-?[0-9]/) site(1, path, lineno, "NUM_LITERAL", "const")

  n = gsub(/<=/, " LE ", t);     site(n, path, lineno, "CMP_BOUNDARY", "<=")
  n = gsub(/>=/, " GE ", t);     site(n, path, lineno, "CMP_BOUNDARY", ">=")
  n = gsub(/==/, " EQ ", t);     site(n, path, lineno, "CMP_NEGATE", "==")
  n = gsub(/!=/, " NE ", t);     site(n, path, lineno, "CMP_NEGATE", "!=")
  n = gsub(/</,  " LT ", t);     site(n, path, lineno, "CMP_BOUNDARY", "<")
  n = gsub(/>/,  " GT ", t);     site(n, path, lineno, "CMP_BOUNDARY", ">")
  n = gsub(/&&/, " AND ", t);    site(n, path, lineno, "BOOL_CONNECTOR", "&&")
  n = gsub(/\|\|/, " OR ", t);   site(n, path, lineno, "BOOL_CONNECTOR", "||")

  n = gsub(/(^|[^A-Za-z0-9_])unless([^A-Za-z0-9_?!]|$)/, " UNLESS ", t)
  site(n, path, lineno, "COND_INVERT", "unless")
  n = gsub(/(^|[^A-Za-z0-9_])if([^A-Za-z0-9_?!]|$)/, " IF ", t)
  site(n, path, lineno, "COND_INVERT", "if")

  n = gsub(/(^|[^A-Za-z0-9_.:@])true([^A-Za-z0-9_?!]|$)/, " TRUE ", t)
  site(n, path, lineno, "BOOL_LITERAL", "true")
  n = gsub(/(^|[^A-Za-z0-9_.:@])false([^A-Za-z0-9_?!]|$)/, " FALSE ", t)
  site(n, path, lineno, "BOOL_LITERAL", "false")

  if (raw ~ /^[ \t]*(return|next|break)([ \t]|$)/) site(1, path, lineno, "EARLY_EXIT", "guard")
}

# **Each occurrence is its own site, and says which it is.** A line with
# the token twice used to print two IDENTICAL sites, and `mutate.awk`
# mutated the first occurrence for both: lenovo-server's 702 and 703
# (`diff3.cr:122`, `while i < b_mid.size || j < o_mid.size`) were one
# mutant run twice, and the second `<` was never mutated. 203 of the
# 5,828 sites at 352291d7 were such repeats (lane-mutverdict).
#
# The first occurrence keeps the bare token, so a line with the token
# once -- nearly every line -- is the same site it always was; the k-th
# (k >= 2) is `tok#k`, counted left to right by `mutate.awk`.
function site(n, path, lineno, op, tok,   k) {
  for (k = 0; k < n; k++) print path ":" lineno ":" op ":" tok (k ? "#" (k + 1) : "")
}

{
  path = $0; sub(/:.*/, "", path)
  rest = substr($0, length(path) + 2)
  lineno = rest; sub(/:.*/, "", lineno)
  text = rest; sub(/^[0-9]+:/, "", text)
  scan(text, path, lineno)
}
