#!/usr/bin/env perl
# The oracle side of creole-diff (see run.sh beside this file): reads one
# svg on stdin and prints the autonumber's drawn text.
#
# The diagram is `participant A`, `participant B`, `A -> B : MSG` under
# `!pragma teoz true`, so every `<text>` is a head or footbox name (`A`,
# `B`), the label `MSG`, or a piece of the number. Heads are dropped by
# value, not position (their order differs between engines). The pieces
# left are joined in document order: a style change splits the number into
# several elements. Entities are decoded, `&#160;` (a styled space) as a
# space. Escaping matches burl.cr: `\\`, `\t`, `\n`.
#
# LEADING SPACES. A whitespace-only run is not a `<text>` at all: the
# oracle draws it as the next element's x shifted by the space's width.
# In this diagram the number starts at x=28.473, and each leading space
# moves its first piece right by 3.38 (13px sans-serif): measured over the
# shipped patterns, ` =0` at 31.853 and `  ==0` at 35.233 against `<b>=0`
# at 28.473. So the leading spaces are recovered from that offset. An
# offset that is not a whole number of spaces is printed as `?x=<x>`
# before the text, so it cannot pass as a match.
#
# Except after an icon: an `<&icon>` draws as a `<path>` just before the
# number and offsets it by the icon's width (`<&star>`: 10.6667), and
# `Number#text` drops icons by design (06, T47). When a `<path>` comes
# right before the first piece, the offset is the icon's and no spaces are
# read from it. A trailing space leaves no trace at all, and run.sh
# compares with trailing spaces stripped.
use strict;
use warnings;
binmode(STDIN, ":encoding(UTF-8)");
binmode(STDOUT, ":encoding(UTF-8)");

my $NUMBER_X = 28.473;
my $SPACE_W  = 3.38;

local $/;
my $svg = <STDIN>;
my @pieces;
my $first_x;
my $after_icon = 0;
my $prev = '';
while ($svg =~ /<(path)\b[^>]*>|<text\b([^>]*)>([^<]*)<\/text>/g) {
  if (defined $1) { $prev = 'path'; next }
  my ($attrs, $t) = ($2, $3);
  my $was = $prev;
  $prev = 'text';
  $t =~ s/&#160;/ /g;
  $t =~ s/&#(\d+);/chr($1)/ge;
  $t =~ s/&lt;/</g;
  $t =~ s/&gt;/>/g;
  $t =~ s/&quot;/"/g;
  $t =~ s/&apos;/'/g;
  $t =~ s/&amp;/&/g;
  next if $t eq 'A' || $t eq 'B' || $t eq 'MSG';
  if (!defined $first_x && $attrs =~ /\bx="([\d.]+)"/) {
    $first_x = $1;
    $after_icon = ($was eq 'path');
  }
  push @pieces, $t;
}
my $text = join('', @pieces);
if (defined $first_x && !$after_icon) {
  my $n = ($first_x - $NUMBER_X) / $SPACE_W;
  my $whole = sprintf("%.0f", $n);
  if (abs($n - $whole) > 0.01 || $whole < 0) {
    $text = "?x=$first_x " . $text;
  } else {
    $text = (' ' x $whole) . $text;
  }
}
$text =~ s/\\/\\\\/g;
$text =~ s/\t/\\t/g;
$text =~ s/\n/\\n/g;
print $text;
