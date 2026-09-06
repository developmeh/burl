module Burl
  module UI
    # Split out of `app_help.cr`, raylib-free, on `fonts_charset.cr`'s
    # own precedent and for the identical reason (#272): `app_help.cr`
    # requires `./app`, which requires raylib-cr on its first line, but
    # `checks.burl-ui-spec` deliberately vendors no raylib -- so the one
    # constant a spec needs to assert about (that this text stays
    # drawable in the atlas `Fonts::CODEPOINTS` bakes) was trapped
    # behind a require it can never compile. `help_text_spec.cr` is what
    # that buys: an assertion this stays true rather than a measurement
    # taken once and trusted.
    module HelpText
      # burl-ui(1), rendered once at nix build time from
      # `docs/man/burl-ui.1.scd` -- `scdoc | mandoc -T utf8 | col -bx`,
      # run in `ui/flake-module.nix`'s `buildPhase` before `crystal
      # build`, writing `generated/burl-ui-help.txt`. `{{ read_file?(...)
      # }}` rather than `read_file` (contrast `Database::SCHEMA_SQL`'s
      # `db/schema.sql`, which is committed and always there): this file
      # is a build artifact one missing buildPhase step away from not
      # existing, and a hard `read_file` would fail every derivation
      # that compiles `ui.cr` rather than just leaving the "Help" row
      # out of the menu (`app_file_menu.cr`'s `App.help_available?`
      # reads `HelpText.available?`, both absent-when-empty on this
      # menu's own convention). `fonts.cr`'s house stance on a missing
      # build input is the model: degrade, don't crash.
      TEXT = {{ read_file?("#{__DIR__}/../../generated/burl-ui-help.txt") }} || ""

      # Split once rather than on every frame's draw -- the text is a
      # compile-time constant, so there is exactly one value to split
      # and no reason to repeat it 60 times a second. `"".split('\n')`
      # is `[""]`, not `[]` -- `.available?` is what a caller actually
      # wants, not this array's emptiness.
      LINES = TEXT.split('\n')

      # Whether there is anything to show. See `TEXT`'s comment for the
      # one way this is false.
      def self.available? : Bool
        !TEXT.empty?
      end
    end
  end
end
