require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./render_c4_sprite_spec"

# A C4 sprite in a legend table's cell, `<$person,scale=.25>` as C4's
# `SHOW_LEGEND` writes it, as 1.2026.8 draws it (formal-spec 11 S20, T20):
# its pixels times its scale times the cell's size over 13, one bilinear
# resample, coloured from the row's fill to its run's colour, beside text
# and inside a `<color>` run. Each fixture is the picture oracle's own SVG
# (`oracle/lsprite-*`, recorded 2026-11-08, the jar at `149874a` under
# the oracle's fonts), compared as `render_c4_sprite_spec` compares a
# page: its shapes and text by geometry, each image by its size, place and
# decoded pixels.
module LegendSpriteSpec
  def self.page(cell : String) : String
    C4SpriteSpec.svg("@startuml\nsprite $person #c4#c4_context:person\nparticipant a\na -> a : m\nlegend right\n#{cell}\nendlegend\n@enduml\n")
  end
end

describe "a C4 sprite in a legend table's cell" do
  %w(c4-show-legend c4-row alone scale-0.3 text-after text-before two-rows).each do |file|
    it "draws lsprite-#{file} as the oracle does" do
      C4SpriteSpec.difference("lsprite-#{file}").should be_nil
    end
  end

  {
    "|<$person,scale=.5> |"                  => "a C4 sprite taller than its legend table row",
    "|<$person> |"                           => "a C4 sprite taller than its legend table row",
    "|<$person,scale=.25,color=red> |"       => "a C4 sprite with a colour, or a scale other than ,scale=N, in a legend",
    "|<$person{scale=.25}> |"                => "a C4 sprite with a colour, or a scale other than ,scale=N, in a legend",
    "|<$person,scale=0> |"                   => "a C4 sprite with a colour, or a scale other than ,scale=N, in a legend",
    "|**<$person,scale=.25>** |"             => "a C4 sprite inside bold, italic, underline or <size> in a legend",
    "|<size:20><$person,scale=.25></size> |" => "a C4 sprite inside bold, italic, underline or <size> in a legend",
  }.each do |cell, name|
    it "refuses #{cell.inspect} by name" do
      expect_raises(PlantUML::Render::Refused, name) { LegendSpriteSpec.page(cell) }
    end
  end

  it "keeps a participant's name to a bare sprite alone on its line" do
    expect_raises(PlantUML::Render::Refused, "a C4 sprite with a colour or a scale in a participant name") do
      C4SpriteSpec.svg("@startuml\nsprite $person #c4#c4_context:person\nparticipant \"<$person,scale=.25>\" as a\na -> a : m\n@enduml\n")
    end
  end
end
