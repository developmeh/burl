# Blank the BODY of every Crystal heredoc, keeping line numbering.
# Input/output: grep -Hn '' format.  A heredoc body is string content:
# `<>` is SQL not-equals, `<` is an HTML tag, and neither is Crystal.
#
# **Redundant since lane-mutmask, and kept harmless.** `mask.awk` masks a
# heredoc body itself, so `sites.awk` no longer needs this before it.
# The terminator line is now passed through, not blanked: the mask ends
# the heredoc on it, and a terminator it never saw would leave the rest
# of the file masked as heredoc. A terminator is one identifier, so it is
# never a site either way.
{
  path = $0; sub(/:.*/, "", path)
  rest = substr($0, length(path) + 2)
  ln = rest; sub(/:.*/, "", ln)
  text = rest; sub(/^[0-9]+:/, "", text)

  if (path != prevpath) { inhere = 0; term = "" }
  prevpath = path

  if (inhere) {
    t = text; gsub(/^[ \t]+|[ \t]+$/, "", t)
    if (t == term) { inhere = 0; print path ":" ln ":" text; next }
    print path ":" ln ":"          # body: emitted blank
    next
  }
  if (match(text, /<<[-~][A-Z][A-Za-z0-9_]*/)) {
    term = substr(text, RSTART + 3, RLENGTH - 3)
    inhere = 1
  }
  print path ":" ln ":" text
}
