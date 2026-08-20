require "./spec_helper"
require "../src/burl_ui/icon_shaders"

# The shipped diamond (ADR-0023 §3, ticket #122), checked as text.
#
# Everything below is a rule a driver would only tell you about by
# failing at runtime, on a machine with a GPU, in a window: raylib
# prepends nothing to an icon's source, so a missing `#version` line is
# a compile error rather than a default; and a uniform the source does
# not declare resolves to location -1 and is silently skipped, so an
# icon that quietly stopped reading `open` would go on drawing, just
# never speeding up. `checks.burl-ui-spec` has no display and no GL, and
# these are exactly the mistakes it *can* catch.
describe Burl::UI::IconShaders do
  describe "DIAMOND" do
    it "opens with the version directive raylib will not add for it" do
      # Line 1, not merely present: `#version` is only legal as the
      # first non-comment token, and the heredoc's indentation stripping
      # is the thing most likely to break this by accident.
      Burl::UI::IconShaders::DIAMOND.lines.first.should eq("#version 330")
    end

    it "declares every uniform in the contract" do
      source = Burl::UI::IconShaders::DIAMOND
      Burl::UI::IconShaders::UNIFORMS.each do |name|
        source.should match(/^\s*uniform\s+\w+\s+#{name}\s*;/m)
      end
    end

    it "declares raylib's own fragment inputs with the types the default vertex stage emits" do
      # `in vec3 fragTexCoord` against a vertex stage emitting `vec2` is
      # the mistake that reliably *link*-fails on this driver -- #121
      # produced one on purpose to fire that half of the gate. It is
      # also what someone writes when adapting a shader from a different
      # vertex contract, so it is worth asserting on the one shader burl
      # ships.
      source = Burl::UI::IconShaders::DIAMOND
      source.should contain("in vec2 fragTexCoord;")
      source.should contain("out vec4 finalColor;")
    end

    it "reads `open` as a rate rather than as a switch" do
      # The one behavioural claim assertable from the text: `open`
      # multiplies the per-frame rotation step. A diamond that used it
      # as a branch would still compile, still spin, and quietly throw
      # away the reason §3 made it a ramp.
      Burl::UI::IconShaders::DIAMOND.should contain("SPIN_IDLE + SPIN_OPEN * open")
    end
  end

  # Ticket #133: the diamond shipped with a spec on it and no way for a
  # user to end up wearing it, because nothing in burl wrote the
  # `shaders` table. The library is what the icon picker copies from.
  describe "LIBRARY" do
    it "ships the diamond under the name a notes.icon reaches it by" do
      shipped = Burl::UI::IconShaders::LIBRARY.find! { |s| s.name == Burl::UI::IconShaders::DIAMOND_NAME }
      # The bytes, not a copy of them or a path to them: what the picker
      # writes into the file is exactly what `icon_shaders_spec.cr`'s
      # other assertions are about, so a library that drifted from the
      # constant would be a shipped shader nothing had checked.
      shipped.source.should eq(Burl::UI::IconShaders::DIAMOND)
    end

    it "names every entry uniquely, because the name is a primary key" do
      # `shaders.name` is the primary key and `Shaders#create` raises on
      # a collision, so two library rows spelling one name would be a
      # picker offering a row that cannot be accepted.
      names = Burl::UI::IconShaders::LIBRARY.map(&.name)
      names.uniq.size.should eq(names.size)
    end

    it "carries a source every entry can actually be installed from" do
      Burl::UI::IconShaders::LIBRARY.each do |shipped|
        shipped.name.should_not be_empty
        shipped.label.should_not be_empty
        # Line 1 or it will not compile: raylib prepends nothing. The
        # same rule the diamond is held to above, held to the whole
        # library, so a second built-in cannot arrive without it.
        shipped.source.lines.first.should eq("#version 330")
      end
    end
  end
end
