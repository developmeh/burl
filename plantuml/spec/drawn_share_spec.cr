require "./spec_helper"
require "../src/plantuml/cli"

# The drawn share (plan 318, lane-puml-metric 1b): over a fixed corpus,
# how many diagrams each output draws and how many it refuses, with the
# commonest refusal reasons. Printed by plantuml-spec into its log, one
# `drawn share:` line each, so the number is read rather than derived.
#
# **The corpus** is `spec/fixtures/corpus/`: every distinct `Given the
# diagram:` source of features/*.feature, then the repo's four
# docs/design/sequences/*.puml, written once by `tools/corpus/gen.cr`
# and committed. It is fixed: the share moves when the shard does, and
# never because a feature was edited. Why it is fair, and to what:
#
# - The feature sources were written from the reference implementation,
#   one or a few per rule of the grammar, before the renderer existed
#   (plan 193). None was chosen because the shard draws it, so the
#   share is not fitted. They weight every rule about equally, which is
#   what "how much of PlantUML's sequence grammar is drawn" asks for;
#   they do not weight by how often real diagrams use a construct, and
#   the share is not a claim about that.
# - The design diagrams were written to explain ADRs with no thought
#   for this shard: the one sample of real use.
# - It is not burl-ff's fuzz, which is generated toward edge cases, nor
#   spec/txt/*.puml, which were kept because text art draws them.
# - A diagram the picture oracle, 1.2026.8, refuses (`manifest.tsv`,
#   `tools/corpus/oracle.sh`) is not in the share's denominator:
#   refusing it is right, not work. The text-art share uses the same
#   verdict (until 2026-10-15 it was 1.2026.3's on `-tsvg`).
#   It is counted on its own line, with how many the shard draws anyway.
#
# Each diagram goes through `CLI.run` with `-t<format> -pipe`, exactly
# as a user pipes it: page 1, exit 0 drawn, 200 refused naming a
# construct, 1 a format not drawn at all. Anything else, or a raise, is
# counted as a crash and listed. Nothing here fails on the share itself:
# the examples hold the instrument to its population and to one control
# each way, and the share is printed.
#
# **Cost**, measured 2026-10-11 (burl-66): 914 diagrams x 4 outputs, no
# JVM. Its own clock reads 3.0 s on a quiet box and 11.7-14.2 s at load
# 28-43 on 14 cores. The whole suite built with and without this file ran
# 48.3 against 40.0 s and 59.7 against 52.2 s at that load: about 8 s.
module DrawnShare
  DIR     = Path[__DIR__, "fixtures", "corpus"]
  FORMATS = {"svg", "utxt", "pdf", "png"}
  TOP     = 5

  record Entry, id : String, from : String, oracle : String do
    def source : String
      File.read(DIR / "#{id}.puml")
    end
  end

  # What one run did: :drawn, :refused or :crashed, and the reason.
  record Outcome, kind : Symbol, reason : String?

  def self.entries : Array(Entry)
    File.read_lines(DIR / "manifest.tsv").skip(1).map do |l|
      id, from, oracle = l.split('\t')
      Entry.new(id, from, oracle)
    end
  end

  def self.run(source : String, format : String) : Outcome
    stdout = IO::Memory.new
    stderr = IO::Memory.new
    rc = PlantUML::CLI.run(["-t#{format}", "-pipe"], IO::Memory.new(source), stdout, stderr)
    lines = stderr.to_s.lines
    case rc
    when   0 then Outcome.new(:drawn, nil)
    when 200 then Outcome.new(:refused, reason(lines[2..].join(" ")))
    when   1 then Outcome.new(:refused, reason(lines.join(" ")))
    else          Outcome.new(:crashed, "exit #{rc}: #{lines.join(" ")}")
    end
  rescue e
    Outcome.new(:crashed, "raised #{e.class}: #{e.message}")
  end

  # A reason with the parts that vary by diagram taken out -- the line
  # it names, any quoted text, and the source line a parser refusal
  # quotes before its reason -- so one construct counts once.
  def self.reason(text : String) : String
    text.strip.gsub(/\s*\(line \d+\)/, "").gsub(/"[^"]*"/, %("…"))
      .sub(/\A(not sequence-diagram syntax: )[^(]*?( \(.*\))\z/, "\\1…\\2")
  end

  def self.pct(n : Int32, of : Int32) : String
    of == 0 ? "-" : "%.1f%%" % (100.0 * n / of)
  end
end

describe "the drawn share over the committed corpus" do
  entries = DrawnShare.entries

  # A population guard: a manifest that read nothing, or files that
  # drifted from it, would print a share of nothing.
  it "reads every corpus diagram, each with an oracle verdict" do
    files = Dir.glob((DrawnShare::DIR / "*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
    entries.map(&.id).sort.should eq(files)
    entries.size.should be >= 900
    (entries.map(&.oracle).uniq - %w(drawn refused error)).should be_empty
  end

  # The controls: a diagram every drawn output draws, and one every
  # output refuses, by its reason. A measurer that called
  # everything refused, or everything drawn, fails one of them.
  it "tells drawn from refused" do
    hello = "@startuml\nAlice -> Bob : hello\n@enduml\n"
    {"svg", "utxt", "pdf"}.each { |f| DrawnShare.run(hello, f).kind.should eq(:drawn) }
    bad = "@startuml\nAlice -> Bob : hi\nfoo bar baz\n@enduml\n"
    DrawnShare::FORMATS.each { |f| DrawnShare.run(bad, f).kind.should eq(:refused) }
    DrawnShare.run(bad, "svg").reason.should eq("not sequence-diagram syntax: … (not a line of the sequence grammar)")
  end

  it "prints how many diagrams each output draws and refuses" do
    t0 = Time.instant
    oracle = entries.group_by(&.oracle).transform_values(&.size)
    puts
    puts "drawn share: corpus #{entries.size} diagrams (spec/fixtures/corpus): " \
         "1.2026.8 draws #{oracle["drawn"]? || 0}, refuses #{oracle["refused"]? || 0}, " \
         "errors on #{oracle["error"]? || 0}"
    listed = [] of String
    DrawnShare::FORMATS.each do |format|
      outcomes = entries.map { |e| {e, DrawnShare.run(e.source, format)} }
      drawable = outcomes.select { |e, _| e.oracle == "drawn" }
      drawn = drawable.count { |_, o| o.kind == :drawn }
      refused = drawable.count { |_, o| o.kind == :refused }
      crashed = outcomes.count { |_, o| o.kind == :crashed }
      both = outcomes.count { |e, o| e.oracle == "refused" && o.kind == :refused }
      against = outcomes.count { |e, o| e.oracle == "refused" && o.kind == :drawn }
      (drawn + refused + drawable.count { |_, o| o.kind == :crashed }).should eq(drawable.size)
      puts "drawn share: #{format.ljust(4)} #{drawn} of #{drawable.size} drawn (#{DrawnShare.pct(drawn, drawable.size)}), " \
           "#{refused} refused, #{crashed} crashed; of #{oracle["refused"]? || 0} the oracle refuses, " \
           "#{both} refused too and #{against} drawn"
      reasons = drawable.compact_map { |_, o| o.reason if o.kind == :refused }.tally.to_a.sort_by { |r, n| {-n, r} }
      reasons.first(DrawnShare::TOP).each do |r, n|
        puts "drawn share: #{format.ljust(4)}   #{n.to_s.rjust(4)}  #{r}"
      end
      if reasons.size > DrawnShare::TOP
        puts "drawn share: #{format.ljust(4)}   #{reasons.skip(DrawnShare::TOP).sum(&.[1]).to_s.rjust(4)}  " \
             "(#{reasons.size - DrawnShare::TOP} other reasons)"
      end
      outcomes.each { |e, o| listed << "#{format} #{e.id} (#{e.from}): crashed: #{o.reason}" if o.kind == :crashed }
      outcomes.each { |e, o| listed << "#{format} #{e.id} (#{e.from}): drawn, where 1.2026.8 refuses it" if e.oracle == "refused" && o.kind == :drawn }
    end
    listed.each { |c| puts "drawn share: listed #{c}" }
    puts "drawn share: measured in #{(Time.instant - t0).total_seconds.round(1)} s"
  end
end
