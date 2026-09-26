require "./spec_helper"

# Area 06, formal-spec/06-autonumber.md: one example per row of its
# *Where burl differs* table that the parser now agrees with the oracle
# on. Each names the row (Dn, or area 09's Nn) and the transcript (Tn)
# the expected value was read off.

private def parse(source : String)
  PlantUML.parse("@startuml\n#{source}\n@enduml")
end

# The one element the source's single autonumber line became.
private def autonumber(line : String) : PlantUML::Autonumber
  el = parse(line).elements.first
  el.as?(PlantUML::Autonumber) || fail "#{line.inspect} became #{el.class}: #{el.as?(PlantUML::Unsupported).try(&.message)}"
end

# The refusal the source's line `n` (1-based, @startuml is line 1) became.
private def refusal(source : String, n : Int32) : PlantUML::Unsupported
  d = parse(source)
  el = d.elements.find { |e| e.line_number == n }
  el.as?(PlantUML::Unsupported) || fail "line #{n} became #{el.class}, not a refusal"
end

describe "autonumber (06)" do
  describe "N3: an out-of-range number" do
    it "refuses a step too large for the oracle's int, and returns (T84)" do
      u = refusal("autonumber 1 99999999999\nAlice -> Bob : hi", 2)
      u.construct.should eq "autonumber"
      u.reason.should eq PlantUML::Unsupported::Reason::OutOfScope
      u.detail.not_nil!.should contain "99999999999"
    end

    it "refuses a start or a dotted component past 2147483647, and keeps 2147483647" do
      refusal("autonumber 2147483648\nA -> B : one", 2).construct.should eq "autonumber"
      refusal("autonumber 1.99999999999\nA -> B : one", 2).construct.should eq "autonumber"
      autonumber("autonumber 1 2147483647").increment.should eq Int32::MAX
    end

    it "refuses a resume increment too large for the oracle's int" do
      refusal("autonumber\nautonumber resume 99999999999\nA -> B : one", 3)
        .construct.should eq "autonumber resume"
    end
  end

  describe "D1-D3: resume" do
    it "reads resume M as a resume with increment M, not a restart (D1, T6)" do
      a = autonumber("autonumber resume 3")
      a.action.should eq PlantUML::Autonumber::Action::Resume
      a.increment.should eq 3
      a.start.should be_nil
      a.components.should be_nil
    end

    it "reads resume \"F\" as a resume with format F (D2, T7)" do
      a = autonumber(%(autonumber resume "<u>(0)"))
      a.action.should eq PlantUML::Autonumber::Action::Resume
      a.format.should eq "<u>(0)"
      a.increment.should be_nil
    end

    it "reads resume M \"F\" as both (D3, T7)" do
      a = autonumber(%(autonumber resume 5 "<i>#"))
      a.action.should eq PlantUML::Autonumber::Action::Resume
      {a.increment, a.format}.should eq({5, "<i>#"})
    end
  end

  describe "D4: inc" do
    it "reads inc with no letter as an Inc with no component (T8)" do
      d = parse("autonumber 1.1\nautonumber inc")
      a = d.elements[1].as(PlantUML::Autonumber)
      a.action.should eq PlantUML::Autonumber::Action::Inc
      a.component.should be_nil
    end

    it "reads inc's letter as a 0-based component, whatever its case (T8, T32)" do
      d = parse("autonumber 1.1.1\nautonumber inc B\nautonumber INC a")
      d.elements[1].as(PlantUML::Autonumber).component.should eq 1
      d.elements[2].as(PlantUML::Autonumber).component.should eq 0
    end
  end

  describe "D5: a dotted start" do
    it "reads 1.1.1 as one start of three components, no step (T8)" do
      a = autonumber("autonumber 1.1.1")
      {a.start, a.components, a.separators, a.increment}.should eq({nil, [1, 1, 1], [".", "."], nil})
      a.dotted?.should be_true
      a.start_number.should eq "1.1.1"
    end

    it "keeps separators other than the dot (T11)" do
      autonumber("autonumber 1-2").separators.should eq ["-"]
      autonumber("autonumber 1/2/3").start_number.should eq "1/2/3"
      autonumber("autonumber 1..2").separators.should eq [".."]
      autonumber("autonumber 1)2").start_number.should eq "1)2"
    end

    it "drops leading zeros in each component (T14, T15)" do
      autonumber("autonumber 01.02").start_number.should eq "1.2"
      a = autonumber("autonumber 010")
      {a.start, a.components, a.dotted?}.should eq({10, [10], false})
    end

    it "reads a dotted start with a step and a format (T12)" do
      a = autonumber(%(autonumber 1.1 5 "<u>[000]"))
      {a.components, a.increment, a.format}.should eq({[1, 1], 5, "<u>[000]"})
    end
  end

  describe "D6: no space before the start" do
    it "reads autonumber10 as a start at 10 (T34)" do
      autonumber("autonumber10").start.should eq 10
    end

    it "still reads autonumberX -> B as something other than an autonumber" do
      parse("autonumberX -> B : x").elements.first.should_not be_a PlantUML::Autonumber
    end
  end

  describe "D16: a participant named autonumber" do
    it "reads autonumber -> B : x as a message from a participant autonumber (probe p16)" do
      d = parse("autonumber -> B : x\nautonumber2 -> B : y")
      d.messages.map { |m| {m.from, m.to, m.label} }.should eq [{"autonumber", "B", "x"}, {"autonumber2", "B", "y"}]
      d.renderable?.should be_true
    end
  end

  describe "D7: the lines the oracle rejects (T35)" do
    {
      %(autonumber"0")                                  => {2, "autonumber"},
      %(autonumber 1 1 1)                               => {2, "autonumber"},
      %(autonumber stop now)                            => {2, "autonumber stop"},
      "autonumber\nautonumber stop\nautonumber resume5" => {4, "autonumber resume"},
      %(autonumber 1a)                                  => {2, "autonumber"},
      %(autonumber 1.)                                  => {2, "autonumber"},
      %(autonumber 1 '0')                               => {2, "autonumber"},
      %(autonumber 1 "")                                => {2, "autonumber"},
      "autonumber 1.1\nautonumber inc AB"               => {3, "autonumber inc"},
      "autonumber 1.1\nautonumber inc 1"                => {3, "autonumber inc"},
      "autonumber abc"                                  => {2, "autonumber"},
    }.each do |source, (line, construct)|
      it "refuses #{source.lines.last.inspect} by name, OutOfScope" do
        d = parse("#{source}\nA -> B : one")
        d.renderable?.should be_false
        u = refusal("#{source}\nA -> B : one", line)
        u.construct.should eq construct
        u.reason.should eq PlantUML::Unsupported::Reason::OutOfScope
      end
    end
  end

  describe "D8: the quote characters" do
    it "reads typographic quotes as format quotes, matched or not (T4)" do
      a = autonumber("autonumber 1 “[0]”")
      {a.start, a.increment, a.format}.should eq({1, nil, "[0]"})
      autonumber(%(autonumber "<b>x0”)).format.should eq "<b>x0"
      autonumber("autonumber \u{E121}0\u{E121}").format.should eq "0"
    end
  end

  describe "D9: an invalid DecimalFormat pattern" do
    it "refuses the line naming the pattern, like the oracle's Error in pattern (T36)" do
      u = refusal(%(autonumber 1 "0.0.0"\nA -> B : one), 2)
      u.construct.should eq "autonumber"
      u.detail.not_nil!.should contain "Error in pattern : 0.0.0"
      refusal(%(autonumber 1 "0 #"\nA -> B : one), 2).detail.not_nil!.should contain "Malformed pattern"
    end

    it "refuses an invalid pattern on a resume too (T36c)" do
      u = refusal(%(autonumber\nA -> B : one\nautonumber stop\nautonumber resume "0 #"\nA -> B : two), 5)
      u.construct.should eq "autonumber resume"
    end

    it "gives the JDK's own message for each way a pattern is refused (T25)" do
      {
        "0 #"     => %(Malformed pattern "0 #"),
        "0.0.0"   => %(Multiple decimal separators in pattern "0.0.0"),
        "#0#"     => %(Malformed pattern "#0#"),
        "0'"      => %(Malformed pattern "0'"),
        "0#0"     => %(Unexpected '0' in pattern "0#0"),
        "0%%"     => %(Too many percent/per mille characters in pattern "0%%"),
        ";0"      => %(Unquoted special character ';' in pattern ";0"),
        "0E"      => %(Malformed exponential pattern "0E"),
        "0E0.0E0" => %(Multiple exponential symbols in pattern "0E0.0E0"),
        "#,##0,"  => %(Malformed pattern "#,##0,"),
      }.each do |pattern, message|
        PlantUML::DecimalPattern.error(pattern).should eq message
      end
    end

    it "accepts every pattern the format table shows drawn (T24, T25)" do
      ["0", "00", "000", "#", "##", "#0", "[000]", "(0)", "<b>0</b>", "<b>[000]",
       "<u>0", "<i>0", "<s>0", "<font color=red>0", "<color:red>0", "Msg 0:",
       "0 End", "#,##0", "0.00", "0%", "'#'0", "0;(0)", "0E0", "0.", "<size:20>0",
       "<back:yellow>0", "**0**", "0-", "A0", "<b>000</b>", "Step ", "''0",
       "<font color=blue>0</font>", "__0__", "//0//", "<font color=#FF0000>0",
       "<font color='#FF0000'>0", "<size:'20'>0", "0<size:20>", "<b>0</b>.",
       "#,##0.00", "<b>x0"].each do |pattern|
        {pattern, PlantUML::DecimalPattern.error(pattern)}.should eq({pattern, nil})
      end
    end
  end

  describe "D10: resume and inc with no start before them" do
    it "refuses an inc before any start, at the inc (T38)" do
      u = refusal("autonumber inc\nA -> B : one", 2)
      u.construct.should eq "autonumber inc"
      u.reason.should eq PlantUML::Unsupported::Reason::OutOfScope
    end

    it "refuses an inc whose letter is past the last component (T39)" do
      refusal("autonumber 1.1\nA -> B : one\nautonumber inc C\nA -> B : two", 4)
        .construct.should eq "autonumber inc"
      refusal("autonumber 7\nautonumber inc B\nA -> B : one", 3)
        .construct.should eq "autonumber inc"
      parse("participant A\nautonumber 1.1\nautonumber inc B").renderable?.should be_true
    end

    it "refuses a resume before any start when a message follows it (T37)" do
      u = refusal("autonumber resume\nA -> B : one", 2)
      u.construct.should eq "autonumber resume"
      refusal("autonumber stop\nA -> B : one\nautonumber resume 2\nA -> B : two", 4)
        .construct.should eq "autonumber resume"
      refusal("autonumber resume\nreturn", 2).construct.should eq "autonumber resume"
    end

    it "keeps a resume before any start that no numbered message follows" do
      parse("autonumber resume\nnote over A : x").renderable?.should be_true
      parse("autonumber resume\nautonumber stop\nA -> B : one").renderable?.should be_true
      parse("autonumber resume\nautonumber 3\nA -> B : one").renderable?.should be_true
    end
  end

  describe "D11: a signed start" do
    it "refuses autonumber -1, whose line the oracle does not read as sequence syntax (T40)" do
      u = refusal("autonumber -1\nA -> B : one", 2)
      u.construct.should eq "autonumber"
      u.detail.not_nil!.should contain "sequence diagram"
    end
  end
end
