require "./spec_helper"
require "digest/sha256"

# The bundled C4-PlantUML (`stdlib/c4`, formal-spec 09 S12): every file is
# the one `PROVENANCE.md` names, byte for byte, and nothing is there that
# it does not name (burl-fb, 2026-10-15: "a check that recomputes those
# sha256s against the committed files, so a later edit can't drift
# silently").
module StdlibSpec
  DIR = Path[__DIR__, "..", "stdlib", "c4"]

  # Each row of the provenance table: the bundled file and its sha256.
  def self.listed : Hash(String, String)
    rows = {} of String => String
    File.read(DIR / "PROVENANCE.md").each_line do |l|
      next unless m = /\A\| `([^`]+)` \| `([0-9a-f]{64})` \|/.match(l)
      rows[m[1]] = m[2]
    end
    rows
  end

  def self.sha256(bytes : Bytes) : String
    Digest::SHA256.hexdigest(bytes)
  end
end

describe "the bundled C4-PlantUML" do
  it "lists the five files of the C4_Sequence chain, c4_dynamic, c4_deployment and the licence" do
    StdlibSpec.listed.keys.sort.should eq(%w(LICENSE c4.puml c4_component.puml c4_container.puml c4_context.puml c4_deployment.puml c4_dynamic.puml c4_sequence.puml))
  end

  it "holds every listed file byte for byte as PROVENANCE.md hashes it" do
    StdlibSpec.listed.each do |file, sha|
      {file, StdlibSpec.sha256(File.read(StdlibSpec::DIR / file).to_slice)}.should eq({file, sha})
    end
  end

  it "holds nothing PROVENANCE.md does not name" do
    present = Dir.children(StdlibSpec::DIR.to_s).reject(&.==("PROVENANCE.md")).sort
    present.should eq(StdlibSpec.listed.keys.sort)
  end

  # The control: the comparison sees a one-byte change.
  it "would see a one-byte edit" do
    bytes = File.read(StdlibSpec::DIR / "c4_sequence.puml").to_slice.dup
    bytes[bytes.size - 1] = bytes[bytes.size - 1] ^ 1_u8
    StdlibSpec.sha256(bytes).should_not eq(StdlibSpec.listed["c4_sequence.puml"])
  end
end
