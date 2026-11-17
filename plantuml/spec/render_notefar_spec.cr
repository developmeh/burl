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

  # The jar version a probe's transcript in 08's section `number` names
  # after its `# `, e.g. `$ java -jar ... < t198a.puml   # 1.2026.10 /
  # a00eddaf, ...`. The section is read as `ArrowEndsSpec.transcripts`
  # reads it: a probe name such as k02 has transcripts in other sections,
  # on other jars.
  def self.jar(number : String, probe : String) : String
    text = File.read(Path[__DIR__, "..", "formal-spec", "08-layout.md"])
    section = text[/^### #{number}\..*?(?=^### |^## )/m]? || raise "08-layout.md has no #{number}"
    section[/^\$ java [^\n]*? < #{probe}\.puml\s+# (\d+\.\d+\.\d+) /m, 1]? || raise "#{number} has no transcript of #{probe}.puml"
  end
end

describe "a note against the last event that carries one (08 A13, T166)" do
  it "reads T166's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T166").map(&.name).should eq(%w(n001 n023 n002 n014 n003 n026 n015 n017 k02))
  end

  it "reads T198's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T198").map(&.name).should eq(%w(n005 n010 n027 n032 t198a))
  end

  # Each example names the jar its transcript was run on, from the
  # transcript's own command line: t198a was re-recorded from 1.2026.10
  # (plan 1354, M3), the rest are 1.2026.8's.
  {"T166", "T198"}.each do |number|
    ArrowEndsSpec.transcripts(number).each do |t|
      it "draws every primitive of #{t.name} (#{number}) as #{NoteFarSpec.jar(number, t.name)} does, and nothing else" do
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

  # An hnote or rnote beside a self-message is a folded note
  # (`CommunicationTileSelfNoteLeft`/`Right`, `:102`): on the jar,
  # 2026-11-07, n005-n010 and n027-n032 are n001, n002, n023 and n024 byte
  # for byte, and so are both under MinClassWidth 100 (a 121-wide box) and
  # a centred alignment, which only a folded note's box reads.
  {"", "skinparam MinClassWidth 100\n", "skinparam defaultTextAlignment center\n"}.each do |skin|
    {"A -> A : self", "B <- B : left self"}.each do |self_message|
      {"left", "right"}.each do |side|
        {"hnote", "rnote"}.each do |shape|
          it "draws #{skin.strip} #{shape} #{side} of #{self_message.inspect} as `note #{side}` (n005-n032)".squeeze(' ') do
            head = "#{skin}participant A\nparticipant B\n#{self_message}\n"
            note = NoteFarSpec.svg("#{head}note #{side} : x\\nlonger line")
            note.should contain("longer line")
            NoteFarSpec.svg("#{head}#{shape} #{side} : x\\nlonger line").should eq(note)
          end
        end
      end
    end
  end

  it "still refuses RoundCorner with a folded note beside a self-message, at the note" do
    ex = NoteFarSpec.refusal("skinparam roundcorner 10\nA -> A : s\nnote left : n")
    ex.construct.should eq("skinparam RoundCorner with a note")
    ex.line_number.should eq(5)
  end

  # ... but painted as written: the tile hands the note's own style to
  # the folded component (`noteOnMessage.getUsedStyles()`,
  # `CommunicationTileSelfNoteLeft.java:102`), so an `hnote…` or `rnote…`
  # key reaches its outline and text. burl-support-3's d01-d12 on the jar,
  # 2026-11-07: fill, stroke and text fill of the folded outline.
  {"skinparam hnoteBackgroundColor #FF0000\nA -> A : self\nhnote left : n"                                         => {"#FF0000", "stroke:#181818;stroke-width:0.5;", "#000000"},
   "skinparam rnoteBackgroundColor #FF0000\nB <- B : self\nrnote right : n"                                        => {"#FF0000", "stroke:#181818;stroke-width:0.5;", "#000000"},
   "skinparam hnoteBorderColor #0000FF\nA -> A : self\nhnote right : n"                                            => {"#FEFFDD", "stroke:#0000FF;stroke-width:0.5;", "#000000"},
   "skinparam hnoteFontColor #FF00FF\nA -> A : self\nhnote left : n"                                               => {"#FEFFDD", "stroke:#181818;stroke-width:0.5;", "#FF00FF"},
   "skinparam hnoteBorderStyle dashed\nA -> A : self\nhnote left : n"                                              => {"#FEFFDD", "stroke:#181818;stroke-width:0.5;stroke-dasharray:7,7;", "#000000"},
   "skinparam hnoteBorderThickness 3\nA -> A : self\nhnote left : n"                                               => {"#FEFFDD", "stroke:#181818;stroke-width:3;", "#000000"},
   "skinparam noteBackgroundColor #00FF00\nskinparam hnoteBackgroundColor #FF0000\nA -> A : self\nhnote right : n" => {"#FF0000", "stroke:#181818;stroke-width:0.5;", "#000000"},
   "skinparam rnoteBorderStyle dotted\nA -> A : self\nrnote right : n"                                             => {"#FEFFDD", "stroke:#181818;stroke-width:0.5;stroke-dasharray:1,1;", "#000000"},
   # The control: an `hnote…` key leaves a `note` beside a self-message
   # alone (c2 on the jar is the plain note).
   "skinparam hnoteBackgroundColor #FF0000\nA -> A : self\nnote left : n" => {"#FEFFDD", "stroke:#181818;stroke-width:0.5;", "#000000"}}.each do |body, (fill, style, font)|
    it "paints a note beside a self-message by its written kind: #{body.lines.first(body.lines.size - 2).join(", ")}" do
      svg = NoteFarSpec.svg("participant A\nparticipant B\n#{body}")
      paths = svg.scan(/<path d="M[^"]*" fill="([^"]*)" style="([^"]*)"/).map { |m| {m[1], m[2]} }
      paths.should eq([{fill, style}, {fill, style}])
      svg.should match(/<text fill="#{font}"[^>]*>n<\/text>/)
    end
  end

  # `hnoteRoundCorner` and `rnoteRoundCorner` other than 0 bend the folded
  # outline into arcs, as `RoundCorner` does (d06, e01 on the jar), which
  # the shard does not draw; at 0 the note is the plain one (c1).
  {"hnoteRoundCorner", "rnoteRoundCorner"}.each do |key|
    shape = key[0, 5]
    it "refuses #{key} 10 on an #{shape} beside a self-message, at the note" do
      ex = NoteFarSpec.refusal("skinparam #{key} 10\nA -> A : s\n#{shape} left : n")
      ex.construct.should eq("skinparam #{key} 10 with a note beside a self-message")
      ex.line_number.should eq(5)
    end
  end

  it "draws hnoteRoundCorner 0 on an hnote beside a self-message as the plain note (c1)" do
    NoteFarSpec.svg("skinparam hnoteRoundCorner 0\nA -> A : s\nhnote left : n").should eq(NoteFarSpec.svg("A -> A : s\nnote left : n"))
  end

  {"group g\nA -> B : m\nend\nnote left : n"                => {"a note against a group's end", 6},
   "A -> B : m\n& B -> C : p\nnote left : n"                => {"a note against a & row", 5},
   "A ->] : out\nnote left : one\nnote left : two"          => {"a second note against an edge message", 5},
   "participant C\nA -> B : m\ndestroy C\nnote left : n"    => {"a note after a destroy attached to nothing", 6},
   "A -> A : s\nnote left : one\nnote left : two"           => {"a second note against a self-message", 5},
   "skinparam roundcorner 10\nA -> A : s\nrnote left : n"   => {"skinparam RoundCorner with a note", 5},
   "group g\nA -> A : s\nnote right : n\nend"               => {"a right note against a self-message in a group", 5},
   "box\nparticipant A\nend box\nA -> A : s\nnote left : n" => {"a note against a self-message in a diagram with a box", 7}}.each do |body, (construct, line)|
    it "refuses by name at its line: #{construct}" do
      ex = NoteFarSpec.refusal(body)
      ex.construct.should eq(construct)
      ex.line_number.should eq(line)
    end
  end
end
