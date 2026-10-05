require "./spec_helper"

# The numbering fold's formatter and visible text, where no scenario in
# 06-autonumber.feature reaches. Each expected text is the oracle's
# (06-autonumber.md, T46 and T47); each refusal names its feature.
private def numbering_text(pattern : String, value = 7) : String
  PlantUML::AutonumberFold::Number.new(value, nil, pattern).text
end

describe PlantUML::AutonumberFold do
  describe "Number#text" do
    # T47: the tags the oracle draws as styling only.
    {
      "<u>0</u>"                  => "7",
      "<i>0</i>"                  => "7",
      "<s>0</s>"                  => "7",
      "<color:red>0</color>"      => "7",
      "<back:yellow>0</back>"     => "7",
      "<&star>0"                  => "7",
      "<b>0</b>"                  => "7",
      "<font color=blue>0</font>" => "7",
      "\\\\0"                     => "\\\\7",
      "x&y 0"                     => "x&y 7",
      "[0]"                       => "[7]",
      # T47 and T48: shapes the oracle draws as their own characters.
      "[0]~"      => "[7]~",
      "0 ~ x"     => "7 ~ x",
      "~a0"       => "~a7",
      "~10"       => "~17",
      "~0"        => "~7",
      "x~y0"      => "x~y7",
      "~~0"       => "~~7",
      "0~~"       => "7~~",
      "'^^'0'^^'" => "^^7^^",
      "',,'0',,'" => ",,7,,",
      "'%'0"      => "%7",
      "'&#x41;'0" => "&#x41;7",
      "a\\nb0"    => "a\\nb7",
      "\\x0"      => "\\x7",
      "0>>"       => "7>>",
      ">0"        => ">7",
      "<0"        => "<7",
      "0<"        => "7<",
      "[[0"       => "[[7",
      "<b>[0]"    => "[7]",
      "0 = x"     => "7 = x",
      "0*"        => "7*",
      "x*y0"      => "x*y7",
      "x|y0"      => "x|y7",
      # T49: nested and unclosed openers, and a pair with text inside.
      "<b><b>0"         => "7",
      "<b><u>0</u></b>" => "7",
      "<b>x</b>0"       => "x7",
    }.each do |pattern, drawn|
      it "draws #{pattern.inspect} as #{drawn.inspect}, as the oracle does" do
        numbering_text(pattern).should eq(drawn)
      end
    end

    # T47 and T48: shapes the oracle draws differently from their
    # characters.
    {
      "--0--"     => "creole --",
      "~~0~~"     => "creole ~~",
      "~[0]"      => "creole ~ escape",
      "~**0**"    => "creole **",
      "~<b>0"     => "creole ~ escape",
      "=0"        => "creole heading =",
      "==0=="     => "creole heading =",
      "*0"        => "creole list *",
      "* 0"       => "creole list *",
      "|0|"       => "creole table |",
      "'..'0'..'" => "creole line ..",
      "'&#65;'0"  => "creole entity &...;",
      "\\t0"      => "creole backslash \\t",
      "[[0]]"     => "creole link [[",
      # T49: a closer with nothing drawn inside an open tag of its name.
      # The oracle draws most of these literally; it drops the empty
      # `color` and `size` pairs, and those are refused all the same.
      "</b>0"                => "creole </b>",
      "0</b>"                => "creole </b>",
      "<b>0</b></b>"         => "creole </b>",
      "<b>0</b>x</b>"        => "creole </b>",
      "<u>0</u></u>"         => "creole </u>",
      "</color>0"            => "creole </color>",
      "</font>0"             => "creole </font>",
      "0<b></b>"             => "creole </b>",
      "<b></b>0"             => "creole </b>",
      "<u></u>0"             => "creole </u>",
      "<i></i>0"             => "creole </i>",
      "<s></s>0"             => "creole </s>",
      "<back:red></back>0"   => "creole </back>",
      "<color:red></color>0" => "creole </color>",
      "<size:12></size>0"    => "creole </size>",
      "<<0>>"                => "creole <<",
      "<0>"                  => "creole tag <7>",
      "<x>0"                 => "creole tag <x>",
      "0<x>"                 => "creole tag <x>",
      "**0**"                => "creole **",
      "//0//"                => "creole //",
      "__0__"                => "creole __",
      "'#'0"                 => "creole numbered list #",
    }.each do |pattern, feature|
      it "refuses #{pattern.inspect} by name (#{feature})" do
        error = expect_raises(PlantUML::AutonumberFold::NotImplemented) { numbering_text(pattern) }
        error.message.to_s.should start_with("not implemented: #{feature} ")
      end
    end
  end

  describe ".fold" do
    # The fold end to end, over one stream with every action and a
    # return (06-autonumber.md, *The numbering fold*; T3, T5, T6, T8,
    # T16). CONFORMANCE.md cites it.
    it "numbers each message and return by folding the autonumber commands over the element stream" do
      d = PlantUML.parse(<<-PUML)
        @startuml
        autonumber 10 5
        A -> B : one
        return back
        autonumber stop
        A -> B : off
        autonumber resume 1
        A -> B : on
        autonumber 1.1
        A -> B : dotted
        autonumber inc A
        A -> B : bumped
        @enduml
        PUML
      d.renderable?.should be_true
      numbers = PlantUML::AutonumberFold.fold(d)
      drawn = d.elements.map_with_index { |el, i| {el.source.strip, numbers[i]?.try(&.markup)} }
      drawn.select { |_, n| n }.should eq([
        {"A -> B : one", "<b>10</b>"},
        {"return back", "<b>15</b>"},
        {"A -> B : on", "<b>20</b>"},
        {"A -> B : dotted", "<b>1.1</b>"},
        {"A -> B : bumped", "<b>2.1</b>"},
      ])
      numbers.size.should eq(5)
    end
  end

  describe ".format" do
    it "puts the minus before the prefix, outside the bold (T46 a)" do
      PlantUML::AutonumberFold.format("<b>0</b>", Int32::MIN).should eq("-<b>2147483648</b>")
    end

    it "ignores a negative subpattern for a non-negative value (T24 `0;(0)`)" do
      PlantUML::AutonumberFold.format("0;(0)", 5).should eq("5")
    end

    it "refuses a negative value under a negative subpattern by name (T46 b)" do
      error = expect_raises(PlantUML::AutonumberFold::NotImplemented) do
        PlantUML::AutonumberFold.format("0;(0)", -5)
      end
      error.message.to_s.should start_with("not implemented: negative subpattern ;")
    end
  end
end
