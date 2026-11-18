#!/usr/bin/env perl
# perf/mcp-latency.pl -- plan 1509 slice 0: how long an agent waits on
# burl-mcp. Times a server's start and each tool call, request written to
# response read, on a notebook it is handed. Prints one TSV line per
# sample:
#
#     <measure>\t<run>\t<ms>
#
#   mcp-latency.pl BURL_MCP NOTEBOOK SMALL_NOTE LARGE_NOTE GREP_WORD N
#
# NOTEBOOK is opened read-write and written to (a scratch note is made
# and edited), so it must be a copy. The caller is expected to have set
# HOME, XDG_RUNTIME_DIR and BURL_TRACE for isolation (perf/run.sh does):
# question_ask announces on a session socket, and a live one must not be
# reachable from a measurement.
#
# Measures (each N times):
#   start.cold      spawn to `initialize`'s answer, with the notebook's
#                   pages dropped from the page cache first (dd
#                   iflag=nocache count=0, which needs no root). The
#                   cache drop is checked, not assumed: `start.cold.cached_kib`
#                   is how much of the file was still cached just before
#                   the spawn, from fincore.
#   start.warm      the same with the file left cached
#   tools_list      `tools/list` on a server that has just answered initialize
#   read.small / read.large   burl_note_read of a short and a long note
#   grep.large      burl_note_grep of GREP_WORD in the long note
#   search          burl_search for GREP_WORD across the notebook
#   tree            burl_tree to depth 2
#   write.set_line  burl_note_set_line on a scratch note's line
#   write.insert    burl_note_insert_lines of one line into it
#   write.append    burl_note_append of one line
#   question.ask    burl_question_ask into the scratch note
#   question.answers burl_question_answers of it
#
# The order of the per-call measures is rotated each round so a measure
# is not always the one after a write (a write leaves the next read a
# fresh WAL frame to read through).
use strict;
use warnings;
use IPC::Open2;
use JSON::PP;
use Time::HiRes qw(time);

# --pickup: the agent's half of perf/pickup.sh. One server makes N small
# writes GAP_MS apart into a scratch note, and prints each write's
# answer time on the wall clock as `pickup.write\t<run>\t<epoch ms>`,
# for the rig to match against the app's frames. Nothing is timed here.
my $pickup = @ARGV && $ARGV[0] eq '--pickup' ? shift @ARGV : undef;
if (defined $pickup) {
  my ($mcp_, $notebook_, $n_, $gap) = @ARGV;
  die "usage: mcp-latency.pl --pickup BURL_MCP NOTEBOOK N GAP_MS\n"
    unless defined $gap && $n_ =~ /^\d+$/ && $gap =~ /^\d+$/;
  @ARGV = ($mcp_, $notebook_, 0, 0, "", $n_);
  $pickup = $gap;
}
my ($mcp, $notebook, $small, $large, $word, $n) = @ARGV;
# JSON::PP encodes a scalar read from argv as a string; the ids are integers.
$small += 0; $large += 0;
die "usage: mcp-latency.pl BURL_MCP NOTEBOOK SMALL_NOTE LARGE_NOTE GREP_WORD N\n"
  unless defined $n && $n =~ /^\d+$/ && $n > 0;
die "not executable: $mcp\n" unless -x $mcp;
die "no notebook: $notebook\n" unless -f $notebook;

my $json = JSON::PP->new->canonical;
my $id = 0;

sub emit { printf "%s\t%d\t%.3f\n", @_ }

sub spawn {
  my ($out, $in);
  my $pid = open2($out, $in, $mcp, $notebook);
  return { pid => $pid, out => $out, in => $in };
}

