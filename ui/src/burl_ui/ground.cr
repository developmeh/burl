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
    end
  end
end
