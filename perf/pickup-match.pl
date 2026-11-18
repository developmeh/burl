#!/usr/bin/env perl
# perf/pickup-match.pl -- perf/ui.sh pickup's arithmetic.
#
#   pickup-match.pl WRITES.tsv FRAMES.tsv SPANS.json...
#
# WRITES: `pickup.write\t<run>\t<epoch ms>`, each the moment a burl-mcp
# append's answer was read. FRAMES: the app's frame log,
# `<frame>\t<epoch ms>\t<interval>\t<tid>`, one line at the top of each
# frame. SPANS: the OTLP/JSON bodies the collector kept, from both
# processes (burl-mcp and burl-ui trace to the same collector).
#
# ## Why the clock starts at the server's save, not at its answer
#
# Measured on the first run of this rig (2026-11-18): the app's
# `burl.ui.detect_external_change` span started about 100 ms BEFORE the
# driver read the append's answer. burl-mcp's `burl.db.save` takes
# 180-250 ms, the commit the app sees lands a few ms into it, and the
# answer is written only when the save returns. So the answer is late
# for the agent too, and measuring pickup from it gave negative numbers.
#
# The reference is therefore the start of the write's `burl.db.save`
# span: the last one from burl-mcp that started before the answer was
# read. The commit is inside it, so `pickup.detect` is an upper bound on
# commit-to-detect by however far into the save the commit lands.
#
# Per write it prints:
#   pickup.detect   save start -> the app's detect span starts
#   pickup.adopt    the detect span's own length (the reload)
#   pickup.frame    save start -> the first frame-log line that starts
#                   after the detect span ended. The loop (ui.cr) ticks the
#                   frame log at its top, runs `app.update` -- where the
#                   detect is -- then draws and presents. So the frame
#                   that detects is the frame that draws the change, and
#                   the next line's start is just after its present: this
#                   is to the change being on screen, not a frame late --
#                   but it is an UPPER bound: raylib waits out the frame
#                   rate inside EndDrawing, AFTER the swap (ui.cr, the
#                   WaitTime note), so this includes up to 1/fps of
#                   pacing wait after the pixels were up, and pickup runs
#                   at the app's own rates, idle included (burl-support).
#                   It also assumes the composite draws that frame rather
#                   than skipping it; a reload changes the scene.
#   pickup.adopted  save start -> the detect span's end: the reload is
#                   done and only the draw remains, so a LOWER bound on
#                   the change being visible. The truth is between this
#                   and pickup.frame; the frame log cannot say where the
#                   present fell inside the frame.
#   pickup.drawn    the detecting frame's start-to-start length (the next
#                   line's interval), pacing wait included
#   pickup.answer   save start -> the agent reads its answer
#
# A write with no save span, or no detect span after it before the next
# write's save, fails the run: missing from the numbers would read as a
# shorter list of fast pickups.
use strict;
use warnings;
use JSON::PP;

my ($writes, $frames, @spans) = @ARGV;
die "usage: pickup-match.pl WRITES FRAMES SPANS...\n" unless @spans;

my @w;
open my $wf, '<', $writes or die "$writes: $!\n";
while (<$wf>) { chomp; my (undef, $run, $ms) = split /\t/; push @w, [$run, $ms] }

my (@f, @fi);
open my $ff, '<', $frames or die "$frames: $!\n";
while (<$ff>) { my (undef, $ms, $iv) = split /\t/; push @f, $ms; push @fi, $iv }

my (@detect, @save);
for my $file (@spans) {
  local $/;
  open my $sf, '<', $file or die "$file: $!\n";
  my $doc = eval { decode_json(<$sf>) } or next;
  for my $rs (@{ $doc->{resourceSpans} // [] }) {
    my ($svc) = map { $_->{value}{stringValue} }
      grep { $_->{key} eq 'service.name' } @{ $rs->{resource}{attributes} // [] };
    $svc //= '';
    for my $ss (@{ $rs->{scopeSpans} // [] }) {
      for my $sp (@{ $ss->{spans} // [] }) {
        my $span = [$sp->{startTimeUnixNano} / 1e6, $sp->{endTimeUnixNano} / 1e6];
        push @detect, $span if $svc eq 'burl-ui' && $sp->{name} eq 'burl.ui.detect_external_change';
        push @save, $span if $svc eq 'burl-mcp' && $sp->{name} eq 'burl.db.save';
      }
    }
  }
}
@detect = sort { $a->[0] <=> $b->[0] } @detect;
@save = sort { $a->[0] <=> $b->[0] } @save;

my $bad = 0;
my $prev = 0;
my @starts;
for my $i (0 .. $#w) {
  my ($run, $t) = @{ $w[$i] };
  my ($s) = reverse grep { $_->[0] > $prev && $_->[0] < $t } @save;
  $prev = $t;
  unless ($s) { print STDERR "FAIL: write $run has no burl-mcp burl.db.save span\n"; $bad++; next }
  push @starts, [$run, $s->[0], $t, $s->[1]];
}
for my $i (0 .. $#starts) {
  my ($run, $s0, $t, $s1) = @{ $starts[$i] };
  my $limit = $i < $#starts ? $starts[$i + 1][1] : 9e15;
  my ($d) = grep { $_->[0] >= $s0 && $_->[0] < $limit } @detect;
  unless ($d) { print STDERR "FAIL: write $run has no detect_external_change span\n"; $bad++; next }
  # Each save commits TWICE, and the app detects both: once a few ms into
  # the save, and once within ~15 ms of its end, sometimes just before the
  # span closes (measured 2026-11-18, every one of 7 saves on the real
  # notebook). The first detect is taken as the write's. That the FIRST
  # commit is the one carrying the note is inferred from its timing, not
  # proved: proving it needs the span to carry data_version or the note
  # id, an app change left for a later slice (burl-support's S3). What is
  # checked: no more than those two detects from the save's start to 50 ms
  # past its end. A third means another commit landed in the window, and
  # the first detect could be of that commit, so the run fails.
  my $in = grep { $_->[0] >= $s0 && $_->[0] <= $s1 + 50 } @detect;
  if ($in > 2) { print STDERR "FAIL: write $run: $in detect spans around its save, where 2 are expected -- cannot tell which commit each saw\n"; $bad++; next }
  printf "pickup.detects\t%d\t%d\n", $run, $in;
  my ($fx) = grep { $f[$_] >= $d->[1] } 0 .. $#f;
  unless (defined $fx) { print STDERR "FAIL: write $run: no frame after its span\n"; $bad++; next }
  my $frame = $f[$fx];
  printf "pickup.detect\t%d\t%.3f\n", $run, $d->[0] - $s0;
  printf "pickup.adopt\t%d\t%.3f\n", $run, $d->[1] - $d->[0];
  printf "pickup.adopted\t%d\t%.3f\n", $run, $d->[1] - $s0;
  printf "pickup.frame\t%d\t%.3f\n", $run, $frame - $s0;
  printf "pickup.drawn\t%d\t%.3f\n", $run, $fi[$fx];
  printf "pickup.answer\t%d\t%.3f\n", $run, $t - $s0;
}
printf STDERR "pickup: %d write(s), %d save span(s), %d detect span(s)\n",
  scalar @w, scalar @save, scalar @detect;
exit($bad ? 1 : 0);
