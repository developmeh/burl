module PlantUML::ClassDiagram
  # What a class page draws of its `<style>` (formal-spec 14 S35; plan 2216 C8c), read
  # through the shared `PlantUML::StyleSheet` as the sequence page reads its own
  # (`Render::SeqStyle`): each element's query, every property it does not draw refused
  # by name, so a page never draws a style it ignores by accident. Drawn: a class
  # stereotype's `FontColor` and `FontSize`, and a package's `MaximumWidth`.
  class ClassStyle
    BASE  = %w(root element classdiagram)
    PAGE  = [%w(root document classdiagram)] + %w(title header footer caption legend).map { |n| %w(root document classdiagram) + [n] }
    QUERY = {"class" => %w(class), "arrow" => %w(arrow), "note" => %w(note), "package" => %w(package)}
    DRAWN = {"package" => %w(MaximumWidth)}

    getter package_wrap : Float64?
    @stereo = {} of String => Hash(String, String)

    # The page's `root` block as a theme (14 S37), or nil when it has none.
    getter theme : Theme? = nil

    def initialize(g : Graph)
      sheet = g.diagram.style_sheet
      return if sheet.rules.empty?
      sheet = rooted(g, sheet)
      page(g, sheet)
      if g.entities.any? { |e| !e.more_stereotypes.empty? } && sheet.rules.any? { |r| !r.stereotypes.empty? }
        raise Render::Refused.new("a <style> stereotype rule with a class of several stereotypes")
      end
      stereos = g.entities.compact_map(&.stereotype).uniq!
      QUERY.each do |kind, names|
        ([nil] + stereos).each do |st|
          sheet.resolve(BASE + names, [st].compact).each do |k, v|
            raise Render::Refused.new("a <style> #{k} on a #{kind} in a class diagram") unless DRAWN[kind]?.try(&.includes?(k))
            @package_wrap = StyleSheet.number(v) || raise Render::Refused.new("a <style> package #{k} #{v}") if kind == "package"
          end
        end
      end
      stereos.each do |st|
        props = sheet.resolve(BASE + %w(class stereotype), [st])
        props.each_key { |k| raise Render::Refused.new("a <style> #{k} on a stereotype in a class diagram") unless k.in?("FontColor", "FontSize") }
        @stereo[st] = props
      end
    end

    # The page's own fill (`document`'s `BackGroundColor`; 14 S38), or nil.
    getter page_back : String? = nil
    # The legend's fill from `document { legend { BackGroundColor } }`, or nil.
    getter legend_back : String? = nil

    # What each chrome element draws of its style (14 S38; c8a2-a0005): the page's
    # `BackGroundColor`; each element's own `BackGroundColor`, and the footer's
    # `FontColor` and `FontSize`. Every other page property is refused by name, and so
    # is a page fill with a title, header, footer, caption or legend that names none of
    # its own, which may take the page's: unmeasured.
    private def page(g : Graph, sheet : StyleSheet::Sheet) : Nil
      d = g.diagram
      doc = sheet.resolve(PAGE[0])
      doc.each_key { |k| raise Render::Refused.new("a <style> #{k} on the page in a class diagram") unless k == "BackGroundColor" }
      @page_back = doc["BackGroundColor"]?.try { |v| Render::Colour.parse(v, "a <style> document BackGroundColor") }
      raise Render::Refused.new("a <style> root and document BackGroundColor together") if @page_back && @theme.try(&.back)
      present = {"title" => d.title, "header" => d.header, "footer" => d.footer, "caption" => d.caption, "legend" => d.legend}
      present.each do |el, text|
        own = StyleSheet::Sheet.new
        own.rules.concat(sheet.rules.select(&.names.includes?(el)))
        mine = own.resolve(PAGE[0] + [el])
        drawn = el == "footer" ? %w(BackGroundColor FontColor FontSize) : %w(BackGroundColor)
        (sheet.resolve(PAGE[0] + [el]).keys - doc.keys + mine.keys).uniq.each do |k|
          raise Render::Refused.new("a <style> #{k} on the #{el} in a class diagram") unless drawn.includes?(k)
        end
        next unless text
        raise Render::Refused.new("a <style> document BackGroundColor with a #{el} of no fill of its own") if @page_back && !mine["BackGroundColor"]?
        back = mine["BackGroundColor"]?.try { |v| Render::Colour.parse(v, "a <style> #{el} BackGroundColor") }
        font = mine["FontColor"]?.try { |v| Render::Colour.parse(v, "a <style> #{el} FontColor") }
        size = mine["FontSize"]?.try { |v| StyleSheet.number(v) || raise Render::Refused.new("a <style> #{el} FontSize #{v}") }
        next @legend_back = back if el == "legend"
        d.chrome_looks[el] = Render::Chrome::Look.new(back, font, size) if back || font || size
      end
    end

    # The sheet less its `root` blocks, which become the theme (14 S37): only
    # `Theme::KEYS` are drawn there, any other root property is refused by name.
    private def rooted(g : Graph, sheet : StyleSheet::Sheet) : StyleSheet::Sheet
      root_only = Set{"root"}
      rest = sheet.rules.reject { |r| r.names.subset_of?(root_only) && r.stereotypes.empty? }
      return sheet if rest.size == sheet.rules.size
      root = sheet.resolve(%w(root))
      root.each_key { |k| raise Render::Refused.new("a <style> root #{k} in a class diagram") unless Theme::KEYS.includes?(k) }
      colour = ->(k : String) { root[k]?.try { |v| Render::Colour.parse(v, "a <style> root #{k}") } }
      @theme = Theme.new(colour.call("BackGroundColor"), colour.call("LineColor"), colour.call("FontColor"))
      Theme.check(g)
      kept = StyleSheet::Sheet.new
      kept.rules.concat(rest)
      kept
    end

    # A class stereotype's ink and size from the style, or nil.
    def stereo_ink(st : String?) : String?
      st.try { |s| @stereo[s]?.try(&.["FontColor"]?) }.try { |v| Render::Colour.parse(v, "a <style> stereotype FontColor") }
    end

    def stereo_size(st : String?) : Float64?
      st.try { |s| @stereo[s]?.try(&.["FontSize"]?) }.try { |v| StyleSheet.number(v) || raise Render::Refused.new("a <style> stereotype FontSize #{v}") }
    end

    # The drawn page `doc` with its style's whole-page parts: a root theme recolors it
    # (14 S37); a document fill is the canvas's color and a rect the page's size under
    # everything else (14 S38).
    def finish(doc : Render::DL::Document) : Render::DL::Document
      theme.try { |t| doc = t.apply(doc) }
      c = page_back || return doc
      rect = Render::DL::Rect.new(0.0, 0.0, doc.width.to_f, doc.height.to_f, Render::DL::Paint.new(fill: c, stroke: Render::DL::Stroke.new(Render::DL::NONE, 1.0, widthless: true)))
      Render::DL::Document.new(doc.width, doc.height, [rect.as(Render::DL::Prim)] + doc.items, kind: doc.kind, background: c,
        exact_width: doc.exact_width, exact_height: doc.exact_height, gradients: doc.gradients)
    end
  end

  module Draw
    # The legend, filled with its `<style>` fill when one is written (14 S38).
    def self.legend(items : Array(Render::DL::Prim), ld : Render::LegendDraw, paints : Render::Paints, g : Graph) : Nil
      back = g.skin.style.try(&.legend_back)
      return Render::Draw.legend(items, ld, paints) unless back
      drawn = [] of Render::DL::Prim
      Render::Draw.legend(drawn, ld, paints)
      drawn.each do |p|
        next items << p unless p.is_a?(Render::DL::Group)
        kids = p.children.map_with_index do |c, i|
          i == 0 && c.is_a?(Render::DL::Rect) ? Render::DL::Rect.new(c.x, c.y, c.w, c.h, Render::DL::Paint.new(back, c.paint.stroke, c.paint.fill_opacity), c.rx, c.ry).as(Render::DL::Prim) : c
        end
        items << Render::DL::Group.new(kids, p.title, p.klass, p.source_line)
      end
    end
  end
end
