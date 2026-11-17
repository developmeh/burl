require "./spec_helper"

# Area 03, formal-spec/03-arrows-and-messages.md: one example per row of
# its *Where burl differs* table that was fixed, named for the row and
# asserting the oracle's answer (the transcript `Tn` it cites).

private def parse(source : String)
  PlantUML.parse(source)
end

private def msg(line : String) : PlantUML::Message
  d = PlantUML.parse(line)
  d.unsupported.should eq [] of PlantUML::Unsupported
  d.messages.size.should eq 1
  d.messages.first
end

private def refused(line : String)
  d = PlantUML.parse(line)
  d.renderable?.should be_false
  d.messages.should be_empty
  d.unsupported.size.should eq 1
  d.unsupported.first.line_number.should eq 1
  d.unsupported.first.source.should eq line
end

describe "area 03: arrows and messages" do
  describe "the head model" do
    it "D1: o adds a circle and keeps the head beside it (T23, T26, T36, T117, T131)" do
      a = msg("A ->o B").arrow
      a.right_head.should eq PlantUML::Head::Open
      a.right_circle?.should be_true
      a.left_circle?.should be_false

      a = msg("A o->o B").arrow
      {a.left_head, a.left_circle?, a.right_head, a.right_circle?}.should eq({PlantUML::Head::Circle, true, PlantUML::Head::Open, true})

      a = msg("A o<->o B").arrow
      {a.left_head, a.left_circle?, a.right_head, a.right_circle?}.should eq({PlantUML::Head::Open, true, PlantUML::Head::Open, true})

      a = msg("A ->>o B").arrow
      {a.right_head, a.right_circle?}.should eq({PlantUML::Head::Thin, true})

      a = msg("A -->o B").arrow
      {a.style, a.right_head, a.right_circle?}.should eq({PlantUML::LineStyle::Dotted, PlantUML::Head::Open, true})
    end

    it "D1: an o at an end with no head is that end's only glyph (T25)" do
      a = msg("A o-> B").arrow
      {a.left_head, a.left_circle?, a.right_head}.should eq({PlantUML::Head::Circle, true, PlantUML::Head::Open})
    end

    it "D1: an edge message's o keeps the head too (T96, T97)" do
      a = msg("[->o A : x").arrow
      {a.right_head, a.right_circle?}.should eq({PlantUML::Head::Open, true})
      a = msg("A ->o] : y").arrow
      {a.right_head, a.right_circle?}.should eq({PlantUML::Head::Open, true})
      a = msg("A o->] : x").arrow
      {a.left_head, a.left_circle?, a.right_head}.should eq({PlantUML::Head::Circle, true, PlantUML::Head::Open})
    end

    it "D2: a half head on the left end is the bottom half for \\ and the top for / (T14, T15)" do
      msg("A \\- B").arrow.left_head.should eq PlantUML::Head::HalfBottom
      msg("A /- B").arrow.left_head.should eq PlantUML::Head::HalfTop
      # the right end is unchanged (T12, T13)
      msg("A -\\ B").arrow.right_head.should eq PlantUML::Head::HalfTop
      msg("A -/ B").arrow.right_head.should eq PlantUML::Head::HalfBottom
    end

    it "D2: an edge message's half follows the side it is drawn on (T140, T98)" do
      msg("A \\-] : x").arrow.left_head.should eq PlantUML::Head::HalfBottom
      msg("[-\\ A : y").arrow.right_head.should eq PlantUML::Head::HalfTop
      msg("[-/ A : z").arrow.right_head.should eq PlantUML::Head::HalfBottom
    end

    it "D3: only the right head of /-\\ and \\-/ is halved (T20, T21)" do
      a = msg("A /-\\ B").arrow
      {a.left_head, a.right_head, a.direction}.should eq({PlantUML::Head::Open, PlantUML::Head::HalfTop, PlantUML::Direction::Bidirectional})
      a = msg("A \\-/ B").arrow
      {a.left_head, a.right_head}.should eq({PlantUML::Head::Open, PlantUML::Head::HalfBottom})
    end

    it "D4: a doubled slash is one open (async) barb (T16-T19, T130)" do
      msg("A -\\\\ B").arrow.right_head.should eq PlantUML::Head::ThinHalfTop
      msg("A -// B").arrow.right_head.should eq PlantUML::Head::ThinHalfBottom
      msg("A \\\\- B").arrow.left_head.should eq PlantUML::Head::ThinHalfBottom
      msg("A //- B").arrow.left_head.should eq PlantUML::Head::ThinHalfTop
      a = msg("A --\\\\ B : x").arrow
      {a.style, a.right_head}.should eq({PlantUML::LineStyle::Dotted, PlantUML::Head::ThinHalfTop})
    end

    it "D5: x- is a cross at the source and a filled head at the target (T29)" do
      a = msg("A x- B").arrow
      {a.left_head, a.right_head, a.direction}.should eq({PlantUML::Head::Cross, PlantUML::Head::Open, PlantUML::Direction::LeftToRight})
    end

    it "keeps every head the transcripts agreed on (T22, T24, T27, T28, T34, T35, T37, T38)" do
      {
        "A ->x B"   => {PlantUML::Head::None, PlantUML::Head::Cross},
        "A x-> B"   => {PlantUML::Head::Cross, PlantUML::Head::Open},
        "A x->x B"  => {PlantUML::Head::Cross, PlantUML::Head::Cross},
        "A -x B"    => {PlantUML::Head::None, PlantUML::Head::Cross},
        "A <-x B"   => {PlantUML::Head::Open, PlantUML::Head::Cross},
        "A x<- B"   => {PlantUML::Head::Cross, PlantUML::Head::None},
        "A <->x B"  => {PlantUML::Head::Open, PlantUML::Head::Cross},
        "A x<->x B" => {PlantUML::Head::Cross, PlantUML::Head::Cross},
        "A <<- B"   => {PlantUML::Head::Thin, PlantUML::Head::None},
        "A <<->> B" => {PlantUML::Head::Thin, PlantUML::Head::Thin},
      }.each do |line, (left, right)|
        a = msg(line).arrow
        {line, a.left_head, a.right_head}.should eq({line, left, right})
      end
    end
  end

  describe "the legality predicate and the bracket" do
    it "D8: an arrow with no head, half head or x is refused (T30-T33, T122, T101)" do
      ["A -o B", "A o- B", "A - B", "A -- B", "A -[#red]- B", "[- A : x"].each do |line|
        refused(line)
      end
    end

    it "D9: [dashed] and [dotted] make the line dotted whatever the dash count (T46, T47, T49)" do
      msg("A -[dashed]> B").arrow.style.should eq PlantUML::LineStyle::Dotted
      msg("A -[dotted]> B").arrow.style.should eq PlantUML::LineStyle::Dotted
      a = msg("A -[#red,dashed]> B").arrow
      {a.style, a.color}.should eq({PlantUML::LineStyle::Dotted, "#red,dashed"})
      # bold changes nothing (T44, T45)
      msg("A -[bold]> B").arrow.style.should eq PlantUML::LineStyle::Solid
    end

    it "D9: [hidden] is recorded on the arrow and the message keeps its place (T48)" do
      d = parse("A -[hidden]> B\nA -> B : visible")
      d.renderable?.should be_true
      d.messages.map(&.arrow.hidden?).should eq [true, false]
    end

    it "D10: a bracket keyword that is not a colour, a colour with no #, and ; are refused (T50, T51, T52, T126)" do
      ["A -[plain]> B", "A -[thickness=3]> B", "A -[red]> B", "A -[#red;#blue]> B : x"].each do |line|
        refused(line)
      end
    end
  end

  describe "the message line" do
    it "D14: ++ touching the target is an activation, not part of the name (T76)" do
      d = parse("A -> B++ : x")
      d.participants.map(&.id).should eq ["A", "B"]
      m = d.messages.first
      {m.to, m.activates?, m.activation}.should eq({"B", true, "++"})
    end

    it "D6: an x touching the target name belongs to the name (T39, T121)" do
      m = msg("A ->xB")
      {m.to, m.arrow.right_head}.should eq({"xB", PlantUML::Head::Open})
      m = msg("A->xB:y")
      {m.to, m.arrow.right_head, m.label}.should eq({"xB", PlantUML::Head::Open, "y"})
    end

    it "D7: X and O are terminators too, the patterns being case-insensitive (T41)" do
      a = msg("A X-> B").arrow
      {a.left_head, a.right_head}.should eq({PlantUML::Head::Cross, PlantUML::Head::Open})
      msg("A ->O B").arrow.right_circle?.should be_true
    end

    it "D11: the bracket may come before the only dash (T53)" do
      a = msg("A [#red]-> B").arrow
      {a.style, a.color, a.right_head}.should eq({PlantUML::LineStyle::Solid, "#red", PlantUML::Head::Open})
    end

    it "D12: _ beside a head is stripped, and (N) is an inclination recorded and not drawn (T57, T58, T118, T158)" do
      a = msg("A -_> B").arrow
      {a.right_head, a.inclination}.should eq({PlantUML::Head::Open, 0})
      msg("A ->(10) B").arrow.inclination.should eq 10
      a = msg("A (10)<- B : x").arrow
      {a.left_head, a.direction, a.inclination}.should eq({PlantUML::Head::Open, PlantUML::Direction::RightToLeft, 10})
      msg("A (5)<->(5) B : x").arrow.inclination.should eq 10
    end

    it "D15: a lifeline colour needs no activation, and is recorded either way (T77, T71, T72, T150)" do
      m = msg("A -> B #red : x")
      {m.life_color, m.activates?, m.label}.should eq({"#red", false, "x"})
      m = msg("A -> B ++#gold : x")
      {m.life_color, m.activates?}.should eq({"#gold", true})
      msg("A -> B ++ #00FF00 : x").life_color.should eq "#00FF00"
      msg("A -> B : x").life_color.should be_nil
    end

    it "D16: the activation is one token of six spellings, and its order is kept (T73, T74, T75, T142-T144)" do
      {"++" => {true, false}, "--" => {false, true}, "--++" => {true, true}, "++--" => {true, true}}.each do |spec, (act, deact)|
        m = msg("A -> B #{spec} : x")
        {spec, m.activation, m.activates?, m.deactivates?}.should eq({spec, spec, act, deact})
      end
      msg("A -> B ** : x").creates?.should be_true
      msg("A -> B !! : x").destroys?.should be_true
      ["A -> B ++ -- : x", "A -> B **++ : x", "A -> B !!++ : x", "A -> B ++!! : x", "A -> B ++ ++ : x"].each do |line|
        refused(line)
      end
    end

    it "D23: a name with a character outside [letters digits _ . @] is not a sequence message (T109)" do
      refused("A$ -> B : x")
      parse("A$ -> B : x").participants.should be_empty
    end

    it "D25: an anchor link is refused by name and creates no participants (T104, T157)" do
      d = parse("{s} <-> {e} : dur")
      d.participants.should be_empty
      d.unsupported.map(&.construct).should eq ["{s} <-> {e}"]
      d.unsupported.first.reason.should eq PlantUML::Unsupported::Reason::NotImplemented
    end

    it "keeps the unicode letters and digits a name may hold (G0, T127)" do
      msg("A.b -> c@d : x").to.should eq "c@d"
      msg("Zoë -> Ω9 : x").to.should eq "Ω9"
    end
  end

  describe "edge messages" do
    it "D18: ? is a short message from or to the edge, not a participant (T91, T92, T134, T135)" do
      {
        "?-> A : x" => {"[", "A", PlantUML::Direction::LeftToRight},
        "A ->? : x" => {"A", "]", PlantUML::Direction::LeftToRight},
        "?<- A : x" => {"[", "A", PlantUML::Direction::RightToLeft},
        "A <-? : x" => {"A", "]", PlantUML::Direction::RightToLeft},
      }.each do |line, (from, to, dir)|
        d = parse(line)
        d.participants.map(&.id).should eq ["A"]
        m = d.messages.first
        {line, m.from, m.to, m.arrow.direction, m.short?}.should eq({line, from, to, dir, true})
      end
      msg("[-> A : x").short?.should be_false
    end

    it "D19: an omitted endpoint is the edge on its side (T93, T94)" do
      m = msg("-> A : x")
      {m.from, m.to, m.short?, m.label}.should eq({"[", "A", false, "x"})
      m = msg("A -> : x")
      {m.from, m.to, m.short?}.should eq({"A", "]", false})
    end

    it "D20: an edge activation is any run of + * ! -, and only its first character is read (T100)" do
      m = msg("[-> A +-*! : y")
      {m.activation, m.activates?, m.deactivates?, m.creates?, m.destroys?, m.label}.should eq({"+-*!", true, false, false, false, "y"})
      msg("A ->] -- : y").deactivates?.should be_true
    end

    it "D22: the edge glyph must touch the arrow (T139, T153, T154)" do
      ["A -> ] : x", "[ -> A : x", "A -\\ ] : x"].each do |line|
        refused(line)
      end
    end

    it "keeps what the edge transcripts agreed on (T81-T90, T95, T98, T99, T132, T133)" do
      {
        "[-> A : x"        => {"[", "A", PlantUML::Head::None, PlantUML::Head::Open, PlantUML::LineStyle::Solid},
        "[--> A : x"       => {"[", "A", PlantUML::Head::None, PlantUML::Head::Open, PlantUML::LineStyle::Dotted},
        "[<- A : x"        => {"[", "A", PlantUML::Head::Open, PlantUML::Head::None, PlantUML::LineStyle::Solid},
        "[<-> A : x"       => {"[", "A", PlantUML::Head::Open, PlantUML::Head::Open, PlantUML::LineStyle::Solid},
        "]-> A : x"        => {"]", "A", PlantUML::Head::None, PlantUML::Head::Open, PlantUML::LineStyle::Solid},
        "]<- A : x"        => {"]", "A", PlantUML::Head::Open, PlantUML::Head::None, PlantUML::LineStyle::Solid},
        "A ->] : x"        => {"A", "]", PlantUML::Head::None, PlantUML::Head::Open, PlantUML::LineStyle::Solid},
        "A <-] : x"        => {"A", "]", PlantUML::Head::Open, PlantUML::Head::None, PlantUML::LineStyle::Solid},
        "A ->[ : x"        => {"A", "[", PlantUML::Head::None, PlantUML::Head::Open, PlantUML::LineStyle::Solid},
        "A <-[ : x"        => {"A", "[", PlantUML::Head::Open, PlantUML::Head::None, PlantUML::LineStyle::Solid},
        "[x-> A : y"       => {"[", "A", PlantUML::Head::Cross, PlantUML::Head::Open, PlantUML::LineStyle::Solid},
        "[->x A : y"       => {"[", "A", PlantUML::Head::None, PlantUML::Head::Cross, PlantUML::LineStyle::Solid},
        "[->> A : x"       => {"[", "A", PlantUML::Head::None, PlantUML::Head::Thin, PlantUML::LineStyle::Solid},
        "[-[#red]-> A : x" => {"[", "A", PlantUML::Head::None, PlantUML::Head::Open, PlantUML::LineStyle::Dotted},
        "[x<- A : x"       => {"[", "A", PlantUML::Head::Cross, PlantUML::Head::None, PlantUML::LineStyle::Solid},
        "A <-x] : x"       => {"A", "]", PlantUML::Head::Open, PlantUML::Head::Cross, PlantUML::LineStyle::Solid},
        "A ->x] : z"       => {"A", "]", PlantUML::Head::None, PlantUML::Head::Cross, PlantUML::LineStyle::Solid},
      }.each do |line, (from, to, left, right, style)|
        m = msg(line)
        {line, m.from, m.to, m.arrow.left_head, m.arrow.right_head, m.arrow.style}.should eq({line, from, to, left, right, style})
      end
    end

    it "follows the drawn side for an edge message's half head (probes p038, p039)" do
      msg("A -\\[ : x").arrow.right_head.should eq PlantUML::Head::HalfBottom
      msg("]-\\ A : x").arrow.right_head.should eq PlantUML::Head::HalfBottom
    end

    it "reads an edge message's x and o only in lower case, as the Java does (probe p035)" do
      msg("[X-> A : x").arrow.left_head.should eq PlantUML::Head::None
    end
  end
