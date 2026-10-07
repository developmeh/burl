require "raylib-compose"

module Burl
  module UI
    # Which of burl's colour calls each kit role reads (#571), as a name
    # rather than a colour.
    #
    # A split out of `App#kit_colour` for one reason, found by the support
    # seat on d6f5be84: in today's schemes `Role::Border` (`Chrome.border`)
    # and `Role::Label` (`Chrome.text`) resolve to the same colour,
    # `chrome_dark`, so swapping the two in `App#kit_colour` would move no
    # pixel anywhere and no golden could name it. What a role MEANS is
    # which call it reads, so that is what is pinned
    # (`kit_colours_spec.cr`): a swap is caught while the colours
    # coincide, and stays caught when a theme splits them.
    #
    # `App#kit_colour` resolves each `Source` to the call its name says,
    # one arm each. A swap inside THAT `case` -- `ChromeBorder` reading
    # `Chrome.text` -- is not caught by the spec, which cannot call raylib.
    # It is kept to one line per member, each spelling its call, so that
    # it can be read against the names.
    module KitColours
      enum Source
        PaletteBackground
        PaletteText
        ChromeBorder
        ChromeRule
        ChromeText
        ChromeHint
        ChromeInk
        Highlight
        ChromeError
      end

      def self.source(role : RaylibCompose::Role) : Source
        case role
        in .background? then Source::PaletteBackground
        in .text?       then Source::PaletteText
        in .border?     then Source::ChromeBorder
        in .rule?       then Source::ChromeRule
        in .label?      then Source::ChromeText
        in .hint?       then Source::ChromeHint
        in .ink?        then Source::ChromeInk
        in .highlight?  then Source::Highlight
        in .error?      then Source::ChromeError
        end
      end
    end
  end
end
