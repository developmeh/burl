require "./spec_helper"
require "../src/plantuml/render"

# `Render::BlockCreole` on its own (formal-spec 15 S20): a note's block
# creole sized and drawn, apart from any layout that calls it. Activity
# notes draw it (activity_spec's probe-n1 to -n4, web-beta-36); a sequence
# note still refuses it.
module BlockCreoleSpec
  M = PlantUML::Render::TableMeasure.default

  def self.block(lines : Array(String)) : PlantUML::Render::BlockCreole::Block
    PlantUML::Render::BlockCreole.lay(lines, 13.0, M) { |l| PlantUML::Render::Creole.pieces(l, 13.0, "note", 1) }
  end
end

describe PlantUML::Render::BlockCreole do
  it "sizes a separator row 10 by 10, a bullet row 12 wider than its text, and a text row as its text" do
    b = BlockCreoleSpec.block(["x", "----", "* x", "===="])
    text = b.rows[0]
    b.rows.map(&.kind).should eq([PlantUML::Render::BlockCreole::Kind::Text, PlantUML::Render::BlockCreole::Kind::Rule,
                                  PlantUML::Render::BlockCreole::Kind::Bullet, PlantUML::Render::BlockCreole::Kind::Double])
    b.rows[1].width.should eq(10.0)
    b.rows[1].height.should eq(10.0)
    b.rows[2].width.should be_close(text.width + 12, 1e-9)
    b.rows[2].height.should eq(text.height)
    b.height.should be_close(2 * text.height + 20, 1e-9)
  end

  it "draws row by row: a rule 5 down its row, a double rule's second 2 below, a bullet's dot before its text" do
    b = BlockCreoleSpec.block(["* one", "----", "===="])
    items = PlantUML::Render::BlockCreole.draw(b, 100.0, 50.0, BlockCreoleSpec::M)
    dot = items[0].as(PlantUML::Render::BlockCreole::Dot)
    h = b.rows[0].height
    dot.cx.should eq(105.5)
    dot.cy.should be_close(50 + h - 7.5, 1e-9)
    dot.r.should eq(2.5)
    items[1].as(PlantUML::Render::TextRun).x.should eq(112.0)
    items[2..].map(&.as(PlantUML::Render::BlockCreole::RuleAt).y).should eq([50 + h + 5, 50 + h + 15, 50 + h + 17])
  end

  it "names what it draws and what it refuses" do
    PlantUML::Render::BlockCreole.block?(["a", "----"]).should be_true
    PlantUML::Render::BlockCreole.block?(["a", "b"]).should be_false
    ["....", "____", "** two", "# one", "| a | b |"].each do |l|
      PlantUML::Render::BlockCreole.refused(["a", l]).should eq(l)
    end
    PlantUML::Render::BlockCreole.refused(["* one", "----", "===="]).should be_nil
  end
end