end

describe "area 03: what a message may carry (D21)" do
  it "D21: & before a message is a parallel message (T103)" do
    d = PlantUML.parse("A -> B : x\n& A -> C : y")
    d.renderable?.should be_true
    d.messages.map(&.parallel?).should eq [false, true]
    d.messages.last.to.should eq "C"
    PlantUML.parse("& [-> A : x").messages.first.parallel?.should be_true
  end

  it "D21: & C after the target is a multicast, and C is a participant (T102)" do
    d = PlantUML.parse("A -> B & C & D : x")
    d.renderable?.should be_true
    m = d.messages.first
    {m.to, m.multicast, m.label}.should eq({"B", ["C", "D"], "x"})
    d.participants.map(&.id).should eq ["A", "B", "C", "D"]
    PlantUML.parse("A -> B &C : x").renderable?.should be_false
  end

  it "D21: a stereotype and a URL on a message are recorded (T105, T106)" do
    d = PlantUML.parse("A -> B <<a>> <<b>> [[http://x]] : x")
    d.renderable?.should be_true
    m = d.messages.first
    {m.stereotype, m.url, m.label}.should eq({"<<a>> <<b>>", "http://x", "x"})
    PlantUML.parse("A -> B [[u]] <<s>> : x").renderable?.should be_false
    PlantUML.parse("A -> B <<>> : x").renderable?.should be_false
    PlantUML.parse("A -> B [[]] : x").renderable?.should be_false
    PlantUML.parse("[-> A [[u]] : x").messages.first.url.should eq "u"
    PlantUML.parse("[-> A <<s>> : x").renderable?.should be_false
  end

  it "D21: an endpoint may be \"Long\" as code or code as \"Long\" (T108)" do
    d = PlantUML.parse("\"Long A\" as LA -> B as \"Bee\" : x")
    d.renderable?.should be_true
    m = d.messages.first
    {m.from, m.to}.should eq({"LA", "B"})
    d.participants.map { |p| {p.id, p.name} }.should eq [{"LA", "Long A"}, {"B", "Bee"}]
  end

  it "D21: an anchor is refused by name, NotImplemented (T104)" do
    d = PlantUML.parse("{s} A -> B : x")
    d.unsupported.map { |u| {u.construct, u.reason} }.should eq [{"{s}", PlantUML::Unsupported::Reason::NotImplemented}]
  end
