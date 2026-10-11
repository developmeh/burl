#!/usr/bin/env perl
# blocks.pl KEYS VALUE BODY: one @startuml block per line of KEYS, each
# setting that skinparam (to the line's second tab field, else VALUE) on
# BODY under teoz; block 0 is BODY alone, the baseline diff.pl compares to.
my ($keys, $val, $body) = @ARGV;
open my $b, '<', $body or die; my $B = do { local $/; <$b> };
open my $k, '<', $keys or die; my @k = grep { /\S/ } map { chomp; $_ } <$k>;
print "\@startuml\n!pragma teoz true\n$B\@enduml\n";
for (@k) { my $v = /\t/ ? (split /\t/)[1] : $val; my $kk = (split /\t/)[0];
  my $line = $kk =~ /^[!<]/ ? $kk : "skinparam $kk $v";
  print "\@startuml\n!pragma teoz true\n$line\n$B\@enduml\n"; }
