require "./spec_helper"
require "../src/plantuml/source_text"

# What 1.2026.3 (208af3a) drew for `A -> B : x<bytes>y`, read off its
# SVG text on 2026-10-11: Java's UTF-8 decoder, malformed input replaced.
# Each row was also drawn by the shard, in pipe and file mode, and its
# SVG (under teoz) and text art matched the oracle's.
module SourceTextSpec
  F = "�"

  CASES = {
    "ED A0 80"          => "x#{F}y", # a surrogate: one U+FFFD for three bytes
    "ED BF BF"          => "x#{F}y",
    "ED A0 80 ED B0 80" => "x#{F}#{F}y", # a surrogate pair written as CESU-8
    "FF"                => "x#{F}y",
    "FE"                => "x#{F}y",
    "C3"                => "x#{F}y", # the lead alone; `y` survives
    "C0 80"             => "x#{F}#{F}y",
    "C1 BF"             => "x#{F}#{F}y",
    "E0 80 80"          => "x#{F}#{F}#{F}y",
    "E0 9F BF"          => "x#{F}#{F}#{F}y",
    "E2 82"             => "x#{F}y",
    "E2 28 A1"          => "x#{F}(#{F}y",
    "E2 82 82 82"       => "x₂#{F}y",
    "F0 80 80 80"       => "x#{F}#{F}#{F}#{F}y",
    "F0 9F 98"          => "x#{F}y",
    "F0 9F 98 41"       => "x#{F}Ay",
    "F4 90 80 80"       => "x#{F}#{F}#{F}#{F}y",
    "F5 80 80 80"       => "x#{F}#{F}#{F}#{F}y",
    "F8 88 80 80 80"    => "x#{F}#{F}#{F}#{F}#{F}y",
    "80"                => "x#{F}y",
    "BF BF"             => "x#{F}#{F}y",
  }

  def self.bytes(hex : String) : Bytes
    Bytes.new(hex.split.size) { |i| hex.split[i].to_u8(16) }
  end

  def self.labelled(hex : String, tail = "y") : Bytes
    io = IO::Memory.new
    io << "x"
    io.write(bytes(hex))
    io << tail
    io.to_slice
  end
end

describe PlantUML::SourceText do
  it "decodes each malformed sequence as 1.2026.3 drew it" do
    SourceTextSpec::CASES.each do |hex, drawn|
      {hex, PlantUML::SourceText.decode(SourceTextSpec.labelled(hex))}.should eq({hex, drawn})
    end
  end

  it "takes what is left of a sequence cut off by the end of input as one U+FFFD" do
    # Measured unframed under `!pragma teoz true`, the bytes last in stdin.
    {"E2 82" => "x�", "F0 9F 98" => "x�", "ED A0" => "x�", "F4 90" => "x��",
    # F5-F7 lead nothing in UTF-8: one U+FFFD each, before any length
    # test (burl-ff's JDK 21 fuzz, 2026-10-14; these four re-measured
    # through 1.2026.3 -tutxt -pipe the same day).
     "F5 80" => "x��", "F7 BF BF" => "x���", "F6" => "x�", "F5 80 80" => "x���"}.each do |hex, drawn|
      {hex, PlantUML::SourceText.decode(SourceTextSpec.labelled(hex, ""))}.should eq({hex, drawn})
    end
  end

  it "leaves valid text as it is, a leading BOM included" do
    s = "﻿@startuml\nA -> B : héllo \u{1F600}\n@enduml\n"
    PlantUML::SourceText.decode(s.to_slice).should eq(s)
  end

  it "keeps a leading BOM as U+FEFF when the text after it is malformed" do
    PlantUML::SourceText.decode(SourceTextSpec.bytes("EF BB BF 41 FF 42")).should eq("\u{FEFF}A\u{FFFD}B")
  end

  it "yields valid UTF-8 for every input, so no regex downstream can fail on it" do
    rng = Random.new(318)
    500.times do
      b = Bytes.new(rng.rand(1..24)) { rng.rand(0x70..0xFF).to_u8 }
      {b, PlantUML::SourceText.decode(b).valid_encoding?}.should eq({b, true})
    end
  end
end