end

describe "area 03: who sends (D13, deliberate)" do
  it "D13: from/to are as written, and sender/receiver follow the arrow (T4, T86, T90, T141, T34)" do
    {
      "A -> B"         => {"A", "B", "A", "B"},
      "A <- B"         => {"A", "B", "B", "A"},
      "A <-> B"        => {"A", "B", "A", "B"},
      "A <-x B"        => {"A", "B", "B", "A"},
      "A x<- B"        => {"A", "B", "B", "A"},
      "Zed <- Amy : x" => {"Zed", "Amy", "Amy", "Zed"},
      "]<- A : x"      => {"]", "A", "A", "]"},
      "A <-[ : x"      => {"A", "[", "[", "A"},
      "[-> A : x"      => {"[", "A", "[", "A"},
    }.each do |line, (from, to, sender, receiver)|
      m = PlantUML.parse(line).messages.first
      {line, m.from, m.to, m.sender, m.receiver}.should eq({line, from, to, sender, receiver})
    end
  end
end

describe "area 03: colours (D26)" do
  it "D26: an unknown colour name is refused, in the bracket and after the target (probes p022, p023)" do
    ["A -[#zzz]> B : x", "A -> B #zzz : x", "A -[#red,#zzz]> B : x", "[-[#zzz]-> A : x", "[-> A #zzz : x"].each do |line|
      d = PlantUML.parse(line)
      {line, d.renderable?, d.messages.size, d.unsupported.map(&.construct)}.should eq({line, false, 0, ["#zzz"]})
    end
    PlantUML.parse("A -[#red,#FF0000]> B : x").renderable?.should be_true
    PlantUML.parse("A -> B ++ #gold : x").renderable?.should be_true
  end
