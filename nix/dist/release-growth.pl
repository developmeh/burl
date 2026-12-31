#!/usr/bin/env perl
# What grew between two releases (plan 3239, GROWTH-COUNT).
#
#   release-growth.pl [REPO [OLD [NEW]]]
#
# NEW is HEAD, and OLD the newest v* tag before it. Both are read out of git,
# so the working tree is not looked at and nothing is written.
#
# The counts are of the text, not of a parse. Calls are matched by name, so
# the ones that follow calls are upper limits.
use strict;
use warnings;
use IPC::Open2;

my ($repo, $old, $new) = @ARGV;
$repo //= '.';
$new  //= 'HEAD';

sub git {
    my @cmd = ('git', '-C', $repo, @_);
    open my $h, '-|', @cmd or die "release-growth: cannot run git: $!\n";
    my @out = <$h>;
    close $h or die "release-growth: `@cmd` failed\n";
    chomp @out;
    return @out;
}

unless (defined $old && length $old) {
    # --exclude: a NEW that is itself tagged compares with the tag before it.
    my @at = git('tag', '--points-at', $new, '-l', 'v*');
    ($old) = git('describe', '--tags', '--abbrev=0', '--match', 'v*', (map {('--exclude', $_)} @at), $new);
}

# The product's Crystal sources. muta-cr and codeql-cr are tools about burl.
my @core = qw(backend todotxt plantuml burl-md burl-mount burl-recipe burl-otel raylib-widgets raylib-compose);
my %area = (ui => 'window', map { $_ => 'core' } @core);

sub sources {
    my ($rev) = @_;
    my @paths = grep { m{^([^/]+)/src/.*\.cr$} && $area{$1} }
        git('ls-tree', '-r', '--name-only', $rev);
    my $pid = open2(my $from, my $to, 'git', '-C', $repo, 'cat-file', '--batch');
    my @files;
    for my $path (@paths) {
        # One request, one answer, so neither pipe can fill.
        print {$to} "$rev:$path\n";
        $to->flush;
        my $head = <$from> // die "release-growth: git cat-file stopped at $path\n";
        my ($size) = $head =~ /^\S+ blob (\d+)$/ or die "release-growth: no blob for $rev:$path\n";
        my $text = '';
        while (length($text) < $size + 1) {
            read($from, $text, $size + 1 - length($text), length($text))
                or die "release-growth: short read of $path\n";
        }
        push @files, [$path, substr($text, 0, $size)];
    }
    close $to;
    waitpid $pid, 0;
    return @files;
}

# A line without its strings and comment, so words inside them do not count.
sub code_of {
    my ($line) = @_;
    $line =~ s/'(?:\\.|[^'\\])'/' '/g;
    $line =~ s/"(?:[^"\\]|\\.)*"/""/g;
    $line =~ s/#.*//;
    return $line;
}

my $DEF = qr/^(\s*)(?:(?:private|protected)\s+)?def\s+(?:self\.)?([A-Za-z_]\w*[?!=]?|\[\]=?|<=>|==|[-+*\/<>]{1,2}=?)/;

# A string literal, its interpolations and the strings inside them included.
my $STRING = qr/"(?:\\.|\#(\{(?:[^{}"]|"(?:\\.|[^"\\])*"|(?-1))*\})|[^"\\\#]|\#(?!\{))*"/;

# A function's body with parameter *name* written as *to*. In a string only
# what is interpolated is code: "a box's color" keeps its word.
sub renamed {
    my ($body, $name, $to) = @_;
    my $word = qr/(?<![\w.\@])\Q$name\E(?![\w:])/;
    $body =~ s{($STRING|'(?:\\.|[^'\\])')|$word}{
        my $literal = $1;
        defined $literal
            ? $literal =~ s/(\#(\{(?:[^{}]|(?-1))*\}))/$1 =~ s{$word}{$to}gr/ger
            : $to
    }ge;
    return $body;
}

