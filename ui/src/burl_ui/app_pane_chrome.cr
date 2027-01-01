module Burl
  module UI
    @[Part("window")]
    class App
      # The controls drawn over or beside the panes, which belong to no pane.
      # Nav (`#tree_press_route`), the editor (`#edit_body_press`) and
      # `#handle_click` all ask `#pane_chrome_at`, so a control cannot be drawn
      # and answered in one view only. A control added here is added to
      # `ui/spec/pane_chrome_app_spec.cr` too, which does not compile without
      # it. Asked in this order.
      enum PaneChrome
        PathRow
        LinkSearch
        EmptyRecent
        PairingStrip
        EmptyGet
        Footer
        RecipeRun
        RecipeFix
        RecipeExample

        # The RUN bar, its panel and the buttons a recipe draws in its text,
        # which a press reaches with the editor kept open (BARHIT).
        def recipe? : Bool
          recipe_run? || recipe_fix? || recipe_example?
        end
      end

      # The control under (px, py) as the last frame drew it, or nil.
      def pane_chrome_at(px : Int32, py : Int32) : PaneChrome?
        PaneChrome.values.find { |control| pane_chrome_hit?(control, px, py) }
      end

      private def pane_chrome_hit?(control : PaneChrome, px : Int32, py : Int32) : Bool
        case control
        in .path_row?      then path_row_hit?(px, py)
        in .link_search?   then !link_search_hit(px, py).nil?
        in .empty_recent?  then !empty_recent_hit(px, py).nil?
        in .pairing_strip? then !pairing_strip_hit(px, py).nil?
        in .empty_get?     then !empty_get_hit(px, py).nil?
          # While the bell's popup is open every press is its own, a press
          # outside it too.
        in .footer?     then @mode == Mode::Bell || !footer_target_at(px, py).nil?
        in .recipe_run? then !to_accept_page_shown? && on_recipe_run?(px, py)
          # The To accept page covers the recipe's buttons.
        in .recipe_fix?     then !to_accept_page_shown? && !recipe_fix_button_at(px, py).nil?
        in .recipe_example? then !to_accept_page_shown? && !recipe_example_button_at(px, py).nil?
        end
      end

      private def press_pane_chrome!(control : PaneChrome, px : Int32, py : Int32) : Nil
        case control
        in .path_row?       then path_row_click(px, py)
        in .link_search?    then click_link_search?(px, py)
        in .empty_recent?   then click_empty_recent?(px, py)
        in .pairing_strip?  then pairing_strip_hit(px, py).try { |action| @actions[action].call }
        in .empty_get?      then empty_get_hit(px, py).try(&.call)
        in .footer?         then footer_target_clicked!(px, py)
        in .recipe_run?     then recipe_run_clicked!(px, py)
        in .recipe_fix?     then recipe_fix_clicked!(px, py)
        in .recipe_example? then recipe_example_button_clicked!(px, py)
        end
      end

      # The arm `#handle_click` takes before any pane. True when the press was
      # a control's and has been acted on.
      private def pane_chrome_clicked!(px : Int32, py : Int32) : Bool
        control = pane_chrome_at(px, py) || return false
        press_pane_chrome!(control, px, py)
        true
      end
    end
  end
end
