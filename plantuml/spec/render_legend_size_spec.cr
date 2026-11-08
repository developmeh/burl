require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./render_c4_sprite_spec"

# A `<size:N>` run in a legend table's cell no larger than the cell, as
# C4's `SHOW_LEGEND` writes `<size:10>(last line color, dashed)</size>`
# for a tag's legend row, drawn as 1.2026.8 draws it (formal-spec 11 S21,
# T21): at its own size, on the line's descent, the row unchanged. Each
# fixture is 1.2026.8's own SVG (`o8/lsize-*`, recorded 2026-11-08, the jar
# at `149874a` under the oracle's fonts), compared as
# `render_c4_sprite_spec` compares a page, so that the C4 sources' sprites
# are compared too.
describe "a <size> run in a legend table's cell" do
  %w(size10 size12 size14 alone first text-after two-rows colour fill c4-async-row
    c4-show-legend-reltag c4-c-tags default10-size12 default10-size8).each do |file|
    it "draws lsize-#{file} as 1.2026.8 does" do
      C4SpriteSpec.difference("lsize-#{file}").should be_nil
    end
  end

  # The cell's size is the legend's, 14 whatever `defaultFontSize` says
  # (`default10-*`), and `legendFontSize`, which would move it, is refused.
  it "refuses a <size> larger than the cell, by name" do
    expect_raises(PlantUML::Render::Refused, "a <size> larger than its legend table cell") do
      C4SpriteSpec.svg("@startuml\nparticipant a\na -> a : m\nlegend right\n|a <size:15>b</size> |\nendlegend\n@enduml\n")
    end
  end

  # burl-support-2's sweep, `|text <size:N>sized</size> tail |` for N from 1
  # to 14 (its scratchpad `e4/keep`; 11 and 13 were not kept). From 8 up
  # the run sits on the line's descent and is drawn; from 7 down the jar
  # draws it higher, top-aligned, which is refused (11 S21).
  %w(s8 s9 s10 s12 s14).each do |file|
    it "draws lsize-support-#{file} as 1.2026.8 does" do
      C4SpriteSpec.difference("lsize-support-#{file}").should be_nil
    end
  end

  %w(s1 s2 s3 s4 s5 s6 s7).each do |file|
    it "refuses lsize-support-#{file}, whose run 1.2026.8 draws above its descent, by name" do
      expect_raises(PlantUML::Render::Refused, "a <size> too small for its legend table cell") do
        C4SpriteSpec.svg(File.read(C4SpriteSpec::DIR / "lsize-support-#{file}.puml"))
      end
    end
  end
end
