#!/usr/bin/env perl
# diff.pl KEYS < SVGS: the SVGs blocks.pl's blocks drew, back to back. For
# each key: every coordinate that moved (GEOMETRY), else each paint that
# changed, grouped by the baseline shape's own paint, else (no change).
use strict; use warnings;
my @keys = grep { /\S/ } map { chomp; s/\t/ /r } do { open my $k, '<', $ARGV[0] or die; <$k> };
my $all = do { local $/; <STDIN> };
my @svgs = $all =~ /(<svg.*?<\/svg>)/gs;
die "got ".scalar(@svgs)." svgs for ".(1+@keys)." blocks\n" unless @svgs == 1 + @keys;
my %GEO = map { $_ => 1 } qw(x y x1 x2 y1 y2 width height points d cx cy textLength font-size viewBox);
sub els { my $s = shift; my @e;
  while ($s =~ /<(\w+)((?:\s+[\w:-]+="[^"]*")*)\s*\/?>/g) { my ($t, $a) = ($1, $2); next if $t =~ /^(svg|defs|g|title)$/;
    my %a = $a =~ /([\w:-]+)="([^"]*)"/g;
    if (my $st = delete $a{style}) { for (split /;/, $st) { my ($k, $v) = split /:/, $_, 2; $a{"s.$k"} = $v if defined $v } }
    push @e, [$t, \%a]; }
  return \@e; }
sub sig { my ($t, $a) = @_; join(" ", $t, map { "$_=$a->{$_}" } grep { exists $a->{$_} } qw(fill s.stroke s.stroke-width s.stroke-dasharray rx font-weight)) }
sub svgsize { $_[0] =~ /width="(\d+)px".*?height="(\d+)px"/s ? "$1x$2" : "?" }
my $base = els($svgs[0]); my $bsize = svgsize($svgs[0]);
for my $i (0..$#keys) {
  my $e = els($svgs[$i+1]); my $sz = svgsize($svgs[$i+1]);
  my (%paint, @geo);
  push @geo, "canvas $bsize -> $sz" if $sz ne $bsize;
  if (@$e != @$base) { push @geo, "element count ".scalar(@$base)." -> ".scalar(@$e) }
  else { for my $j (0..$#$e) { my ($t0, $a0) = @{$base->[$j]}; my ($t1, $a1) = @{$e->[$j]};
      if ($t0 ne $t1) { push @geo, "#$j $t0 -> $t1"; next }
      my %k = map { $_ => 1 } keys %$a0, keys %$a1;
      for my $k (sort keys %k) { my ($v0, $v1) = ($a0->{$k} // '-', $a1->{$k} // '-'); next if $v0 eq $v1;
        if ($GEO{$k}) { push @geo, "#$j $t0 $k $v0 -> $v1" } else { $paint{sig($t0, $a0) . " :: $k $v0 -> $v1"}++ } } } }
  print "== $keys[$i]\n";
  print "  GEOMETRY: $_\n" for @geo[0..($#geo < 5 ? $#geo : 5)];
  print "  ($_ x$paint{$_})\n" for sort keys %paint;
  print "  (no change)\n" unless @geo || %paint;
}
