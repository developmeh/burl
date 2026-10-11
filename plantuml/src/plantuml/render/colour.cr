module PlantUML::Render
  # A colour as the oracle writes it: six uppercase hex digits after a
  # `#`, or `none`. Every colour a skinparam or a `#colour` names passes
  # through `Colour.parse`, and every colour the emitter writes through
  # `Colour.map` (`monochrome`).
  #
  # Measured on 1.2026.3 / 208af3a, 2026-10-11 (plan 318 slice 8), with
  # `skinparam ArrowColor V` under teoz: a name in any case, with or
  # without `#`, is its `NAMES` hex; `#F00`, `F00`, `#ff0000` and `ff0000`
  # are all `#FF0000`; `transparent`, `background` and `none` draw
  # `none`. What it does with the rest is no colour a person meant, so
  # each is refused by name: `#80FF0000` draws nothing, `#FF000080`
  # strokes with alpha and fills without it, `red-blue` and `#red/blue`
  # draw a gradient on the head and red on the shaft, `red;line.dashed`
  # also dashes, `text:blue` colours nothing, `"red"` draws white, and
  # `automatic` writes no SVG at all.
  module Colour
    NONE = "none"

    # The oracle's hex for each name `HColorSet` knows, generated from
    # 1.2026.3 one name at a time (burl-3a, 2026-10-05: an activation's
    # fill, `colour-table.tsv`, 157 rows, sha256 0969df5c…0a0031). The
    # names are `Parser::COLOR_NAMES` less `transparent`, `background`
    # (both `none`) and `automatic` (refused), and the spec holds the two
    # sets equal.
    NAMES = {
      "aliceblue"            => "#F0F8FF",
      "antiquewhite"         => "#FAEBD7",
      "application"          => "#C2F0FF",
      "aqua"                 => "#00FFFF",
      "aquamarine"           => "#7FFFD4",
      "azure"                => "#F0FFFF",
      "beige"                => "#F5F5DC",
      "bisque"               => "#FFE4C4",
      "black"                => "#000000",
      "blanchedalmond"       => "#FFEBCD",
      "blue"                 => "#0000FF",
      "blueviolet"           => "#8A2BE2",
      "brown"                => "#A52A2A",
      "burlywood"            => "#DEB887",
      "business"             => "#FFFFCC",
      "cadetblue"            => "#5F9EA0",
      "chartreuse"           => "#7FFF00",
      "chocolate"            => "#D2691E",
      "coral"                => "#FF7F50",
      "cornflowerblue"       => "#6495ED",
      "cornsilk"             => "#FFF8DC",
      "crimson"              => "#DC143C",
      "cyan"                 => "#00FFFF",
      "darkblue"             => "#00008B",
      "darkcyan"             => "#008B8B",
      "darkgoldenrod"        => "#B8860B",
      "darkgray"             => "#A9A9A9",
      "darkgreen"            => "#006400",
      "darkgrey"             => "#A9A9A9",
      "darkkhaki"            => "#BDB76B",
      "darkmagenta"          => "#8B008B",
      "darkolivegreen"       => "#556B2F",
      "darkorange"           => "#FF8C00",
      "darkorchid"           => "#9932CC",
      "darkred"              => "#8B0000",
      "darksalmon"           => "#E9967A",
      "darkseagreen"         => "#8FBC8F",
      "darkslateblue"        => "#483D8B",
      "darkslategray"        => "#2F4F4F",
      "darkslategrey"        => "#2F4F4F",
      "darkturquoise"        => "#00CED1",
      "darkviolet"           => "#9400D3",
      "deeppink"             => "#FF1493",
      "deepskyblue"          => "#00BFFF",
      "dimgray"              => "#696969",
      "dimgrey"              => "#696969",
      "dodgerblue"           => "#1E90FF",
      "firebrick"            => "#B22222",
      "floralwhite"          => "#FFFAF0",
      "forestgreen"          => "#228B22",
      "fuchsia"              => "#FF00FF",
      "gainsboro"            => "#DCDCDC",
      "ghostwhite"           => "#F8F8FF",
      "gold"                 => "#FFD700",
      "goldenrod"            => "#DAA520",
      "gray"                 => "#808080",
      "green"                => "#008000",
      "greenyellow"          => "#ADFF2F",
      "grey"                 => "#808080",
      "honeydew"             => "#F0FFF0",
      "hotpink"              => "#FF69B4",
      "implementation"       => "#FFE0E0",
      "indianred"            => "#CD5C5C",
      "indigo"               => "#4B0082",
      "ivory"                => "#FFFFF0",
      "khaki"                => "#F0E68C",
      "lavender"             => "#E6E6FA",
      "lavenderblush"        => "#FFF0F5",
      "lawngreen"            => "#7CFC00",
      "lemonchiffon"         => "#FFFACD",
      "lightblue"            => "#ADD8E6",
      "lightcoral"           => "#F08080",
      "lightcyan"            => "#E0FFFF",
      "lightgoldenrodyellow" => "#FAFAD2",
      "lightgray"            => "#D3D3D3",
      "lightgreen"           => "#90EE90",
      "lightgrey"            => "#D3D3D3",
      "lightpink"            => "#FFB6C1",
      "lightsalmon"          => "#FFA07A",
      "lightseagreen"        => "#20B2AA",
      "lightskyblue"         => "#87CEFA",
      "lightslategray"       => "#778899",
      "lightslategrey"       => "#778899",
      "lightsteelblue"       => "#B0C4DE",
      "lightyellow"          => "#FFFFE0",
      "lime"                 => "#00FF00",
      "limegreen"            => "#32CD32",
      "linen"                => "#FAF0E6",
      "magenta"              => "#FF00FF",
      "maroon"               => "#800000",
      "mediumaquamarine"     => "#66CDAA",
      "mediumblue"           => "#0000CD",
      "mediumorchid"         => "#BA55D3",
      "mediumpurple"         => "#9370D8",
      "mediumseagreen"       => "#3CB371",
      "mediumslateblue"      => "#7B68EE",
      "mediumspringgreen"    => "#00FA9A",
      "mediumturquoise"      => "#48D1CC",
      "mediumvioletred"      => "#C71585",
      "midnightblue"         => "#191970",
      "mintcream"            => "#F5FFFA",
      "mistyrose"            => "#FFE4E1",
      "moccasin"             => "#FFE4B5",
      "motivation"           => "#CCCCFF",
      "navajowhite"          => "#FFDEAD",
      "navy"                 => "#000080",
      "oldlace"              => "#FDF5E6",
      "olive"                => "#808000",
      "olivedrab"            => "#6B8E23",
      "orange"               => "#FFA500",
      "orangered"            => "#FF4500",
      "orchid"               => "#DA70D6",
      "palegoldenrod"        => "#EEE8AA",
      "palegreen"            => "#98FB98",
      "paleturquoise"        => "#AFEEEE",
      "palevioletred"        => "#D87093",
      "papayawhip"           => "#FFEFD5",
      "peachpuff"            => "#FFDAB9",
      "peru"                 => "#CD853F",
      "physical"             => "#97FF97",
      "pink"                 => "#FFC0CB",
      "plum"                 => "#DDA0DD",
      "powderblue"           => "#B0E0E6",
      "purple"               => "#800080",
      "red"                  => "#FF0000",
      "rosybrown"            => "#BC8F8F",
      "royalblue"            => "#4169E1",
      "saddlebrown"          => "#8B4513",
      "salmon"               => "#FA8072",
      "sandybrown"           => "#F4A460",
      "seagreen"             => "#2E8B57",
      "seashell"             => "#FFF5EE",
      "sienna"               => "#A0522D",
      "silver"               => "#C0C0C0",
      "skyblue"              => "#87CEEB",
      "slateblue"            => "#6A5ACD",
      "slategray"            => "#708090",
      "slategrey"            => "#708090",
      "snow"                 => "#FFFAFA",
      "springgreen"          => "#00FF7F",
      "steelblue"            => "#4682B4",
      "strategy"             => "#F8E7C0",
      "tan"                  => "#D2B48C",
      "teal"                 => "#008080",
      "technology"           => "#C9FFC9",
      "thistle"              => "#D8BFD8",
      "tomato"               => "#FF6347",
      "turquoise"            => "#40E0D0",
      "violet"               => "#EE82EE",
      "wheat"                => "#F5DEB3",
      "white"                => "#FFFFFF",
      "whitesmoke"           => "#F5F5F5",
      "yellow"               => "#FFFF00",
      "yellowgreen"          => "#9ACD32",
    }

    # The colour `value` names, or nil when it is not one this module
    # draws (`parse` says why).
    def self.parse?(value : String) : String?
      v = value.strip.lchop('#')
      return NONE if v.downcase.in?("transparent", "background", "none")
      if hex = NAMES[v.downcase]?
        return hex
      end
      case v
      when /\A[0-9A-Fa-f]{6}\z/ then "##{v.upcase}"
      when /\A[0-9A-Fa-f]{3}\z/ then "#" + v.upcase.chars.map { |c| "#{c}#{c}" }.join
      end
    end

    def self.parse(value : String, what : String, line : Int32? = nil) : String
      parse?(value) || raise Refused.new("#{what} #{value.strip}", line)
    end

    # The colour the oracle writes for `hex` under `skinparam monochrome`
    # (`ColorMapper.MONOCHROME` and `MONOCHROME_REVERSE`): the YIQ grey
    # `(299 r + 587 g + 114 b) / 1000`, truncated, or 255 less it. Measured
    # 2026-10-11: `#E2E2F0` is `#E3E3E3` and `#1C1C1C`, `#FEFFDD` is
    # `#FAFAFA` and `#050505`, `#A80036` is `#383838` and `#C7C7C7`, red is
    # `#4C4C4C` and `#B3B3B3`. `none` stays `none`.
    def self.mono(hex : String, reverse : Bool) : String
      return hex if hex == NONE
      r, g, b = hex[1, 2].to_i(16), hex[3, 2].to_i(16), hex[5, 2].to_i(16)
      grey = (r * 299 + g * 587 + b * 114) // 1000
      grey = 255 - grey if reverse
      "#%02X%02X%02X" % {grey, grey, grey}
    end
  end
end
