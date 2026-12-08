module PlantUML::ClassDiagram
  # The skinparams a class page draws (formal-spec 14 S26), read from the keys the shared
  # reader gathered (`Skinparam.normalize`: one line, or a block's prefix run into each
  # key). Any other key is refused by name (the state subset's S11 rule), so a page never
  # draws a skinparam it ignores by accident.
  class Skin
    # The keys a class page draws, and each one's own check. A key may end in a
    # stereotype, `<<name>>`, where `STEREO` allows it.
    DRAWN = Set{"classattributeiconsize", "classbackgroundcolor", "classbordercolor", "arrowcolor",
                "stereotypecbackgroundcolor", "classstereotypefontcolor", "classstereotypefontsize",
                "notebackgroundcolor", "packagestyle", "wrapwidth", "groupinheritance",
                "pagemargin", "pageexternalcolor", "pagebordercolor"}
    STEREO = Set{"classbackgroundcolor", "classbordercolor", "stereotypecbackgroundcolor", "classstereotypefontcolor",
                 "classstereotypefontsize", "notebackgroundcolor"}
    # Keys with nothing to act on in a page that holds no class, link, package or note:
    # 1.2026.10 draws that page the same 16 by 16 without them (the stdlib `*_common`
    # preprocessor sources, pop25013's `af4e67b4` 514 and `fd5bc083` 1283; 14 S26).
    # On any other page they are refused by name.
    EMPTY_ONLY = Set{"defaulttextalignment", "packagetitlealignment", "maxmessagesize", "rectanglestereotypefontsize",
                     "arrowfontcolor", "arrowfontsize", "sequencemessagealignment"}

    @keys = {} of String => String

    # Each key a page sets, normalised, and its value as written last; refusals go to
    # `refuse` with the key's line and source.
    def initialize(params : Array(PlantUML::Skinparam), empty : Bool, &refuse : PlantUML::Skinparam, String -> Nil)
      params.each do |p|
        key = PlantUML::Skinparam.normalize(p.key)
        base = key.sub(/<<.*>>\z/, "")
        if base != key && !STEREO.includes?(base)
          refuse.call(p, "skinparam #{p.key}")
        elsif DRAWN.includes?(base) || (empty && EMPTY_ONLY.includes?(key))
          if why = bad_value(base, p.value.strip)
            refuse.call(p, why)
          else
            @keys[key] = p.value.strip
          end
        else
          refuse.call(p, "skinparam #{p.key}")
        end
      end
    end

    def initialize
    end

    # Why a drawn key's value is not drawn, or nil when it is.
    private def bad_value(base : String, v : String) : String?
      case base
      when "classattributeiconsize"
        # 0 draws no icons and keeps the mark in the text; 10 is the default.
        "skinparam classAttributeIconSize #{v}" unless v.in?("0", "10")
      when "groupinheritance"
        # A whole number; 1 or less merges nothing, as unset (c8-w71; `SkinParam.groupInheritance`).
        "skinparam groupInheritance #{v}" unless v.to_i?
      when "packagestyle"
        # Measured for the rectangle (c8-w42); the other shapes as a package style wait.
        "skinparam packageStyle #{v}" unless v.downcase.in?("folder", "package", "rectangle")
      when "pagemargin"
        # Read only by the PNG splitter, as `page` is (14 G12); drawn as nothing in SVG.
        "skinparam pageMargin #{v}" unless v.to_f?.try(&.>=(0))
      when "wrapwidth", "classstereotypefontsize"
        "skinparam #{base} #{v}" unless v.to_f?.try(&.>(0))
      when .ends_with?("color")
        "skinparam #{base} #{v}" unless Render::Colour.parse?(v)
      end
    end

    # A key's value for `stereo`, the stereotype's own first, then the plain key's.
    private def get(key : String, stereo : String?) : String?
      stereo.try { |s| @keys["#{key}<<#{s.downcase}>>"]? } || @keys[key]?
    end

    private def colour(key : String, stereo : String? = nil) : String?
      get(key, stereo).try { |v| Render::Colour.parse?(v) }
    end

    # Whether members draw their visibility as an icon (`classAttributeIconSize` not 0;
    # c8-w13: with 0, the mark stays in the text).
    def icons? : Bool
      @keys["classattributeiconsize"]? != "0"
    end

    def class_back(stereo : String?) : String?
      colour("classbackgroundcolor", stereo)
    end

    def class_border(stereo : String?) : String?
      colour("classbordercolor", stereo)
    end

    def arrow : String?
      colour("arrowcolor")
    end

    # The `C` spot's colour (`stereotypeCBackgroundColor`): a class's, not another kind's.
    def spot_back(stereo : String?) : String?
      colour("stereotypecbackgroundcolor", stereo)
    end

    # The page's `<style>` (14 S35), set before drawing.
    property style : ClassStyle? = nil

    # A stereotype's ink and size: the `<style>`'s or the skinparam's; both set at once is
    # refused by name, their precedence unmeasured.
    def stereo_ink(stereo : String?) : String?
      both(style.try(&.stereo_ink(stereo)), colour("classstereotypefontcolor", stereo), "a stereotype FontColor")
    end

    def stereo_size(stereo : String?) : Float64?
      both(style.try(&.stereo_size(stereo)), get("classstereotypefontsize", stereo).try(&.to_f), "a stereotype FontSize")
    end

    # A package title's wrap: `wrapWidth` or a `<style>` package `MaximumWidth`.
    def package_wrap : Float64?
      both(style.try(&.package_wrap), wrap, "a package's wrap")
    end

    private def both(a : T?, b : T?, what : String) : T? forall T
      raise Render::Refused.new("#{what} set by both <style> and skinparam") if a && b
      a || b
    end

    def note_back(stereo : String?) : String?
      colour("notebackgroundcolor", stereo)
    end

    # The shape a package is drawn as when it names none (`packageStyle`).
    def package_style : String?
      @keys["packagestyle"]?.try(&.downcase).try { |s| s == "package" ? "folder" : s }
    end

    def wrap : Float64?
      @keys["wrapwidth"]?.try(&.to_f)
    end

    # How many extension links from one class `groupInheritance` merges at, or nil when it
    # merges none: unset, or 1 or less (`SkinParam.groupInheritance`; 14 S36).
    def group_inheritance : Int32?
      @keys["groupinheritance"]?.try(&.to_i).try { |n| n > 1 ? n : nil }
    end

    # Whether the page sets a color by skinparam, which a `<style>` root is not measured
    # with (14 S37).
    def colours? : Bool
      @keys.keys.any? { |k| k.sub(/<<.*>>\z/, "").ends_with?("color") }
    end
  end
end

module PlantUML::ClassDiagram
  module Draw
    # Under `wrapWidth` only a package's title is cut and measured (14 S26, c8-group2995):
    # a class line wider than it, or a note or link text, which it may cut, is refused by name.
    def self.unwrapped(g : Graph, boxes : Array(Box), w : Float64) : Nil
      if e = g.entities.find(&.kind.in?("note", "tips"))
        raise Render::Refused.new("a note with wrapWidth", e.line_number)
      end
      if l = g.links.find { |k| k.label || k.note_on || k.card1 || k.card2 || k.role1 || k.role2 || k.qual1 || k.qual2 }
        raise Render::Refused.new("a link's text with wrapWidth", l.line_number)
      end
      boxes.each do |b|
        raise Render::Refused.new("a class's line wider than wrapWidth", b.entity.line_number) if b.widest > w
      end
    end
  end
end
