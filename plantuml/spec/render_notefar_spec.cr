require "./render_arrow_ends_spec"

# Plan 318, lane-puml-notefar: a note against the last event that can
# carry one (08 A13, T166): a self-message, an edge message, and a message
# before a lifeline command, divider, delay or gap.
module NoteFarSpec
  def self.svg(body : String) : String
    ArrowEndsSpec.svg(ArrowEndsSpec.body(body))
  end

  def self.refusal(body : String) : PlantUML::Render::Refused
    expect_raises(PlantUML::Render::Refused) do
      PlantUML::Render::Layout.compute(PlantUML.parse(ArrowEndsSpec.body(body))).tap { |l| PlantUML::Render::Svg.render(l) }
    end
  end
end

describe "a note against the last event that carries one (08 A13, T166)" do
  it "reads T166's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T166").map(&.name).should eq(%w(n001 n023 n002 n014 n003 n026 n015 n017 k02))
  end

  it "refuses n015 (T166), a note past an activate, by name" do
    t = ArrowEndsSpec.transcripts("T166").find! { |x| x.name == "n015" }
    expect_raises(PlantUML::Render::Refused, "a note against a message that is not the tile just before it") do
      ArrowEndsSpec.prims(t.source)
    end
  end

  ArrowEndsSpec.transcripts("T166").reject { |x| x.name == "n015" }.each do |t|
    it "draws every primitive of #{t.name} (T166) as 1.2026.8 does, and nothing else" do
      want = t.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }
      got = ArrowEndsSpec.prims(t.source)
      want.size.should eq(got.size)
      left = got.dup
      want.each do |w|
        i = left.index { |g| ArrowEndsSpec.close?(g, w) }
        fail "#{t.name}: the shard draws no #{w.inspect}; it draws #{left.inspect}" unless i
        left.delete_at(i)
      end
    end
  end

  # A note past a tile that carries none draws as if written under its
  # message (each pair equal on the jar).
  {"== d ==", "...", "|||", "||45||", "destroy B"}.each do |between|
    it "draws a note past #{between.inspect} as if written under the message" do
      NoteFarSpec.svg("A -> B : m\n#{between}\nnote left : n").should eq(NoteFarSpec.svg("A -> B : m\nnote left : n\n#{between}"))
    end
  end

  it "puts an edge message's note away from the edge, whatever side is written (n003, n026)" do
    NoteFarSpec.svg("participant A\nparticipant B\n[-> A : in\nnote left : n").should eq(NoteFarSpec.svg("participant A\nparticipant B\n[-> A : in\nnote right : n"))
    NoteFarSpec.svg("participant A\nparticipant B\nA ->] : out\nnote right : n").should eq(NoteFarSpec.svg("participant A\nparticipant B\nA ->] : out\nnote left : n"))
  end

  {"A -> B ++ : m\ndeactivate B\nnote left : n"             => {"a note against a message that is not the tile just before it", 5},
   "A -> B : m\nactivate B\nnote left : n"                  => {"a note against a message that is not the tile just before it", 5},
   "A ->] : out\nnote left : one\nnote left : two"          => {"a second note against an edge message", 5},
   "A -> B : m\nref over A, B : r\nnote left : n"           => {"a note against a message that is not the tile just before it", 5},
   "A -> A : s\nnote left : one\nnote left : two"           => {"a second note against a self-message", 5},
   "A -> A : s\nrnote left : n"                             => {"an hnote or rnote against a self-message", 4},
   "group g\nA -> A : s\nnote right : n\nend"               => {"a right note against a self-message in a group", 5},
   "box\nparticipant A\nend box\nA -> A : s\nnote left : n" => {"a note against a self-message in a diagram with a box", 7}}.each do |body, (construct, line)|
    it "refuses by name at its line: #{construct}" do
      ex = NoteFarSpec.refusal(body)
      ex.construct.should eq(construct)
      ex.line_number.should eq(line)
    end
  end
end
