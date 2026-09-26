# README step line -> extended regex, applied by check.sh. Order matters.
#
# 1. `... is solid | dotted` and `... points right | left | both ways`:
#    the alternatives run from the word before the first ` | ` to the
#    end of the line, and become one group. Bars INSIDE <...> are not
#    touched here; step 3 turns the whole placeholder into a wildcard.
#    The last alternative may carry a tail that is either its own
#    ("both ways") or shared by all ("destroys the target"); the tail
#    is made optional after any alternative so both readings match.
if (m{ \| }) {
  my ($prefix, @rest) = split(m{ \| }, $_);
  chomp $rest[-1];
  my ($head, $first) = $prefix =~ /^(.*?)(\S+)$/;
  my ($lastword, $tail) = $rest[-1] =~ /^(\S+)(.*)$/;
  $rest[-1] = $lastword;
  $_ = $head . "(" . join("|", $first, @rest) . ")" . ($tail ne "" ? "($tail)?" : "") . "\n";
}
# 2. escape every metacharacter except ( ) | ? which step 1 owns
s/([][\\.*^\$+{}\/])/\\$1/g;
# 3. <placeholder> matches any run, including an empty quoted one
s/<[^>]*>/.*/g;
# 4. a list written `<x>, <x>, ...` (now `.*, .*, \.\.\.`) is one item
#    followed by any number of `, item`
s/\.\*,\s*\.\*,\s*\\\.\\\.\\\./.*(, .*)*/g;
s/\\\.\\\.\\\./.*/g;
