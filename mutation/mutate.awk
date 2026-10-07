# Apply one mutation.  argv: OP, TOKEN, LINENO ; stdin: the whole file.
# Prints the file with that line mutated, and the mutated line to stderr.
# TOKEN `tok#k` mutates the k-th qualifying occurrence on the line, as
# `sites.awk` numbers them; a bare `tok` is the first.
#
# The token is located through a LENGTH-PRESERVING mask: characters
# inside a string literal or a comment become spaces, characters inside
# a `#{...}` interpolation stay as themselves.  Column indices in the
# mask are therefore column indices in the raw line, so the edit can
# never land inside a literal -- which matters because an edit inside a
# literal always compiles, and would bias a stillborn rate downward.
function mask(s,   i, c, n, out, instr, inchar, ininterp, prev) {
  out = ""; instr = 0; inchar = 0; ininterp = 0; n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (!instr && !inchar && c == "#" && !ininterp) { while (i <= n) { out = out " "; i++ } break }
    if (instr && c == "#" && substr(s, i+1, 1) == "{") { ininterp = 1; out = out "  "; i += 1; continue }
    if (ininterp && c == "}") { ininterp = 0; out = out " "; continue }
    if (ininterp) { out = out c; continue }
    if (!inchar && c == "\"" && prev != "\\") { instr = !instr; out = out " "; prev = c; continue }
    if (!instr && c == "'" && prev != "\\") { inchar = !inchar; out = out " "; prev = c; continue }
    out = out ((instr || inchar) ? " " : c)
    prev = c
  }
  return out
}
# The `want`-th occurrence, left to right, of the ones that qualify.
# `sites.awk` names the k-th as `tok#k`; a bare token is the first.
function find(m, tok, want,   i, n, c, before, after, seen) {
  n = length(m); seen = 0
  for (i = 1; i <= n - length(tok) + 1; i++) {
    if (substr(m, i, length(tok)) != tok) continue
    before = (i == 1) ? " " : substr(m, i-1, 1)
    after  = substr(m, i + length(tok), 1); if (after == "") after = " "
    if (tok == "if" || tok == "unless" || tok == "true" || tok == "false") {
      if (before ~ /[A-Za-z0-9_.:@]/ || after ~ /[A-Za-z0-9_?!]/) continue
    } else {
      if (before ~ /[<>=!]/ || after ~ /[<>=]/) continue
    }
    if (++seen == want) return i
  }
  return 0
}
BEGIN { split("<=:<,>=:>,<:<=,>:>=,==:!=,!=:==,&&:||,||:&&,if:unless,unless:if,true:false,false:true", pairs, ",")
        for (k in pairs) { split(pairs[k], kv, ":"); to[kv[1]] = kv[2] } }
NR == LN {
  if (OP == "EARLY_EXIT") { print "" > "/dev/stderr"; next }           # delete the guard
  m = mask($0)
  if (OP == "NUM_LITERAL") {
    if (match($0, /=[ \t]*-?[0-9][0-9_]*/)) {
      v = substr($0, RSTART, RLENGTH); sub(/^=[ \t]*/, "", v); gsub(/_/, "", v)
      new = substr($0, 1, RSTART - 1) "= " (v + 1) substr($0, RSTART + RLENGTH)
      print new; print new > "/dev/stderr"; next
    }
    print "MUTATE-FAILED no int" > "/dev/stderr"; print; next
  }
  tok = TOK; want = 1
  if (match(tok, /#[0-9]+$/)) { want = substr(tok, RSTART + 1) + 0; tok = substr(tok, 1, RSTART - 1) }
  at = find(m, tok, want)
  if (at == 0) { print "MUTATE-FAILED token not found outside literals" > "/dev/stderr"; print; next }
  new = substr($0, 1, at - 1) to[tok] substr($0, at + length(tok))
  print new; print new > "/dev/stderr"; next
}
{ print }