end

# D27 and D28 need raw control and line-break characters in the source,
# which the feature files never carry (a byte the reader or an editor
# can silently drop is a scenario that asserts nothing), so they are
# examples here, with the characters written as escapes.
private def framed(line : String) : String
  "@startuml\nparticipant A\nparticipant B\n#{line}\n@enduml\n"
end

describe "area 03: control characters and Java's line breaks (D27, D28)" do
  it "D27: controls ending the line are trimmed with it; leading and interior ones in the label stay (T161)" do
    {
      "A -> B : abc\u0001\u001f"    => "abc",
      "A -> B : abc \u0001\t\u001f" => "abc",
      "A -> B : \u0001\u001fabc"    => "\u0001\u001fabc",
      "A -> B : a\u0001b"           => "a\u0001b",
      "\u0001A -> B : m"            => "m",
    }.each do |line, label|
      d = PlantUML.parse(framed(line))
      {line, d.renderable?, d.messages.map(&.label)}.should eq({line, true, [label]})
    end
    PlantUML.parse(framed("A -> B : \u0001\u001f")).messages.map(&.label).should eq [nil]
    d = PlantUML.parse("@startuml\nparticipant A\u0001\u001f\nparticipant B\nA -> B : m\n@enduml\n")
    {d.renderable?, d.participants.map(&.id)}.should eq({true, ["A", "B"]})
  end

  it "D28: U+0085, U+2028 or U+2029 inside a message line is refused by name; one ending the line is not (T162)" do
    {
      "A -> B : a\u0085b"          => "U+0085",
      "A -> B : \u0085abc"         => "U+0085",
      "A -> B : x\u0085B -> A : y" => "U+0085",
      "A -> B : abc\u0085\u0085"   => "U+0085",
      "A -> B : a b"               => "U+2028",
      "A -> B : a b"               => "U+2029",
      "[-> B : a\u0085b"           => "U+0085",
    }.each do |line, construct|
      d = PlantUML.parse(framed(line))
      {line, d.renderable?, d.messages.size, d.unsupported.map(&.construct)}.should eq({line, false, 0, [construct]})
    end
    ["A -> B : abc\u0085", "A -> B : abc\u0085 ", "A -> B : abc "].each do |line|
      d = PlantUML.parse(framed(line))
      {line, d.renderable?, d.messages.map(&.label)}.should eq({line, true, ["abc"]})
    end
  end

  # T163: every other command whose text the oracle matches with `.`
  # fails the same way, and one whose pattern reads it with `[^"]` or
  # `\S` takes it. The separator sits on the line each source names.
  it "D28: a line break inside any other command the oracle reads with `.` is refused on its line; quoted text takes one (T163)" do
    {
      "A -> B : m\nnote over A : a\u0085b"                => 5,
      "A -> B : m\nalt a\u2028b\nA -> B : x\nend"         => 5,
      "A -> B : m\nalt x\nA -> B : y\nelse a\u2029b\nend" => 7,
      "A -> B : m\nalt x\nA -> B : y\nend a\u0085b"       => 7,
      "A -> B : m\ngroup a\u0085b [c]\nA -> B : x\nend"   => 5,
      "A -> B : m\n== a\u0085b =="                        => 5,
      "A -> B : m\n...a\u0085b..."                        => 5,
      "A -> B : m\nref over A : a\u0085b"                 => 5,
      "A -> B : m\nactivate B\nreturn a\u0085b"           => 6,
      "title a\u0085b\nA -> B : m"                        => 4,
      "header a\u2028b\nA -> B : m"                       => 4,
      "legend a\u0085b\nA -> B : m"                       => 4,
      "A -> B : m\nnewpage a\u0085b"                      => 5,
    }.each do |body, line|
      d = PlantUML.parse(framed(body))
      {body, d.renderable?, d.unsupported.map(&.line_number)}.should eq({body, false, [line]})
    end
    [
      "A -> B : m\nnote over A : ab\u0085",
      "A -> B : m\nalt ab\u2028\nA -> B : x\nend",
      "A -> B : m\n== ab ==\u0085",
      "participant \"a\u0085b\" as C\nA -> C : m",
      "box \"a\u0085b\"\nparticipant C\nend box\nA -> C : m",
      "A -> B : m\nnote over A\na\u0085b\nend note",
    ].each do |body|
      d = PlantUML.parse(framed(body))
      {body, d.renderable?}.should eq({body, true})
    end
  end

  # T164, as 1.2026.10 reads it (plan 1354, M6; 1.2026.3 and 1.2026.8
  # read the first two sentences differently). The oracle trims a
  # command's line with `StringUtils.trin`, which takes every character up
  # to U+0020 and U+00A0 off both ends, and Java's spaces and U+00A0 off a
  # text's front where the pattern has `[%s]*` before it. So a U+00A0 at
  # the line's end goes, a U+00A0 inside the line (before a `[s]` or a
  # closing `==`) stays, a block's body line keeps both of its, and a
  # U+2003 stays at either end everywhere.
  it "D29: a text keeps the Unicode spaces the oracle keeps, and loses the ones it loses (T164)" do
    texts = ->(src : String) {
      d = PlantUML.parse(framed(src))
      d.elements.compact_map do |e|
        case e
        when PlantUML::Message    then e.label
        when PlantUML::Note       then e.text
        when PlantUML::GroupStart then e.label
        when PlantUML::GroupElse  then e.label
        when PlantUML::Divider    then e.text
        when PlantUML::Ref        then e.text
        when PlantUML::Return     then e.label
        end
      end + [d.title].compact
    }
    {
      "A -> B : abc\u00A0"                                 => ["abc"],
      "A -> B : abc\u2003"                                 => ["abc\u2003"],
      "A -> B : \u00A0abc"                                 => ["abc"],
      "A -> B : \u2003abc"                                 => ["\u2003abc"],
      "A -> B : m\nnote over A : abc\u00A0"                => ["m", "abc"],
      "A -> B : m\nnote over A : \u00A0abc"                => ["m", "abc"],
      "A -> B : m\nnote over A\n\u00A0abc\u00A0\nend note" => ["m", "\u00A0abc\u00A0"],
      "alt abc\u00A0\nA -> B : m\nend"                     => ["abc", "m"],
      "alt \u2003abc\nA -> B : m\nend"                     => ["\u2003abc", "m"],
      "alt x\nA -> B : m\nelse \u2003abc\u00A0\nend"       => ["x", "m", "\u2003abc"],
      "group abc\u00A0 [s]\nA -> B : m\nend"               => ["abc\u00A0", "m"],
      "A -> B : m\n== abc\u00A0 =="                        => ["m", "abc\u00A0"],
      "A -> B : m\n==\u00A0abc=="                          => ["m", "abc"],
      "A -> B : m\n== \u2003abc =="                        => ["m", "\u2003abc"],
      "A -> B : m\nref over A : abc\u2003"                 => ["m", "abc\u2003"],
      "A -> B : m\nactivate B\nreturn \u2003abc"           => ["m", "\u2003abc"],
      "title abc\u00A0\nA -> B : m"                        => ["m", "abc"],
      "title \u00A0abc\nA -> B : m"                        => ["m", "abc"],
      "title \u2003abc\nA -> B : m"                        => ["m", "\u2003abc"],
    }.each do |src, expected|
      {src, texts.call(src)}.should eq({src, expected})
    end
    # Not a divider once its closing `==` is followed by U+2003, and not a
    # closer once `end ref` is: the block never closes (T164). A U+00A0 in
    # either place is trimmed with the line on 1.2026.10, so the divider
    # is one and the block closes (1.2026.8 refused both; plan 1354, M6).
    ["A -> B : m\n== abc ==\u2003", "A -> B : m\nref over A\nabc\nend ref\u2003"].each do |src|
      d = PlantUML.parse(framed(src))
      {src, d.renderable?, d.unsupported.first?.try(&.line_number)}.should eq({src, false, 5})
    end
    ["A -> B : m\n== abc ==\u00A0", "A -> B : m\nnote over A\nabc\nend note\u00A0"].each do |src|
      d = PlantUML.parse(framed(src))
      {src, d.renderable?}.should eq({src, true})
    end
  end

  # A label made only of a space Java keeps (U+3000) is a label, and Java
  # decides emptiness, not Crystal's Unicode `blank?`: 1.2026.8 draws
  # `group <U+3000>` with U+3000 as its label, `loop <U+3000>`'s guard as
  # `[<U+3000>]`, and U+3000 as a message's and a return's label. A final
  # U+0085 is invisible to the pattern, but the space before it is not, so
  # `alt <U+0085>` and `else <U+0085>` match an empty comment and draw a
  # `[]` guard; `alt<U+0085>` has no space and no guard, and an empty
  # `group` label draws the keyword. An empty message label is the same
  # picture as none (77x121, like `A -> B :` and `A -> B`). Measured on
  # 1.2026.8 by lane-puml-glyphs, 2026-11-06 (pop25013 ws/364, ws/414,
  # ws/439; plantuml.burl note 44).
  it "D29: a label of only a space Java keeps is kept, and a final line break leaves an empty guard (lane-puml-glyphs)" do
    texts = ->(src : String) {
      PlantUML.parse(framed(src)).elements.compact_map do |e|
        case e
        when PlantUML::Message    then e.label
        when PlantUML::GroupStart then e.label
        when PlantUML::GroupElse  then e.label
        when PlantUML::Return     then e.label
        end
      end
    }
    {
      "A -> B : 　"                                           => ["　"],
      "A -> B : m\nactivate B\nreturn 　"                     => ["m", "　"],
      "group 　\nA -> B : m\nend"                             => ["　", "m"],
      "alt 　\nA -> B : m\nend"                               => ["　", "m"],
      "loop 　\nA -> B : m\nend"                              => ["　", "m"],
      "alt \u0085\nA -> B : m\nelse \u0085\nB -> A : r\nend" => ["", "m", "", "r"],
      "loop \u0085\nA -> B : m\nend"                         => ["", "m"],
      "alt\u0085\nA -> B : m\nend"                           => ["m"],
      "group \u0085\nA -> B : m\nend"                        => ["m"],
      "A -> B : \u0085"                                      => [] of String,
      "A -> B :"                                             => [] of String,
    }.each do |src, expected|
      {src, texts.call(src)}.should eq({src, expected})
    end
  end

  # T165: Crystal's `\s` is Unicode's (PCRE2 with UCP), Java's ASCII; the
  # parser's patterns now spell Java's `\s` plus U+00A0. One command per
  # family, each with U+2003 (refused by the oracle) and U+00A0 (taken,
  # where the oracle takes it) after its last word.
  it "D29: a command's whitespace is Java's and U+00A0, never U+2003 or a line break (T165)" do
    [
      "activate A\u2003", "activate A\nA -> B : m\ndeactivate A\u2003", "A -> B : m\ndestroy B\u2003",
      "autonumber\u2003\nA -> B : m", "participant C\u2003", "alt\u2003\nA -> B : m\nend",
      "participant \u0085C", "participant \u2028C", "actor \u2029C",
      "A -> B : m\nactivate\u2003A",
    ].each do |src|
      d = PlantUML.parse(framed(src))
      {src, d.renderable?}.should eq({src, false})
    end
    [
      "activate A\u00A0", "activate A\nA -> B : m\ndeactivate A\u00A0", "A -> B : m\ndestroy B\u00A0",
      "autonumber\u00A0\nA -> B : m", "participant C\u00A0", "alt\u00A0\nA -> B : m\nend",
      "participant C\u0085", "skinparam sequenceMessageAlign center\u2003",
    ].each do |src|
      d = PlantUML.parse(framed(src))
      {src, d.renderable?}.should eq({src, true})
    end
  end

  # burl-ff's item 9: a command with a bare `[%s]+` between its words is
  # not tried on a line whose only whitespace is U+000B (T166).
  it "D30: U+000B alone between a command's words is refused where the oracle does not try the command (T166)" do
    [
      "participant\vC", "actor\vC", "participant\v\"Long\"\vas\vL", "activate\vA", "activate A\nA -> B : m\ndeactivate\vA",
      "create\vC\nA -> C : c", "autoactivate\von", "autonumber\nautonumber\vstop", "autonumber 1.1\nautonumber\vinc\vA",
      "hide\vunlinked", "show\vunlinked", "hide\vcircle", "skinparam\vmaxMessageSize\v50", "scale\v2", "!pragma\vteoz\vtrue",
      "note\vover\vA\nbody\nend note", "note\vover\vA,B:x", "note\vleft\vof\vA:n", "ref\vover\vA:r",
    ].each do |src|
      d = PlantUML.parse(framed(src))
      {src, d.unsupported.any?(&.message.to_s.includes?("U+000B is the only whitespace"))}.should eq({src, true})
    end
    [
      "participant\vA as B", "skinparam\vmaxMessageSize 50", "activate\vA #red", "note\vover\vA : n",
      "alt\va\nA -> B : x\nend", "box\v\"b\"\nparticipant C\nend box", "hide\vfootbox", "title\vT", "autonumber\v10",
    ].each do |src|
      d = PlantUML.parse(framed(src))
      {src, d.renderable?}.should eq({src, true})
    end
  end
