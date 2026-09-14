# Failing example identities out of crystal spec's --junit_output XML.
#
# **Whole-file record, not line-at-a-time.** Crystal writes
# `<testcase …>` and its `<failure …/>` on SEPARATE lines, so a
# line-oriented scan finds the testcase and never the failure --
# measured: a ui baseline holding exactly one real failure
# (`help_text_spec.cr:23`) parsed as ZERO. That is the flattering
# direction: a baseline missing its own known failure makes that same
# failure look NEW under every mutant, so every ui mutant reads as
# KILLED. It is ADR-0043's count-oracle warning arriving through a
# parser instead of through a count.
#
# Emits one line per non-passing testcase:  KIND<TAB>classname.name
# where KIND is `failure` (an assertion) or `error` (an exception).
#
# The two are kept apart because a mutant killed ONLY by `error` died of
# a crash, not of an assertion -- every example downstream of a raising
# `before_each` then appears in its killing set having asserted nothing.
# A killing set that does not separate them reads as evidence about the
# suite and is partly evidence about one `before_each`.
BEGIN { RS = "\034" }   # no such byte in the XML, so one record = one file
{
  line = $0
  while (match(line, /<testcase[^>]*/)) {
    tc = substr(line, RSTART, RLENGTH)
    rest = substr(line, RSTART + RLENGTH)
    cn = ""; nm = ""
    if (match(tc, /classname="[^"]*"/)) { cn = substr(tc, RSTART + 11, RLENGTH - 12) }
    if (match(tc, /[ \t]name="[^"]*"/))  { nm = substr(tc, RSTART + 7,  RLENGTH - 8) }
    # self-closing testcase => passed; otherwise look at what follows
    if (tc !~ /\/$/) {
      kind = ""
      if (match(rest, /^[^<]*<failure/)) kind = "failure"
      else if (match(rest, /^[^<]*<error/)) kind = "error"
      if (kind != "") print kind "\t" cn "." nm
    }
    line = rest
  }
}
