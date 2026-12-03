require "./ground"
require "./shader_pragmas"

module Burl
  module UI
    # An edge a shader can paint (plan 186 slice 13, #250 AC 2): the
    # divider, the footer rule, the CONTEXT rule and its header rule, and a
    # panel's border.
    #
    # Raylib-free, as `icon_shaders.cr` is, so `edge_band_spec.cr` says what
    # a band is and what the shipped shader declares without a GPU. How a
    # band is *drawn* is `app_edge_band.cr`'s.
    #
    # ## Why a band, and why 3 px
    #
    # A shader cannot bend a line that is one pixel wide: there is nowhere
    # to bend it to. So the shader is handed a rectangle wider than the
    # line it replaces, centered on it. Paul chose 3 px (REVIEW 1727 Q1,
    # 2026-11-24): the line can move a pixel either way and the layout does
    # not move, because the band is centered on today's line and eats into
    # no pane's own pixels beyond the one either side the rule already sat
    # between. ADR-0024 section 10 allows more (*"Edge paint may be WIDER
    # than the drawn line"*); this is the narrowest that shows character.
    module EdgeBand
      WIDTH = 3

      # The region names an edge band can paint, besides every
      # `...border` name: a border is a set-valued name and each of its
      # four rectangles is a band of its own.
      NAMED = %w[divider footer.rule context.rule context.header_rule]

      def self.edge?(name : String) : Bool
        NAMED.includes?(name) || name.ends_with?(".border")
      end

      # The shader bound to the edge `name`, out of the file's `bindings`
      # (region => shader). The edge's own name wins. A panel's border
      # then takes the binding of its panel (`panel.settings`), then of
      # `panel`, nearest first: #250 ruled (2026-09-25) that binding
      # `panel` decorates every panel at once, and a more specific name
      # overrides a general one. Nothing outside `panel` is read this way,
      # so a binding on `body` is not a binding on the author card's border.
      def self.binding_for(bindings : Hash(String, String), name : String) : String?
        binding_region_for(bindings, name).try { |region| bindings[region] }
      end

      # The region whose binding `#binding_for` answers with, which is also
      # the region a binding's own reach is stored under
      # (`decor.reach.<region>`, plan 1857 G5).
      def self.binding_region_for(bindings : Hash(String, String), name : String) : String?
        return name if bindings.has_key?(name)
        return unless name.ends_with?(".border")
        region = name.rchop(".border")
        return unless region == "panel" || region.starts_with?("panel.")
        loop do
          return region if bindings.has_key?(region)
          dot = region.rindex('.') || return
          region = region[0...dot]
        end
      end

      # The edges that reach (plan 1857 G5): the four layout edges, and
      # every floating panel's border, which reaches out over the panes
      # beneath it and in behind its own text.
      LAYOUT_REACH_EDGES = %w[divider context.rule context.header_rule footer.rule]

      def self.reaches?(name : String) : Bool
        LAYOUT_REACH_EDGES.includes?(name) || !Ground.panel_of_border(name).nil?
      end

      # How far the edge `name` reaches, given its shader's own reach
      # (`ShaderPragmas.reach`) and the binding's (`decor.reach.<region>`,
      # nil when it has none). A shader that declares no reach keeps its
      # 3 px band whatever the binding holds (REVIEW 2053 item 4), and the
      # binding's value is clamped as the shader's is.
      def self.reach(name : String, own : Int32, chosen : Int32?) : Int32
        return 0 unless own > 0 && reaches?(name)
        (chosen || own).clamp(0, ShaderPragmas::REACH_MAX)
      end

      # The band for a thin line: the line's rectangle grown to `WIDTH` on
      # its thin axis, centered on it, and untouched on the other. A
      # rectangle that is not a thin line is returned as it came, because
      # a band is never a fill: an edge that is two or more pixels thick
      # already has the room a shader wants.
      def self.rect(x : Int32, y : Int32, w : Int32, h : Int32) : {Int32, Int32, Int32, Int32}
        grow = (WIDTH - 1) // 2
        if w == 1 && h > 1
          {x - grow, y, WIDTH, h}
        elsif h == 1 && w > 1
          {x, y - grow, w, WIDTH}
        else
          {x, y, w, h}
        end
      end

      alias Rect = {Int32, Int32, Int32, Int32}

      # The band grown by `reach` on both sides of its thin axis (REVIEW
      # 1947 B, `// burl: reach N`), so the line stays at the middle of the
      # shader's canvas. With no reach it is `#rect`'s 3 px band, exactly.
      def self.rect(x : Int32, y : Int32, w : Int32, h : Int32, reach : Int32) : Rect
        bx, by, bw, bh = rect(x, y, w, h)
        return {bx, by, bw, bh} if reach <= 0
        if bw < bh
          {bx - reach, by, bw + 2 * reach, bh}
        else
          {bx, by - reach, bw, bh + 2 * reach}
        end
      end

      # Where two rectangles overlap, or nil.
      def self.intersect(a : Rect, b : Rect) : Rect?
        x0 = {a[0], b[0]}.max
        y0 = {a[1], b[1]}.max
        x1 = {a[0] + a[2], b[0] + b[2]}.min
        y1 = {a[1] + a[3], b[1] + b[3]}.min
        x1 > x0 && y1 > y0 ? {x0, y0, x1 - x0, y1 - y0} : nil
      end

      # `a` with `hole` cut out of it, as up to four rectangles that do not
      # overlap: above the hole, below it, then left and right of it in its
      # own rows. How a band's reach is painted into a pane without
      # painting its 3 px core a second time.
      def self.subtract(a : Rect, hole : Rect) : Array(Rect)
        cut = intersect(a, hole) || return [a]
        ax, ay, aw, ah = a
        cx, cy, cw, ch = cut
        out = [] of Rect
        out << {ax, ay, aw, cy - ay} if cy > ay
        out << {ax, cy + ch, aw, ay + ah - cy - ch} if cy + ch < ay + ah
        out << {ax, cy, cx - ax, ch} if cx > ax
        out << {cx + cw, cy, ax + aw - cx - cw, ch} if cx + cw < ax + aw
        out
      end

      DRIFT_NAME = "drift"

      # The first edge shader, and the one Paul asked for (REVIEW 1727 Q2:
      # *an animated shader first, a slow drift*). A line that is not
      # straight and has grain: it wanders a pixel either side of where the
      # rule sat, along a wave that travels with `time`, and each pixel's
      # ink is lightly speckled.
      #
      # **It reads `time`, so it is animated.** `AnimationGate` sees the
      # uniform's location (`ANIMATED_UNIFORMS`) and forces a redraw at the
      # animation rate while a bound edge is shown, which is the cost Q2
      # accepted.
      #
      # The center column of the band is the pixel the rule used to be
      # drawn on, and it is painted opaque `bg` wherever the wandering
      # line has left it, so the straight rule is erased and never shows
      # beside the bent one (binding `none` draws nothing at all, which is
      # what restores today's pixels exactly). The two outer columns are
      # transparent except where the line has moved onto them, so the panes
      # either side keep their own pixels.
      #
      # `resolution` is the band's own size, so the shader finds its axis
      # from the shape: taller than wide is a vertical edge.
      #
      # It says it is for edges (`// burl: for edges`, review 2045 item 3
      # B), so the sticker panel does not offer it as a sticker.
      DRIFT = <<-GLSL
      #version 330
      // burl: for edges

      in vec2 fragTexCoord;
      in vec4 fragColor;
      out vec4 finalColor;
      uniform sampler2D texture0;
      uniform vec4 colDiffuse;

      uniform float frame;
      uniform float time;
      uniform vec2 resolution;
      uniform float open;
      uniform float phase;
      uniform vec4 fg;
      uniform vec4 bg;
      uniform vec4 accent;

      float hash(vec2 p) {
          return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
      }

      void main() {
          vec2 px = fragTexCoord * resolution;
          bool vertical = resolution.y > resolution.x;
          // Along the edge, and across it from the band's center.
          float along  = vertical ? px.y : px.x;
          float across = (vertical ? px.x : px.y) - 0.5 * (vertical ? resolution.x : resolution.y);
          // Two slow waves, so the wander does not look like one sine.
          float offset = 0.7 * sin(along * 0.07 + time * 0.35)
                       + 0.3 * sin(along * 0.19 - time * 0.21 + 1.7);
          float cover = clamp(1.0 - abs(across - offset), 0.0, 1.0);
          // Grain: each pixel along the line is a little lighter or darker.
          float g = 0.78 + 0.22 * hash(floor(px));
          float ink = cover * g;
          bool center = abs(across) < 0.5;
          float a = center ? 1.0 : ink;
          vec3 rgb = center ? mix(bg.rgb, fg.rgb, ink) : fg.rgb;
          finalColor = vec4(rgb, a);
      }
      GLSL
    end
  end
end
