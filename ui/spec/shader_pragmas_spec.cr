require "./spec_helper"
require "../src/burl_ui/shader_pragmas"

# Review 2045 item 3 B: what a shader is made for, in a `// burl: for` line
# of its own. Pure, so specced here.
describe Burl::UI::ShaderPragmas do
  pragmas = Burl::UI::ShaderPragmas

  it "reads no use from a source that declares none, or from no source" do
    pragmas.uses("#version 330\nvoid main() {}\n").should be_empty
    pragmas.uses(nil).should be_empty
  end

  it "reads one use" do
    pragmas.uses("#version 330\n// burl: for edges\n").should eq ["edges"]
  end

  it "reads several uses on one line, by comma or blank, and across lines" do
    pragmas.uses("// burl: for edges, stickers\n").should eq ["edges", "stickers"]
    pragmas.uses("//burl:for stickers edges\n").should eq ["stickers", "edges"]
    pragmas.uses("// burl: for edges\n// burl: for stickers\n// burl: for edges\n").should eq ["edges", "stickers"]
  end

  it "keeps a use word it does not know, and does not refuse the shader for it" do
    pragmas.uses("// burl: for ground, edges\n").should eq ["ground", "edges"]
  end

  it "ignores a for that is not a line of its own" do
    pragmas.uses("float x = 1.0; // burl: for edges\n").should be_empty
    pragmas.uses("// burl: duration 1.4\n").should be_empty
  end

  it "offers a shader to a picker for its own use, and one that declares nothing to every picker" do
    pragmas.offered?("// burl: for stickers\n", "stickers").should be_true
    pragmas.offered?("// burl: for stickers\n", "edges").should be_false
    pragmas.offered?("// burl: for edges, stickers\n", "edges").should be_true
    pragmas.offered?("void main() {}\n", "edges").should be_true
    pragmas.offered?("void main() {}\n", "stickers").should be_true
  end

  it "does not offer a shader that names only a use this burl does not know" do
    pragmas.offered?("// burl: for ground\n", "edges").should be_false
    pragmas.offered?("// burl: for ground\n", "stickers").should be_false
  end
end

# REVIEW 1947 B: how far an edge shader paints past its line.
describe "Burl::UI::ShaderPragmas.reach" do
  pragmas = Burl::UI::ShaderPragmas

  it "is 0 without the line, or without a source" do
    pragmas.reach("void main() {}\n").should eq 0
    pragmas.reach(nil).should eq 0
  end

  it "reads the pixels a shader declares" do
    pragmas.reach("// burl: for edges\n// burl: reach 64\n").should eq 64
    pragmas.reach("//burl:reach 0\n").should eq 0
  end

  it "clamps to REACH_MAX, a number too long to read included" do
    pragmas.reach("// burl: reach 200\n").should eq Burl::UI::ShaderPragmas::REACH_MAX
    pragmas.reach("// burl: reach 99999999999999999999\n").should eq Burl::UI::ShaderPragmas::REACH_MAX
  end

  it "ignores a reach that is not a line of its own, or not a whole number" do
    pragmas.reach("float r = 1.0; // burl: reach 64\n").should eq 0
    pragmas.reach("// burl: reach -4\n").should eq 0
    pragmas.reach("// burl: reach 6.5\n").should eq 0
  end
end
