# Apply one mutation.  argv: OP, TOKEN, LINENO ; stdin: the whole file.
# Prints the file with that line mutated, and the mutated line to stderr.
# TOKEN `tok#k` mutates the k-th qualifying occurrence on the line, as
# `sites.awk` numbers them; a bare `tok` is the first.
#
#     awk -v OP=.. -v TOK=.. -v LN=.. -f mutation/mask.awk -f mutation/mutate.awk <file>
#
# **Where the token is, and whether it qualifies, is `mask.awk`'s** -- the
# definition `sites.awk` counts with, so every site it names is one this
# can apply (lane-mutmask). The mask is LENGTH-PRESERVING, so a column in
# it is a column in the raw line and the edit can never land inside a
# literal -- which matters because an edit inside a literal always
# compiles, and would bias a stillborn rate downward. Every line up to
# LN goes through the mask, because a string or heredoc opened above it
# decides what is code on it.
BEGIN { split("<=:<,>=:>,<:<=,>:>=,==:!=,!=:==,&&:||,||:&&,if:unless,unless:if,true:false,false:true", pairs, ",")
        for (k in pairs) { split(pairs[k], kv, ":"); to[kv[1]] = kv[2] }
        mk_reset() }
NR < LN { mk_line($0); print; next }
NR == LN {
  m = mk_line($0)
  if (OP == "EARLY_EXIT") { print "" > "/dev/stderr"; next }           # delete the guard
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
  at = mk_find(m, $0, tok, want)
  if (at == 0) { print "MUTATE-FAILED token not found outside literals" > "/dev/stderr"; print; next }
  new = substr($0, 1, at - 1) to[tok] substr($0, at + length(tok))
  print new; print new > "/dev/stderr"; next
}
{ print }