end

# G8a, T167 and T168: the oracle gives a line to the first command that
# accepts it, and `CommandArrow` is ahead of every command but the
# headings, the common ones, `activate`/`deactivate`/`destroy`/`create X`
# and the declarations.
describe "area 03: which command wins (G8a)" do
  it "G8a: a line the message grammar matches is a message, whatever keyword starts it (T167)" do
    {
      "alt x-y"         => {"alt", "y"},
      "group x->y"      => {"group", "y"},
      "end x-y"         => {"end", "y"},
      "note x-y"        => {"note", "y"},
      "ref x-y"         => {"ref", "y"},
      "box x-y"         => {"box", "y"},
      "newpage x-y"     => {"newpage", "y"},
      "return x-y"      => {"return", "y"},
      "activate x-y"    => {"activate", "y"},
      "hide x-y"        => {"hide", "y"},
      "participant x-y" => {"participant", "y"},
      "alt -> y : m"    => {"alt", "y"},
      "...d->e..."      => {"...d", "e..."},
      "... x-y..."      => {"...", "y..."},
    }.each do |line, ends|
      d = PlantUML.parse(framed(line))
      {line, d.unsupported.map(&.message), d.messages.last.try { |m| {m.from, m.to} }}.should eq({line, [] of String, ends})
    end
  end

  it "G8a: alt x-y opens no group, so its end is refused, as the oracle refuses it (T167)" do
    d = PlantUML.parse(framed("alt x-y\nA -> B : m\nend"))
    d.elements.any?(PlantUML::GroupStart).should be_false
    d.unsupported.map { |u| {u.line_number, u.construct} }.should eq [{6, "end"}]
  end

  it "G8a: a delay that is a headless arrow is no sequence diagram (T167, D8)" do
    ["...d-e...", "...5-10..."].each do |line|
      d = PlantUML.parse(framed(line))
      {line, d.renderable?, d.unsupported.first?.try(&.message.includes?("Illegal sequence arrow"))}.should eq({line, false, true})
    end
  end

  it "G8a: a line the arrow does not match keeps its command (T167)" do
    d = PlantUML.parse(framed("title x-y\nalt a-b\nA -> B : m\nend\nloop 1-2 times\nA -> B : n\nend\n... d - e...\n... x - y ...\n== x-y ==\nnote over A : x-y"))
    d.unsupported.should be_empty
    d.title.should eq "x-y"
    d.elements.compact_map(&.as?(PlantUML::GroupStart)).map(&.label).should eq ["a-b", "1-2 times"]
    d.elements.compact_map { |e| e.as?(PlantUML::Spacer).try(&.text) }.should eq [" d - e", " x - y "]
    d.messages.map { |m| {m.from, m.to} }.uniq.should eq [{"A", "B"}]
  end

  it "G8a: `activate`, `participant` and the other commands ahead of the arrow keep a line it also matches (T167)" do
    d = PlantUML.parse(framed("title x -> y\nA -> B ++ : m\ndeactivate B"))
    d.unsupported.should be_empty
    d.title.should eq "x -> y"
    d.messages.size.should eq 1
  end

  it "T168: return -- deactivates a participant named return, as CommandActivate2 comes first" do
    d = PlantUML.parse(framed("A -> B ++ : m\nreturn --"))
    d.unsupported.should be_empty
    d.elements.compact_map(&.as?(PlantUML::Lifeline)).map { |l| {l.target, l.action} }.should eq [{"return", PlantUML::Lifeline::Action::Deactivate}]
    d.elements.any?(PlantUML::Return).should be_false
  end
end
