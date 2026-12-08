module PlantUML::ClassDiagram
  # A `<style>`'s `root { BackGroundColor FontColor LineColor }` on a class page (formal-spec
  # 14 S37; jar `nonreg/group2936`'s dark themes, c8a2-dark-stereo, c8a2-dark-generic,
  # c8a2-root-*). 1.2026.10 takes each one for every element of the page, over the
  # defaults: the canvas and every fill take the background (a class's box and spot, a
  # generic's box, a protected method's diamond, a note, a package), every stroke the
  # line, and every text and spot letter the font. A fill that is none stays none, and a
  # head filled with its link's color (`>`, `*`) takes the line.
  record Theme, back : String?, line : String?, font : String? do
    KEYS = %w(BackGroundColor FontColor LineColor)
    # The link heads measured under a root theme (c8a2-root-kinds, c8a2-dark-stereo).
    HEADS = {"", "<|", "|>", "*", "o", "<", ">"}

    # What a root theme is not drawn with, refused by name: a color the page writes itself
    # (a skinparam's, a class's, a link's), a note or a package (c8a2-root-note-pkg: drawn
    # in another order), a title (c8a2-root-title: the jar strokes a frame round it), a
    # legend, header, footer or caption, and any other link head.
    def self.check(g : Graph) : Nil
      d = g.diagram
      raise Render::Refused.new("a <style> root with a color skinparam") if g.skin.colours?
      if e = g.entities.find { |x| x.paint || x.spot_colour || x.kind.in?("note", "tips") }
        raise Render::Refused.new("a <style> root with a class's own color or a note", e.line_number)
      end
      raise Render::Refused.new("a <style> root with a package") unless g.groups.empty?
      if l = g.links.find { |k| k.colour != LINE || k.text_colour != INK || !HEADS.includes?(k.decor1) || !HEADS.includes?(k.decor2) }
        raise Render::Refused.new("a <style> root with a link's own color or a #{l.decor1}#{l.decor2} head", l.line_number)
      end
      if d.title || d.legend || d.header || d.footer || d.caption
        raise Render::Refused.new("a <style> root with a title, legend, header, footer or caption")
      end
    end

    # The page `doc` drawn in this theme.
    def apply(doc : Render::DL::Document) : Render::DL::Document
      Render::DL::Document.new(doc.width, doc.height, doc.items.map { |p| paint(p).as(Render::DL::Prim) }, kind: doc.kind,
        background: back || doc.background, exact_width: doc.exact_width, exact_height: doc.exact_height, gradients: doc.gradients)
    end

    private def paint(p : Render::DL::Prim) : Render::DL::Prim
      case p
      when Render::DL::Text
        font.try { |f| return Render::DL::Text.new(p.text, p.x, p.y, p.size, p.width, p.family, p.weight, p.style, p.decoration, f, p.link) }
        p
      when Render::DL::Group   then Render::DL::Group.new(p.children.map { |c| paint(c).as(Render::DL::Prim) }, p.title, p.klass, p.source_line)
      when Render::DL::Rect    then Render::DL::Rect.new(p.x, p.y, p.w, p.h, recolour(p.paint), p.rx, p.ry)
      when Render::DL::Line    then Render::DL::Line.new(p.x1, p.y1, p.x2, p.y2, recolour(p.paint))
      when Render::DL::Poly    then Render::DL::Poly.new(p.points, recolour(p.paint), p.closed?)
      when Render::DL::Ellipse then Render::DL::Ellipse.new(p.cx, p.cy, p.rx, p.ry, recolour(p.paint))
      when Render::DL::Icon    then raise Render::Refused.new("an icon under a <style> root")
      when Render::DL::Path
        # A spot letter: an outline with no stroke, in the font's colour.
        if p.paint.stroke.nil?
          font.try { |f| return Render::DL::Path.new(p.segments, Render::DL::Paint.new(f, nil, p.paint.fill_opacity)) }
          return p
        end
        Render::DL::Path.new(p.segments, recolour(p.paint))
      else raise Render::Refused.new("a shape under a <style> root")
      end
    end

    private def recolour(pt : Render::DL::Paint) : Render::DL::Paint
      s = pt.stroke
      fill = pt.fill
      new_fill = if fill.nil? || fill.none?
                   fill
                 elsif s && fill.value == s.colour.value
                   line || fill
                 else
                   back || fill
                 end
      new_stroke = s.try { |k| k.colour.none? || line.nil? ? k : Render::DL::Stroke.new(line.not_nil!, k.width, k.dash, k.widthless?) }
      Render::DL::Paint.new(new_fill, new_stroke, pt.fill_opacity)
    end
  end
end
