module Burl
  module UI
    # What a shader says about itself in lines of its own, read without a
    # GPU. Each is a GLSL comment, so a shader compiles whether or not a
    # given burl reads it, and an older burl ignores a line it does not
    # know (ADR-0024 section 10).
    #
    # - `// burl: for edges` -- what the shader is made for (review 2045
    #   item 3 B, Paul, 2026-12-01: "whatever stamps i have can also be used
    #   as borders whihc is odd"). An open vocabulary, not a choice between
    #   two: a shader names one use or several (`for edges, stickers`), more
    #   than one `for` line adds to the set, and a use word this burl does
    #   not know is kept and ignored, so a shader written for a newer burl
    #   still loads. A picker offers the shaders that name its own use, and
    #   the shaders that name none. Today's uses are `edges`, `stickers`
    #   and `ground`, a pane's background under its text (plan 1857 G2,
    #   REVIEW 2047); a new one is added by name, beside them.
    #
    # - `// burl: reach N` -- how far, in pixels, an edge shader paints past
    #   its line on both sides (REVIEW 1947 B, Paul, 2026-11-28: "its all
    #   too thin I need these to go outside their drawn borders"). Clamped
    #   to 0..`REACH_MAX`; a shader without the line keeps the 3 px band.
    #   Where the reach is painted, behind each pane's text, is
    #   `app_edge_band.cr`'s.
    #
    # The duration a sticker declares, `// burl: duration N`, is
    # `StampClock.duration`'s and older than this module.
    module ShaderPragmas
      EDGES    = "edges"
      STICKERS = "stickers"
      GROUND   = "ground"

      # A `for` line: everything after `for` up to the line's end, as words
      # separated by commas or blanks.
      FOR_PRAGMA = /^[ \t]*\/\/[ \t]*burl:[ \t]*for[ \t]+([^\n]*?)[ \t]*$/m

      # Every use the source names, in the order first named, unknown words
      # included; empty when it names none.
      def self.uses(source : String?) : Array(String)
        uses = [] of String
        return uses unless source
        source.scan(FOR_PRAGMA) do |m|
          m[1].split(/[,\s]+/).each do |word|
            word = word.downcase
            uses << word unless word.empty? || uses.includes?(word)
          end
        end
        uses
      end

      # Whether a picker for `use` offers the shader: it names `use`, or it
      # names nothing at all.
      def self.offered?(source : String?, use : String) : Bool
        named = uses(source)
        named.empty? || named.includes?(use)
      end

      REACH_PRAGMA = /^[ \t]*\/\/[ \t]*burl:[ \t]*reach[ \t]+(\d+)[ \t]*$/m
      # The ruling's proposed clamp (REVIEW 1947 B).
      REACH_MAX = 96

      # The reach the source declares, in pixels, clamped to
      # 0..`REACH_MAX`; 0 without the line. A number too long to read is
      # the clamp.
      def self.reach(source : String?) : Int32
        return 0 unless source
        return 0 unless m = REACH_PRAGMA.match(source)
        (m[1].to_i? || REACH_MAX).clamp(0, REACH_MAX)
      end
    end
  end
end