sub measure {
    my ($rev) = @_;
    my %n = map { $_ => 0 } qw(window_lines core_lines window_rescue core_rescue window_any core_any
        window_db core_db methods state);
    my (%writes, %calls, %state, %bodies);

    for my $file (sources($rev)) {
        my ($path, $text) = @$file;
        my ($top) = $path =~ m{^([^/]+)/};
        my $area = $area{$top};
        my $app_indent;    # of the `class App` this line is inside
        my @def;           # [indent, name, params, body lines, in App]

        for my $line (split /\n/, $text) {
            # A heredoc's `#{...}` line is part of its function, not a comment.
            if (@def && $line =~ /^\s*#\{/) {
                push @{$def[3]}, $line =~ s/^\s+|\s+$//gr;
                next;
            }
            next if $line =~ /^\s*(#|$)/;
            my $code = code_of($line);
            next unless $code =~ /\S/;
            $n{"${area}_lines"}++;

            if ($code =~ /(?<![\w.:\@])rescue(?![\w?!:])/) {
                $n{"${area}_rescue"}++;
                # No type, `Exception`, or the modifier form.
                $n{"${area}_any"}++
                    if $code =~ /^\s*rescue(?:\s+[a-z_]\w*)?\s*(?:;|$)/
                    || $code =~ /^\s*rescue\s+(?:[a-z_]\w*\s*:\s*)?(?:::)?Exception\b/
                    || $code =~ /[^\s;]\s+rescue\b/;
                $n{"${area}_db"}++ if $code =~ /^\s*rescue\b.*\b(?:DB::Error|SQLite3::Exception)\b/;
            }

            if ($top eq 'ui') {
                if ($code =~ /^(\s*)(?:(?:private|abstract)\s+)?class\s+App\s*(?:<.*)?$/) {
                    $app_indent = length $1;
                }
                elsif (defined $app_indent && $code =~ /^(\s*)end\b/ && length($1) == $app_indent) {
                    undef $app_indent;
                }
            }
            my $in_app = defined $app_indent;
            if ($in_app) {
                $state{$1} = 1 while $code =~ /(?<![\@\w])\@([a-z_]\w*)/g;
                $state{$1} = 1 if $code =~ /^\s*(?:(?:private|protected)\s+)?(?:getter|setter|property)[?!]?\s+([a-z_]\w*)/;
            }

            if (@def && $code =~ /^(\s*)end\b/ && length($1) == $def[0]) {
                my (undef, undef, $params, $body) = @def;
                my $same = join "\n", @$body;
                my $i = 0;
                for my $p (@$params) { $i++; $same = renamed($same, $p, "\$$i"); }
                # Under four lines two functions are alike by chance.
                push @{$bodies{$same}}, "$def[1] in $path" if @$body >= 4;
                @def = ();
                next;
            }

            if (!@def && $code =~ $DEF) {
                my ($indent, $name) = (length $1, $2);
                my $rest = substr($code, $+[0]);
                my $method_of_app = $in_app && $indent == $app_indent + 2;
                if ($method_of_app) {
                    $n{methods}++;
                    $writes{$name} //= {};
                    $calls{$name} //= {};
                }
                my @params;
                if ($rest =~ /^\s*\((.*)\)/) {
                    @params = $1 =~ /(?:^|,)\s*(?:[*&]{0,2})(?:[a-z_]\w*\s+)?\@?([a-z_]\w*)/g;
                }
                if ($code =~ /;\s*end\s*$/ || $code =~ /\babstract\s+def\b/) {
                    scan($method_of_app ? $name : undef, $rest, \%writes, \%calls);
                    next;
                }
                @def = ($indent, $name, \@params, [], $method_of_app);
                scan($name, $rest =~ s/^\s*\(.*\)//r, \%writes, \%calls) if $method_of_app;
                next;
            }

            if (@def) {
                (my $flat = $line) =~ s/^\s+|\s+$//g;
                $flat =~ s/\s+/ /g;
                push @{$def[3]}, $flat;
                scan($def[1], $code, \%writes, \%calls) if $def[4];
            }
        }
    }

    $n{state} = keys %state;
    my $reach = reach(\%writes, \%calls);
    $n{wide} = grep { $_ >= 50 } values %$reach;
    my %copies;
    my $extra = 0;
    for my $same (keys %bodies) {
        my @at = @{$bodies{$same}};
        next unless @at > 1;
        $extra += @at;
        $copies{$same} = [sort @at];
    }
    $n{copies} = $extra;
    return { n => \%n, reach => $reach, copies => \%copies };
}

# What one line of method *name* writes and calls.
sub scan {
    my ($name, $code, $writes, $calls) = @_;
    return unless defined $name;
    $writes->{$name}{$1} = 1
        while $code =~ /(?<![\@\w])\@([a-z_]\w*)\s*(?:\|\|=|&&=|[-+*\/|&]?=)(?![=~>])/g;
    $writes->{$name}{$1} = 1
        while $code =~ /(?<![\@\w])\@([a-z_]\w*)(?:\.clear\b|\.delete\b|\.concat\b| <<|\[[^\]]*\] *=(?![=~]))/g;
    $calls->{$name}{$1} = 1 while $code =~ /(?<![\w.\@:])([a-z_]\w*[?!]?)/g;
}

# How many pieces of state each method can write, through every call. Methods
# that call each other are one group (Tarjan), and a group's set is its own
# writes and those of the groups it calls, kept as a bit string.
sub reach {
    my ($writes, $calls) = @_;
    my %bit;
    my $bits = 0;
    my %next;
    for my $m (keys %$writes) {
        $next{$m} = [grep { $_ ne $m && exists $writes->{$_} } keys %{$calls->{$m}}];
    }
    my (%index, %low, %on, @stack, %set, %size);
    my $at = 0;
    for my $root (sort keys %$writes) {
        next if exists $index{$root};
        my @walk = ([$root, 0]);
        $index{$root} = $low{$root} = $at++;
        push @stack, $root;
        $on{$root} = 1;
        while (@walk) {
            my ($m, $i) = @{$walk[-1]};
            if ($i < @{$next{$m}}) {
                $walk[-1][1]++;
                my $to = $next{$m}[$i];
                if (!exists $index{$to}) {
                    $index{$to} = $low{$to} = $at++;
                    push @stack, $to;
                    $on{$to} = 1;
                    push @walk, [$to, 0];
                }
                elsif ($on{$to}) {
                    $low{$m} = $index{$to} if $index{$to} < $low{$m};
                }
                next;
            }
            pop @walk;
            if (@walk) {
                my $up = $walk[-1][0];
                $low{$up} = $low{$m} if $low{$m} < $low{$up};
            }
            next unless $low{$m} == $index{$m};
            my @group;
            while (1) {
                my $x = pop @stack;
                delete $on{$x};
                push @group, $x;
                last if $x eq $m;
            }
            my $all = '';
            for my $x (@group) {
                for my $w (keys %{$writes->{$x}}) {
                    vec($all, $bit{$w} //= $bits++, 1) = 1;
                }
                $all |= $set{$_} // '' for @{$next{$x}};
            }
            my $count = unpack('%32b*', $all);
            @set{@group} = ($all) x @group;
            @size{@group} = ($count) x @group;
        }
    }
    return \%size;
}


my ($was, $is) = (measure($old), measure($new));

sub grew { my ($from, $to) = @_; return $from ? ($to - $from) / $from : ($to ? 1 : 0) }

print "What grew, $old to $new\n\n";
printf "  %-52s %9s %9s %8s\n", '', $old, $new, 'change';
my %code_grew = (
    window => grew($was->{n}{window_lines}, $is->{n}{window_lines}),
    core => grew($was->{n}{core_lines}, $is->{n}{core_lines}),
);
for my $row (
    ['lines of code, window (no comments or blank lines)', 'window_lines'],
    ['lines of code, core', 'core_lines'],
    ['rescue lines, window', 'window_rescue', 'window'],
    ['rescue lines, core', 'core_rescue', 'core'],
    ['places that catch any error, window', 'window_any', 'window'],
    ['places that catch any error, core', 'core_any', 'core'],
    ['places that catch any database error, window', 'window_db', 'window'],
    ['places that catch any database error, core', 'core_db', 'core'],
    ["App's methods", 'methods', 'window'],
    ["App's pieces of state", 'state', 'window'],
    ['methods that reach 50 or more pieces (upper limit)', 'wide', 'window'],
    ['functions with an exact twin (4 lines or more)', 'copies'],
) {
    my ($label, $key, $of) = @$row;
    my ($x, $y) = ($was->{n}{$key}, $is->{n}{$key});
    my $faster = $of && $y > $x && grew($x, $y) > $code_grew{$of} ? '  faster than the code' : '';
    printf "  %-52s %9d %9d %+8d%s\n", $label, $x, $y, $y - $x, $faster;
}
print "\n  \"faster than the code\": the count grew by a larger share than the lines of code on its side, window or core.\n";

my $now = $is->{reach};
my @top = sort { $now->{$b} <=> $now->{$a} || $a cmp $b } keys %$now;
splice @top, 10 if @top > 10;
if (@top) {
    print "\nThe ten functions of App that reach the most state (upper limit: calls are matched by name)\n";
    printf "  %-52s %9s %9s\n", $_, $was->{reach}{$_} // '-', $now->{$_} for @top;
}

my @added = grep { !$was->{copies}{$_} } keys %{$is->{copies}};
if (@added) {
    print "\nNew exact copies\n";
    my @lines = sort map { join ', ', @{$is->{copies}{$_}} } @added;
    splice @lines, 10 if @lines > 10;
    print "  $_\n" for @lines;
}
