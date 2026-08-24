# The seam Clay arrives through (#206, vendored by #207).
#
# There is no layout here and there is deliberately not going to be any
# in this ticket: #207's whole job is that the shard is pinned, its C
# archive is built inside the nix sandbox, and burl-ui really links it.
# The pane rectangles (#211) and the measured body wrap (#209) are what
# grow into this file afterwards.
#
# ## Why the require reads the way it does
#
# `require "clay-cr/clay_cr"` looks like a typo for one of two shorter
# spellings and is neither. `shards install` puts a dependency under the
# shard's own `name:` -- `clay-cr` -- while that shard's entry file is
# `src/clay_cr.cr`, and Crystal resolves a bare `require "x"` by trying
# `x.cr`, `x/x.cr` and `x/src/x.cr` and nothing else. So both
# `require "clay-cr"` and `require "clay_cr"` fail to resolve, and the
# two-segment form is the one that finds the file. All four spellings
# were compiled against a real vendored tree rather than reasoned about;
# see `vendorShards` in ui/flake-module.nix, which reconstructs exactly
# the directory name shards would have written.
#
# ## Why anything at all is *called* down there
#
# Crystal emits a `lib`'s `@[Link(ldflags: ...)]` only when something
# actually reaches into that `lib`. A file that requires clay-cr and then
# calls nothing links no `libclay.a` at all -- measured, by deleting the
# archive and watching such a build succeed anyway. Which makes
# "`nix build .#burl-ui` is green" worth nothing as evidence about the
# vendoring, unless the binary reaches Clay somewhere.
#
# That is what the load-time check at the bottom of this file is for. It
# costs one call to `Clay_MinMemorySize`, which is a pure query over
# Clay's compile-time configuration, and it buys the thing #207 exists to
# establish: the archive named by clay-cr's `@[Link]` was built, found and
# linked into this binary. When #211 puts real Clay calls on burl's frame
# path the check becomes redundant and should go.
require "clay-cr/clay_cr"

module Burl
  module UI
    module Layout
      # The Clay release this build links, as clay-cr reports it.
      #
      # A constant read off the shard rather than a string written here:
      # clay-cr pins Clay to a tag on purpose (its `main` exports
      # functions v0.14 does not), and burl restating the number would be
      # a second copy of a fact only one of them can check.
      CLAY_VERSION = ClayCR::CLAY_VERSION

      # Bytes Clay wants for its single arena at this build's settings.
      #
      # `Clay_MinMemorySize` is a function of how Clay was *compiled* --
      # its element and measured-word caps -- not of anything burl
      # chooses, which is why it is asked rather than assumed. 6133248 on
      # x86_64-linux at Clay's defaults.
      ARENA_BYTES = ClayCR::Arena.min_capacity

      # :ditto:
      def self.arena_bytes : UInt32
        ARENA_BYTES
      end

      # :ditto:
      def self.clay_version : String
        CLAY_VERSION
      end
    end
  end
end

# Load-time, and that placement is the point -- see the note above. A
# `def` nobody calls and a constant nobody reads are both invisible to
# Crystal's codegen, so neither would pull `libclay.a` into the link;
# only an expression that actually runs does.
#
# It cannot fire in practice: a Clay that failed to link is a build
# error, not a zero here. The message is for the one case that would
# leave a green build with a broken layout engine -- an archive built
# from a *different* Clay configuration than the header this shard was
# transcribed against.
raise "clay-cr is linked but Clay_MinMemorySize answered 0" if Burl::UI::Layout.arena_bytes.zero?
