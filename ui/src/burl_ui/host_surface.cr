require "raylib-compose"

module Burl
  module UI
    # A strip of the window declared through the composition kit whose
    # drawing is still `App`'s own (#571 slice 3, the plan's "plus the two
    # offer strips"): the shader-trust offer (ADR-0023 §5, #124) and the
    # guidance offer (#525).
    #
    # A `Surface` rather than a `Panel`, because a strip covers nothing:
    # it is laid out in the stack above the footer, the panes stop where
    # it starts (`#content_h`), and it is never the frame's overlay. The
    # host hands it its rectangle, as the footer's is handed in.
    #
    # **And the two in-body cards (#571 slice 4)**: the link picker (#41)
    # and the write-conflict hover card (#338). They float over the body
    # text and are clipped by its scissor; they cover nothing and are
    # never the overlay, so they are surfaces too, handed the body pane
    # they are clipped to. Each places itself inside it, as it always
    # has.
    #
    # **And the tree tooltip** (plan 285, BUG TOOLTIP): a box over a tree
    # row that may run across the body and the CONTEXT pane, so it is
    # handed its own box rather than a pane, and declares `tree.tooltip`
    # over it only while one is showing. The rows under it say so as
    # `occluded`, but it is never the frame's overlay: it is not a panel,
    # and opening any panel hides it.
    #
    # Like `HostPanel`, the draw delegates to the `App` method that did
    # it before, so every raylib call stays where it was and no pixel can
    # move. The declaration owns the name and the regions.
    class HostSurface
      include RaylibCompose::Surface

      enum Id
        ShaderOffer
        GuidanceOffer
        LinkPicker
        ConflictHover
        TreePane
        Divider
        BodyPane
        ContextPane
        TreeTooltip
        AuthorCard
      end

      module Host
        abstract def host_surface_draw(id : Id) : Nil
        # The body pane's region name, which is state: `body.results`
        # while a result list is shown, `body` while a note is, nothing
        # while neither is (#571 slice 5, from `#layout_regions`).
        abstract def host_body_region_name : String?
      end

      getter id : Id

      def initialize(@host : Host, @id : Id)
      end

      # The region name each surface declares. The body pane's is the host's
      # state (`body.results` while a result list is shown, `body` while a
      # note is), read here as well as in `#each_region` so the two cannot
      # disagree (the support seat, on slice 5: this arm said `body` on
      # every frame, false on the 41 `body.results` ones, and nothing read
      # it). While the pane shows neither it declares no region, and its
      # name is then the pane's own, `body`.
      def name : String
        case @id
        in .shader_offer?   then "panel.shader_offer"
        in .guidance_offer? then "panel.guidance_offer"
        in .link_picker?    then "link_picker"
        in .conflict_hover? then "body.conflict_hover"
        in .tree_pane?      then "tree"
        in .divider?        then "divider"
        in .body_pane?      then @host.host_body_region_name || "body"
        in .context_pane?   then "context"
        in .tree_tooltip?   then "tree.tooltip"
        in .author_card?    then "body.author_card"
        end
      end

      # `App`'s own drawer. It runs on every frame, visible or not, and
      # the drawer decides whether anything is shown: each strip empties
      # its recorded buttons when it is hidden (a dismissed offer must not
      # leave clickable rectangles in the manifest), and each card returns
      # early when it has nothing to show.
      def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
        @host.host_surface_draw(@id)
      end

      # Its own name, then the umbrella `panel` every decoratable panel
      # shares (ADR-0024 §10: panels are reached through `panels >`), over
      # the rectangle it is handed, in that order. The strips were declared
      # that way before, and the order is `Regions.innermost`'s tie-break.
      # No `.border` ring, which is what keeps `region-drawn-check`'s
      # rule 5 from reading a strip as a covering panel.
      #
      # The two in-body cards (#571 slice 4) declare less. The conflict
      # hover card (#338) declares its own name only, over its own card
      # (its `.border` ring is recorded by its drawer, as every panel's
      # is); it is `body.`, not `panel.`, because it is a card inside the
      # body that covers nothing. The link picker declares nothing: it
      # has never had a region, only its rows in the manifest.
      def each_region(rect : RaylibCompose::Rect, & : String, RaylibCompose::Rect ->) : Nil
        case @id
        in .shader_offer?, .guidance_offer?
          yield name, rect
          yield "panel", rect
        in .conflict_hover?, .author_card?
          yield name, rect
        in .link_picker?
          nil
        in .tree_pane?, .divider?, .context_pane?
          yield name, rect
        in .body_pane?
          yield name, rect if @host.host_body_region_name
        in .tree_tooltip?
          yield name, rect if rect.w > 0
        end
      end
    end
  end
end
