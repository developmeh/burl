# Mutant-site counter, operator set v1 (#532).
#
#     grep -Hn '' <file>... | awk -f mutation/mask.awk -f mutation/sites.awk
#
# Input:  grep -Hn '' over the population, each file's lines in order
# Output: path:line:OPERATOR:token   -- one line per site, density 1
#
# **What is code, and which occurrences qualify, is `mask.awk`'s** -- the
# same definition `mutate.awk` applies them with, so a site exists
# exactly when `mutate.awk` can apply it (lane-mutmask). This file only
# chooses the operators and prints. It used to blank literals with its
# own regexes; see mask.awk for the 14 sites at e2962e7c that disagreed.
#
# The mask carries state across lines (an open string, a heredoc), so it
# is reset at each new file and fed every line in order.
#
# An operator definition (`def <=`) yields no site, and that is decided in
# mask.awk's mk_find alone: the NUM_LITERAL and EARLY_EXIT patterns below
# cannot match a line that opens with `def`.
function tally(m, raw, path, lineno,   i, ntok, toks, ops) {
  # NUM_LITERAL, and only on a screaming-snake constant's value.
  # NOT every integer: array indices, bit widths and version numbers yield
  # mutants that crash everything or change nothing, and both are noise.
  # NOT integers in comparisons either -- `x < 2` is already a
  # CMP_BOUNDARY site, and mutating the bound and the operator are the
  # same defect class, so counting both would double the population for
  # one question.
  if (m ~ /^[ \t]*[A-Z][A-Z0-9_]*[ \t]*=[ \t]*-?[0-9]/) site(1, path, lineno, "NUM_LITERAL", "const")

  ntok = split("<= >= == != < > && || unless if true false", toks, " ")
  split("CMP_BOUNDARY CMP_BOUNDARY CMP_NEGATE CMP_NEGATE CMP_BOUNDARY CMP_BOUNDARY BOOL_CONNECTOR BOOL_CONNECTOR COND_INVERT COND_INVERT BOOL_LITERAL BOOL_LITERAL", ops, " ")
  for (i = 1; i <= ntok; i++) site(mk_count(m, raw, toks[i]), path, lineno, ops[i], toks[i])

  if (m ~ /^[ \t]*(return|next|break)([ \t]|$)/) site(1, path, lineno, "EARLY_EXIT", "guard")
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
# (k >= 2) is `tok#k`, counted left to right by `mask.awk`'s mk_find.
function site(n, path, lineno, op, tok,   k) {
  for (k = 0; k < n; k++) print path ":" lineno ":" op ":" tok (k ? "#" (k + 1) : "")
}

{
  path = $0; sub(/:.*/, "", path)
  rest = substr($0, length(path) + 2)
  lineno = rest; sub(/:.*/, "", lineno)
  text = rest; sub(/^[0-9]+:/, "", text)
  if (path != prevpath) { mk_reset(); prevpath = path }
  tally(mk_line(text), text, path, lineno)
}