# One request, timed from the write to the response with its id. Lines
# that are not that response (notifications, log lines on stdout) are
# skipped. Dies on an error response or a tool result marked isError,
# so a measure of a refusal cannot pass for a measure of the call.
sub call {
  my ($s, $method, $params) = @_;
  my $want = ++$id;
  my $line = $json->encode({ jsonrpc => "2.0", id => $want, method => $method,
                             params => $params // {} });
  my $fh = $s->{in};
  my $t0 = time;
  print $fh "$line\n";
  $fh->flush;
  my $out = $s->{out};
  while (my $resp = <$out>) {
    my $msg = eval { $json->decode($resp) } or next;
    next unless defined $msg->{id} && $msg->{id} == $want;
    my $ms = (time - $t0) * 1000;
    die "$method: error: " . $json->encode($msg->{error}) . "\n" if $msg->{error};
    my $r = $msg->{result};
    if (ref $r eq 'HASH' && $r->{isError}) {
      die "$method: tool error: " . substr($json->encode($r), 0, 400) . "\n";
    }
    return ($ms, $r);
  }
  die "$method: server closed its output before answering\n";
}

sub tool {
  my ($s, $name, $args) = @_;
  my ($ms, $r) = call($s, "tools/call", { name => $name, arguments => $args });
  my $text = $r->{content}[0]{text} // '';
  my $data = eval { $json->decode($text) } // {};
  print STDERR "PERF_DEBUG $name: ", substr($text, 0, 300), "\n" if $ENV{PERF_DEBUG};
  return ($ms, $data);
}

sub initialize {
  my ($s) = @_;
  my ($ms) = call($s, "initialize", {
    protocolVersion => "2025-06-18", capabilities => {},
    clientInfo => { name => "burl-perf", version => "0" } });
  my $fh = $s->{in};
  print $fh $json->encode({ jsonrpc => "2.0", method => "notifications/initialized" }), "\n";
  $fh->flush;
  return $ms;
}

sub finish {
  my ($s) = @_;
  close $s->{in};
  waitpid $s->{pid}, 0;
  my $rc = $? >> 8;
  die "burl-mcp exited $rc\n" if $rc;
}

sub cached_kib {
  my $o = `fincore --bytes --noheadings --output RES -- '$notebook' 2>/dev/null`;
  return -1 unless defined $o && $o =~ /(\d+)/;
  return int($1 / 1024);
}

if (defined $pickup) {
  my $gap = $pickup;
  my $s = spawn();
  initialize($s);
  my (undef, $made) = tool($s, 'burl_note_create', {
    title => "perf pickup $$", body => "pickup 0\n" });
  my $note = $made->{id} or die "note_create gave no id\n";
  select(undef, undef, undef, $gap / 1000);
  for my $run (1 .. $n) {
    tool($s, 'burl_note_append', { id => $note, text => "pickup $run" });
    printf "pickup.write\t%d\t%.3f\n", $run, time * 1000;
    select(undef, undef, undef, $gap / 1000);
  }
  finish($s);
  exit 0;
}

# Starts: cold then warm, interleaved, so drift on a shared machine
# lands on both.
for my $run (1 .. $n) {
  # Flushed first: dd iflag=nocache drops only clean pages, and a server
  # that just opened the copy (and migrated it) leaves dirty ones (perf/ui.sh).
  system('sync', $notebook) == 0 or die "sync failed\n";
  system('dd', "if=$notebook", 'iflag=nocache', 'count=0', 'status=none') == 0
    or die "dd could not drop the notebook's pages\n";
  emit('start.cold.cached_kib', $run, cached_kib());
  my $s = spawn();
  emit('start.cold', $run, initialize($s));
  finish($s);

  emit("start.warm.cached_kib", $run, cached_kib());
  $s = spawn();
  emit('start.warm', $run, initialize($s));
  my ($ms) = call($s, "tools/list");
  emit('tools_list', $run, $ms);
  finish($s);
}

# Note ids 0 and 0: starts only (perf/run.sh's cold-start form).
exit 0 if $small == 0 && $large == 0;

# Per-call latency, one long-lived server, as an agent session has.
my $s = spawn();
initialize($s);
my (undef, $made) = tool($s, 'burl_note_create', {
  title => "perf scratch $$", body => "line one\nline two\nline three\n" });
my $scratch = $made->{id} or die "note_create gave no id\n";

sub line_ids {
  my (undef, $r) = tool($s, 'burl_note_read', { id => $scratch });
  return ($r->{hash}, @{ $r->{blocks} });
}

my %op = (
  'read.small' => sub { (tool($s, 'burl_note_read', { id => $small }))[0] },
  'read.large' => sub { (tool($s, 'burl_note_read', { id => $large }))[0] },
  'grep.large' => sub { (tool($s, 'burl_note_grep', { id => $large, pattern => $word }))[0] },
  'search'     => sub { (tool($s, 'burl_search', { query => $word }))[0] },
  'tree'       => sub { (tool($s, 'burl_tree', { depth => 2 }))[0] },
  'write.set_line' => sub {
    my ($base, @ids) = line_ids();
    (tool($s, 'burl_note_set_line', { id => $scratch, base => $base, stable_id => $ids[0], text => "line one " . rand() }))[0];
  },
  'write.insert' => sub {
    my ($base, @ids) = line_ids();
    (tool($s, 'burl_note_insert_lines', { id => $scratch, base => $base, after => $ids[0], lines => ["inserted " . rand()] }))[0];
  },
  'write.append' => sub { (tool($s, 'burl_note_append', { id => $scratch, text => "appended " . rand() }))[0] },
  'question.ask' => sub {
    (tool($s, 'burl_question_ask', { note_id => $scratch, title => "perf question " . rand(),
                                     kind => 'single', options => ['yes', 'no'] }))[0];
  },
  'question.answers' => sub { (tool($s, 'burl_question_answers', { note_id => $scratch }))[0] },
);
my @names = sort keys %op;
for my $run (1 .. $n) {
  my @order = (@names[($run % @names) .. $#names], @names[0 .. ($run % @names) - 1]);
  emit($_, $run, $op{$_}->()) for @order;
}
finish($s);
