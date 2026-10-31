#!/usr/bin/env bash
# Parse the repo's own PlantUML diagrams and refuse if any line of any
# of them is one this shard will not draw.
#
# These are not fixtures. `docs/design/sequences/*.puml` are four
# diagrams somebody wrote to explain ADR-0035 and ADR-0036, with boxes,
# coloured arrows, coloured notes, multi-line notes, dividers and
# skinparams in them because the explanation needed those -- not because
# a parser needed testing. That is the whole value: a corpus written
# with no thought for this shard cannot have been fitted to it.
#
# The corpus lives outside the shard, so it is passed in rather than
# reached for. `plantumlChecks.plantuml-corpus` hands over a store path; by hand
# the default is the tree in this checkout.
set -uo pipefail
cd "$(dirname "$0")"

corpus="${1:-../docs/design/sequences}"
[ -d "$corpus" ] || { echo "corpus: $corpus is not a directory" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"; rm -f ./corpus_check_generated.cr' EXIT

cat > ./corpus_check_generated.cr <<'CR'
require "./src/plantuml"

files = Dir.glob(File.join(ARGV[0], "*.puml")).sort
if files.empty?
  STDERR.puts "corpus: no .puml files in #{ARGV[0]}"
  exit 1
end

failures = 0
files.each do |path|
  d = PlantUML.parse(File.read(path))
  name = File.basename(path)

  unless d.complete?
    STDERR.puts "corpus: #{name} never closed its @startuml"
    failures += 1
  end
  if d.participants.empty? || d.messages.empty?
    STDERR.puts "corpus: #{name} parsed to no participants or no messages, " \
                "which means the parser read it as prose"
    failures += 1
  end
  d.unsupported.each do |u|
    STDERR.puts "corpus: #{name}:#{u.line_number}: #{u.message}"
    STDERR.puts "    #{u.source.strip}"
    failures += 1
  end

  puts "corpus: #{name} -- #{d.participants.size} participant(s), " \
       "#{d.messages.size} message(s), #{d.notes.size} note(s), " \
       "#{d.elements.size} element(s)"
end

puts "corpus: #{files.size} diagram(s) checked"
exit(failures > 0 ? 1 : 0)
CR

# Exit code and output read off a file, never a pipe -- #233.
log="$work/run.log"
crystal run --no-color ./corpus_check_generated.cr -- "$corpus" > "$log"
status=$?
cat "$log"

# A population guard, in the shape #290 gave the doc-examples one: the
# number of diagrams reported has to match the number on disk, so a
# glob that silently stops matching is a failure rather than a green run
# over nothing.
on_disk=$(find "$corpus" -maxdepth 1 -name '*.puml' | wc -l)
checked=$(grep -oE '^corpus: [0-9]+ diagram' "$log" | grep -oE '[0-9]+')

if [ -z "$checked" ]; then
  echo "corpus: could not read the checked count back from the run" >&2
  status=1
elif [ "$checked" -ne "$on_disk" ]; then
  echo "corpus: $checked of $on_disk .puml file(s) in $corpus were checked" >&2
  status=1
elif [ "$on_disk" -lt 4 ]; then
  echo "corpus: only $on_disk diagram(s) -- this check was written against" >&2
  echo "  four and a shrinking corpus is how it stops being one." >&2
  status=1
fi

exit "$status"
