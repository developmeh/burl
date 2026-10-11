# txt-diff census: what still keeps the recorded utxt pictures from being
# matched, construct by construct (plan 318, "Text-art backlog").
#
# HAND-RUN, NOT A NIX CHECK, and nothing a check reads. It runs no
# oracle: the recorded transcripts under formal-spec/ are the oracle, as
# in `spec/txt_transcripts_spec.cr`, whose verdicts are the ones that
# count. This only tallies, so a lane can see a construct's number move.
#
#   crystal run plantuml/tools/txt-diff/census.cr
#
# For every transcript claim with a source (a picture, a fragment or a
# prose row) it prints one line of totals:
#
#   claims=N green=G red=R pending=P no-source=S differs=D
#
# then one line per construct `Txt::Classic.blockers` names, with
# *alone* (the only blocker of a claim; drawing it would turn that claim
# green or red) and *among* (one of several). `green + red + pending`
# is every claim with a source that is not on the DIFFERS list.
require "../../spec/gherkin/shard_transcript"

alone = Hash(String, Int32).new(0)
among = Hash(String, Int32).new(0)
green = red = pending = nosrc = differs = 0
reds = [] of String

TxtTranscripts.pictures.each do |pic|
  name = "#{pic.file} T#{pic.label} #{pic.index} (line #{pic.line})"
  source = pic.source
  unless source
    nosrc += 1
    next
  end
  if TxtTranscripts.differs(pic.file, pic.label)
    differs += 1
    next
  end
  d = PlantUML.parse(source)
  blockers = PlantUML::Txt::Classic.blockers(d)
  pages = begin
    PlantUML::Txt.render(d)
  rescue e : PlantUML::Txt::NotDrawn
    pending += 1
    # A refusal raised at layout time names nothing `blockers` lists.
    blockers = [e.construct] if blockers.empty?
    blockers.each { |b| among[b] += 1 }
    alone[blockers.first] += 1 if blockers.size == 1
    next
  end
  if why = TxtTranscripts.compare(pic, pages.first)
    red += 1
    reds << "#{name}: #{why.lines.first? || why}"
  else
    green += 1
  end
end

claims = green + red + pending + nosrc + differs
puts "census: claims=#{claims} green=#{green} red=#{red} pending=#{pending} no-source=#{nosrc} differs=#{differs}"
among.keys.sort_by { |k| {-alone[k], -among[k], k} }.each do |k|
  printf "  alone=%-3d among=%-3d %s\n", alone[k], among[k], k
end
reds.each { |r| puts "RED #{r}" }
exit(red > 0 ? 1 : 0)
