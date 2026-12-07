require "./spec_helper"

# Area 09, errors and refusal (formal-spec/09-errors-and-refusal.md):
# what `Unsupported` says, and the totality contract checked against
# every probe the spec document's transcripts hold.

private def parse(source : String)
  PlantUML.parse(source)
end

# The transcripts' probes, read out of the spec document at test time
# rather than copied, so a probe added there is a probe checked here.
module TranscriptProbes
  DOC = Path[__DIR__, "..", "formal-spec", "09-errors-and-refusal.md"].normalize

  record Probe, id : String, title : String, source : String, exit : Int32

  @@all : Array(Probe)?

  # T7-T142: every section that opens with a `Probe` line. Its source is
  # the first fenced block after that line (or the empty file, which the
  # generator writes out in words), and its exit is the `-tutxt -pipe`
  # run's, the one `oracle.sh` makes.
  def self.all : Array(Probe)
    @@all ||= begin
      found = [] of Probe
      File.read(DOC).split(/^(?=### T\d+\. )/m).each do |section|
        next unless head = section.match(/\A### (T\d+)\. ([^\n]*)/)
        lines = section.split('\n')
        at = lines.index(&.starts_with?("Probe `"))
        next unless at
        rest = lines[(at + 1)..]
        source =
          if rest.any?(&.starts_with?("Source: the empty file"))
            ""
          else
            open = rest.index("```") || raise "#{head[1]}: no source block"
            close = rest.index("```", open + 1) || raise "#{head[1]}: source block never closed"
            rest[(open + 1)...close].join { |l| l + "\n" }
          end
        exit = section.match(/^\| `plantuml -tutxt -pipe < [^`]*` \| \*\*(\d+)\*\* \|/m) ||
               raise "#{head[1]}: no -tutxt -pipe exit code"
        found << Probe.new(head[1], head[2], source, exit[1].to_i)
      end
      found
    end
  end

  def self.[](id : String) : Probe
    all.find { |p| p.id == id } || raise "no probe #{id}"
  end

  # Sources the oracle rejects with exit 200 that burl still calls
  # renderable today, and the area whose lane owns the fix. Each is a
  # `pending` example below; delete its row when its area lands and the
  # property above it covers it. Area 05 deleted T63, T64 and T85.
  NOT_YET_REFUSED = {
    "T79" => {"04", "N5: an activation colour the oracle does not know"},
  } of String => {String, String}

  # Sources on which `PlantUML.parse` raises today.
  RAISES = {} of String => {String, String}

  # N9: lines of the sequence grammar that are refused as `OutOfScope`
  # where R2 says `NotImplemented`. The reason is this area's; which
  # construct gets which reason is the owning area's dispatch. (T59
  # `Alice ->` and T60 `-> Bob` were area 03's rows: they are edge
  # messages now, accepted rather than refused -- 03's D19.)
  WRONG_REASON = {} of String => {Int32, String, String, String}
end

describe PlantUML::Unsupported do
  describe "the transcript probes" do
    # A population guard: an extractor that silently matched nothing
    # would make both properties below pass vacuously.
    it "reads every probe of the spec document's transcripts" do
      probes = TranscriptProbes.all
      probes.map(&.id).should eq (7..142).map { |n| "T#{n}" }
      probes.count { |p| p.exit == 200 }.should eq 66
      TranscriptProbes["T57"].source.should eq "@startuml\r\nAlice -> Bob : hi\r\n@enduml\r\n"
      TranscriptProbes["T31"].source.should eq ""
    end

    it "names only exit-200 probes as not yet refused" do
      TranscriptProbes::NOT_YET_REFUSED.each_key do |id|
        TranscriptProbes[id].exit.should eq 200
      end
    end
  end

  describe "totality (R8)" do
    it "parses every transcript probe without raising" do
      raised = [] of String
      TranscriptProbes.all.each do |probe|
        next if TranscriptProbes::RAISES.has_key?(probe.id)
        begin
          parse(probe.source)
        rescue e
          raised << "#{probe.id}: #{e.class}: #{e.message}"
        end
      end
      raised.should eq [] of String
    end

    TranscriptProbes::RAISES.each do |id, (area, why)|
      pending "parses #{id} without raising -- area #{area}, #{why}" do
      end
    end

    it "refuses every source the oracle rejects with exit 200" do
      drawn = [] of String
      TranscriptProbes.all.each do |probe|
        next unless probe.exit == 200
        next if TranscriptProbes::NOT_YET_REFUSED.has_key?(probe.id)
        drawn << "#{probe.id} #{probe.title}" if parse(probe.source).renderable?
      end
      drawn.should eq [] of String
    end

    TranscriptProbes::NOT_YET_REFUSED.each do |id, (area, why)|
      pending "refuses #{id}, which the oracle rejects -- area #{area}, #{why}" do
      end
    end
  end

  describe "the reason (R2)" do
    # S12: a `!` line the subset holds is run, and every other one is
    # refused as `Preprocessor`. The oracle's exit is the check on the
    # first: burl runs a line only in a probe the oracle draws. A
    # construct that is a directive word is the line's own word; one
    # that says what failed (`an !include of a local file ...`) is not.
    it "runs a preprocessor line the subset holds and refuses every other as Preprocessor" do
      checked = 0
      ran = 0
      wrong = [] of String
      TranscriptProbes.all.each do |probe|
        next if TranscriptProbes::RAISES.has_key?(probe.id)
        d = parse(probe.source)
        probe.source.lines.each_with_index do |line, i|
          next unless line.lstrip.starts_with?('!')
          checked += 1
          word = line.strip.split(/\s/).first
          u = d.unsupported.find { |x| x.line_number == i + 1 }
          got = u ? "#{u.reason} #{u.construct}" : "not refused"
          # `!pragma` is the exception (area 07): the oracle hands it to
          # the diagram, and burl records it as a `Pragma`, refusing it
          # only where the oracle rejects it. In these probes the pragma
          # is the line an exit-200 probe fails on (T97, T98, T128).
          if word.downcase == "!pragma"
            expected = probe.exit == 200 ? "OutOfScope !pragma" : "not refused"
            wrong << "#{probe.id} line #{i + 1}: #{got}" unless got == expected
          elsif u.nil?
            ran += 1
            wrong << "#{probe.id} line #{i + 1}: run, where the oracle exits #{probe.exit}" unless probe.exit == 0
          elsif !u.reason.preprocessor? || (u.construct.starts_with?('!') && u.construct != word)
            wrong << "#{probe.id} line #{i + 1}: #{got}"
          end
        end
      end
      wrong.should eq [] of String
      # Both arms reached: 17 lines of T107-T139 run (S12, and T110's
      # `!exit` since plan 318 SEQEXIT, 01 S27), the rest refused or pragmas.
      {checked, ran}.should eq({51, 17})
    end

    it "does not take a ! inside a label for a directive" do
      d = parse(TranscriptProbes["T141"].source)
      d.unsupported.should be_empty
    end

    it "keeps a line the oracle rejects as OutOfScope" do
      d = parse("Alice -> Bob : hi\nthis is junk")
      d.unsupported.first.reason.should eq PlantUML::Unsupported::Reason::OutOfScope
    end

    TranscriptProbes::WRONG_REASON.each do |id, (line, construct, area, what)|
      pending "refuses #{what} (#{id}, line #{line}, #{construct}) as NotImplemented -- area #{area}, N9" do
      end
    end
  end

  describe "the message (R7)" do
    it "promises a construct in the grammar that burl will draw it later" do
      u = parse("Alice -> Bob : hi\nskin rose").unsupported.first
      u.message.should start_with "burl does not draw this yet: skin"
    end

    it "does not promise to draw a line that is not sequence syntax" do
      u = parse("Alice -> Bob : hi\nthis is junk").unsupported.first
      u.message.should start_with "not sequence-diagram syntax: this"
      u.message.should_not contain "yet"
    end

    it "names the directive of a preprocessor line and says it is not in burl's subset" do
      u = parse("!define WHO Bob\nAlice -> WHO : hi").unsupported.first
      u.message.should eq "not in burl's preprocessor subset: !define"
    end
  end

  describe "the hyphen detail (N14)" do
    it "does not claim the oracle reclassifies a source-side hyphenated name" do
      # T9: on 1.2026.3 the oracle keeps this a sequence diagram and
      # reports a syntax error on the line.
      u = parse(TranscriptProbes["T9"].source).unsupported.first
      u.construct.should eq "Foo-Bar"
      detail = u.detail.not_nil!
      detail.should contain "quote it"
      detail.should_not contain "stops treating"
    end
  end
end
