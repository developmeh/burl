module Burl
  module UI
    # Where a released drag pins a sticker, and where Place puts one (plan
    # 1857, ADR-0062 design F; Paul's item 1 A and the coordinator's rulings of
    # 2026-11-27 on the states the frames did not draw).
    #
    # - A drag released on the note's page pins there, even under the RUN bar's
    #   neighbourhood or while a recipe runs (rulings b and c): a sticker is
    #   not part of a recipe and a run is not asked.
    # - A drag released on the panel, on the RUN bar or panel, or off the page
    #   (the tree, the context pane, the footer) pins nothing (ruling a).
    # - Place, and Enter, put the chosen sticker in the middle of the visible
    #   page (ruling d).
    #
    # Pure geometry, so each ruling is specced on the host.
    module StampDrop
      alias Rect = {Int32, Int32, Int32, Int32}

      def self.in?(rect : Rect, x : Int32, y : Int32) : Bool
        x >= rect[0] && x < rect[0] + rect[2] && y >= rect[1] && y < rect[1] + rect[3]
      end

      # Whether a drag released at (`x`, `y`) pins: on the `page` and on none
      # of the `blocked` rectangles (the panel, the RUN bar and its panel).
      def self.pins?(x : Int32, y : Int32, page : Rect, blocked : Array(Rect)) : Bool
        in?(page, x, y) && blocked.none? { |rect| in?(rect, x, y) }
      end

      # The top-left of a `side` square centred on the visible `page`.
      def self.middle(page : Rect, side : Int32) : {Int32, Int32}
        {page[0] + (page[2] - side) // 2, page[1] + (page[3] - side) // 2}
      end
    end
  end
end
