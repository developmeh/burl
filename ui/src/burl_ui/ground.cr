require "./shader_pragmas"

module Burl
  module UI
    # A ground: a shader painted as a pane's background, after the pane's
    # fill and before its text (plan 1857 G2, REVIEW 2047).
    #
    # Raylib-free, as `edge_band.cr` is, so `ground_spec.cr` can say which
    # regions take a ground and which binding paints one without a GPU.
    # How a ground is *drawn* is `app_ground.cr`'s.
    #
    # Paul's rulings on REVIEW 2047, all 2026-12-02:
    #
    # - Every pane takes a ground: the tree, the body (the page), the
    #   CONTEXT column, the footer, and every floating panel (item 1 A).
    # - A binding on a panel paints that panel's border and its
    #   background, and the bind panel says so (item 4 B).
    #
    # One binding holds one shader, so which of the two a shader paints is
    # what it says it is for (`// burl: for`, `ShaderPragmas`). A shader
    # for `ground` paints a panel's background and leaves its border plain,
    # as 2047's frames drew it. A shader for `edges`, such as `drift`,
    # paints the border as it always has and leaves the background plain.
    # A shader that names no use paints both, because a shader without the
    # line is offered everywhere.
    module Ground
      # The panes that are not floating panels, by region name.
      PANES = %w[tree body context footer]

      # Whether `region` names something a ground can be bound to: one of
      # the four panes, `panel` (every floating panel at once), or a
      # floating panel, `panel.<mode>`.
      def self.region?(region : String) : Bool
        PANES.includes?(region) || panel?(region)
      end

      # `panel` or `panel.<mode>`, one segment and no deeper: a panel's
      # parts (`panel.help.border`, `panel.identity.revoke_box`) are not
      # panels.
      def self.panel?(region : String) : Bool
        return true if region == "panel"
        return false unless region.starts_with?("panel.")
        mode = region[6..]
        !mode.empty? && !mode.includes?('.')
      end

      # The panel whose border `name` is: `panel.help` for
      # `panel.help.border`, nil for every other name, including a
      # border inside the body such as `body.author_card.border`.
      def self.panel_of_border(name : String) : String?
        return unless name.ends_with?(".border")
        panel = name.rchop(".border")
        panel != "panel" && panel?(panel) ? panel : nil
      end

      # The shader bound to `region`'s ground, out of the file's
      # `bindings` (region => shader). The region's own binding wins; a
      # floating panel then takes the binding of `panel`, which #250 ruled
      # decorates every panel at once (2026-09-25), the same nearest-first
      # rule `EdgeBand.binding_for` follows for a border.
      def self.binding_for(bindings : Hash(String, String), region : String) : String?
        if shader = bindings[region]?
          return shader
        end
        region.starts_with?("panel.") ? bindings["panel"]? : nil
      end

      # Whether `source` paints a ground: it says it is for `ground`, or
      # says nothing about what it is for.
      def self.paints?(source : String?) : Bool
        ShaderPragmas.offered?(source, ShaderPragmas::GROUND)
      end

      # Whether `source`, bound to a panel, paints that panel's border:
      # it says it is for `edges`, or says nothing about what it is for.
      def self.paints_border?(source : String?) : Bool
        ShaderPragmas.offered?(source, ShaderPragmas::EDGES)
      end

      # The rectangle inside a floating panel's 1 px border, where its
      # ground goes: the border's ring is `ThinLines.each_outline_rect`'s,
      # one pixel on each side. Nil when nothing is inside it.
      def self.inside(x : Int32, y : Int32, w : Int32, h : Int32) : {Int32, Int32, Int32, Int32}?
        return if w < 3 || h < 3
        {x + 1, y + 1, w - 2, h - 2}
      end

      # The contrast floor's ratio: no ground takes a pane's ink below
      # this against it (plan 1857 G3, REVIEW 2047 item 3, ruled A with
      # "a but configurable"). The one place the number lives. G4's
      # Settings row, "Text over grounds", replaces it with Off, 3:1, 4.5:1
      # or 7:1, and 4.5:1 is that row's default.
      CONTRAST_FLOOR = 4.5f32

      # The uniforms the floor reads. Prefixed so they cannot collide with
      # a name the ground's own source declares. `fg` and `bg` carry the
      # same colours but cannot be reused: a shader that does not declare
      # them would leave the floor reading zeros, and one that does would
      # see them declared twice.
      FLOOR_INK   = "burl_floor_ink"
      FLOOR_FILL  = "burl_floor_fill"
      FLOOR_RATIO = "burl_floor_ratio"

      # The ground's `main`, renamed so the floor's `main` can call it.
      FLOOR_MAIN = "burl_ground_main"

      # The `out vec4` a ground writes its colour to. raylib binds a
      # fragment stage's only output to the framebuffer whatever its name,
      # so the floor finds the name rather than assuming `finalColor`.
      OUT_VEC4 = /^[ \t]*(?:layout[ \t]*\([^)]*\)[ \t]*)?out[ \t]+(?:(?:lowp|mediump|highp)[ \t]+)?vec4[ \t]+([A-Za-z_][A-Za-z0-9_]*)[ \t]*;/m

      # `source` with the contrast floor appended, or nil when the floor
      # cannot be added: no `out vec4`, or more than one. Nil draws no
      # ground and leaves the pane's plain fill, because a ground the floor
      # cannot guard is one that may hide the text.
      #
      # The ground's `main` is renamed by a `#define` on the line after
      # `#version`, which must stay first, and a new `main` runs it and
      # then lifts the colour it wrote. The colour is mixed toward the
      # pane's fill, in linear light, just far enough that the pane's ink
      # keeps `burl_floor_ratio` to 1 against it: `guard.py`'s
      # `floor_contrast`, attached to REVIEW 2047. Ink darker than the
      # fill raises the ground's luminance to a floor; ink lighter than
      # the fill, a dark theme, lowers it to a ceiling.
      #
      # A pixel that already keeps the ratio is left as the ground wrote
      # it, by a branch rather than a mix by zero: the trip to linear light
      # and back is not exact in floats, and a pale ground must stay byte
      # for byte what it was (plan 1857 G3 AC).
      def self.floored(source : String) : String?
        outs = source.scan(OUT_VEC4).map(&.[1])
        return unless outs.size == 1
        rename = "#define main #{FLOOR_MAIN}\n"
        lines = source.lines(chomp: false)
        if version = lines.index(&.lstrip.starts_with?("#version"))
          lines.insert(version + 1, rename)
          renamed = lines.join
        else
          renamed = rename + source
        end
        renamed += "\n" unless renamed.ends_with?('\n')
        renamed + floor_glsl(outs.first)
      end

      private def self.floor_glsl(colour : String) : String
        <<-GLSL
        #undef main
        uniform vec4 #{FLOOR_INK};
        uniform vec4 #{FLOOR_FILL};
        uniform float #{FLOOR_RATIO};
        vec3 burl_floor_linear(vec3 c) {
            c = clamp(c, 0.0, 1.0);
            return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
        }
        vec3 burl_floor_srgb(vec3 c) {
            c = max(c, 0.0);
            return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
        }
        float burl_floor_luminance(vec3 linear) {
            return dot(linear, vec3(0.2126, 0.7152, 0.0722));
        }
        void main() {
            #{FLOOR_MAIN}();
            vec3 ground = burl_floor_linear(#{colour}.rgb);
            vec3 fill = burl_floor_linear(#{FLOOR_FILL}.rgb);
            float lg = burl_floor_luminance(ground);
            float lf = burl_floor_luminance(fill);
            float li = burl_floor_luminance(burl_floor_linear(#{FLOOR_INK}.rgb));
            bool dark_ink = li <= lf;
            float target = dark_ink
                ? #{FLOOR_RATIO} * (li + 0.05) - 0.05
                : (li + 0.05) / #{FLOOR_RATIO} - 0.05;
            if (dark_ink ? lg < target : lg > target) {
                float span = lf - lg;
                float t = abs(span) < 1e-6 ? 1.0 : clamp((target - lg) / span, 0.0, 1.0);
                #{colour}.rgb = burl_floor_srgb(mix(ground, fill, t));
            }
        }

        GLSL
      end
    end
  end
end
