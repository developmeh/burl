#!/usr/bin/env bash
# checks.burl-docs-markup (#186): no markup in the generated docs' comment
# text that the Markdown renderer did not make.
#
# nixpkgs' crystal is built without LibXML2, so `crystal docs` runs with
# sanitisation off and a doc comment's raw HTML goes into the page as HTML.
# The house style keeps HTML-looking text in backticks or indented code,
# where Markdown escapes it, but that is a habit, and on 2026-11-20 it had
# already slipped twice: `identity.json.unreadable-<UTC time>` and the
# context menu's `Format: <current> >` reached the pages as tags named
# `UTC` and `current`, which a browser hides, so the words vanished.
#
# So this reads every container a doc comment is rendered into -- a member's
# `div.doc`, the list's `div.summary`, a constant's `dd.entry-const-doc` --
# and refuses any tag or attribute the renderer does not emit, naming the
# page and the tag. The allowlist is what those containers held across all
# four shards' docs when this was written, and every entry is Markdown's
# own output or the anchor crystal docs puts on a heading. A `javascript:`
# href is refused whatever the tag.
#
# Usage: markup-check.sh DOCS_DIR
set -euo pipefail

dir=${1:?usage: markup-check.sh DOCS_DIR}

pages=$(find -L "$dir" -name '*.html' | wc -l)
[ "$pages" -gt 0 ] || { echo "markup-check: no .html under $dir -- nothing was read"; exit 1; }

find -L "$dir" -name '*.html' -print0 | xargs -0 perl -0777 -e '
  my %tag = map { $_ => 1 } qw(p code a em strong span svg use h1 h2 h3 h4 h5 h6
                               li ul ol pre blockquote hr div);
  my %attr = map { $_ => 1 } qw(a.href a.id a.class span.class svg.class
                                svg.aria-hidden use.href code.class div.class);
  my ($containers, $bad) = (0, 0);
  for my $file (@ARGV) {
    local $/; open(my $fh, "<", $file) or die "$file: $!"; my $html = <$fh>; close $fh;
    while ($html =~ m{<(div class="doc"|div class="summary"|dd class="entry-const-doc")>(.*?)</(?:div|dd)>}sg) {
      $containers++;
      my $body = $2;
      while ($body =~ m{<([a-zA-Z][a-zA-Z0-9]*)([^>]*)>}g) {
        my ($t, $a) = ($1, $2);
        unless ($tag{$t}) { print "$file: <$t> in doc text\n"; $bad++; next; }
        while ($a =~ m{\s([a-zA-Z-]+)=("[^"]*"|\x27[^\x27]*\x27|\S+)}g) {
          my ($n, $v) = ($1, $2);
          unless ($attr{"$t.$n"}) { print "$file: <$t $n=...> in doc text\n"; $bad++; }
          if ($v =~ /^["\x27]?\s*javascript:/i) { print "$file: <$t $n=$v> in doc text\n"; $bad++; }
        }
      }
    }
  }
  print "markup-check: $containers doc container(s) read, $bad finding(s)\n";
  exit($containers == 0 ? 1 : ($bad ? 1 : 0));
' || {
  echo "markup-check: refusing -- raw markup in a doc comment reaches the page. Put it in backticks or an indented code block (#186)."
  exit 1
}
