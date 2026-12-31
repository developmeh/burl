require "./spec_helper"
require "../src/burl_ui/markdown"

# TABLE-POSITIONS: a click and a copy in the reading view go by each text
# node's range in the source. In text directly above a table cmark gives
# none, or the first line's.

# Each text node's {literal, what its range covers}.
private def tl_covered(node : Burl::UI::Markdown::Node, source : String,
                       into = [] of {String, String}) : Array({String, String})
  if node.type.text?
    covered = node.source_start < 0 ? "" : source[node.source_start...node.source_end]
    into << {node.literal, covered}
  end
  node.children.each { |child| tl_covered(child, source, into) }
  into
end

describe "the window's parser, on text directly above a table" do
  {
    "one line"                  => "lead words",
    "two lines"                 => "a first line\nthe second *line* here",
    "three, after another text" => "one\ntwo\nthree",
  }.each do |what, lead|
    it "gives each text its own characters: #{what}" do
      source = "intro\n\n#{lead}\n| Bed |\n| --- |\n| north |"
      found = tl_covered(Burl::UI::Markdown.parse(source), source)
      found.map { |(_, covered)| covered }.should eq found.map { |(literal, _)| literal }
    end
  end
end
