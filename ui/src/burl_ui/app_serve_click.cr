require "./app"
require "./app_pull"
require "./app_pair"

module Burl
  module UI
    # A click on the Serve panel's address or code field (plan 281,
    # SERVECLICKFOCUS). Kept beside `app_serve.cr`, which calls it from the
    # release edge in `#update_serve` and keeps the panel's state, so that
    # file stays under the 500-line shape limit. Writes no ivar of its own:
    # the focus moves through `#pull_focus_clicked!`.
    @[Part("window")]
    class App
      # A click on the address or the code field gives it the keyboard, as
      # a click does in the Tracing panel's two fields: otherwise the code
      # field is reachable only by somebody who knows Tab. Hit-tested
      # against where the last frame drew each field (`#draw_pull_ask`),
      # and only inside the band, where the fields have ink.
      #
      # Not while a fetch or a send runs, when the fields take no keys, and
      # not while Pair's word check or the passphrase field holds the
      # keyboard: a click there would draw a caret in a field that does not
      # get the typing. Tab keeps the same rule. The caret stays where it
      # was in the field: no field here places it from a click.
      def serve_field_click_at?(px : Int32, py : Int32) : Bool
        return false if transfer_running? || pair_checking || pair_unlock_field
        return false unless serve_in_band?(px, py)
        field = if serve_rect_hit?(@pull_url_rect, px, py)
                  "url"
                elsif serve_rect_hit?(@pull_code_rect, px, py)
                  "code"
                end
        return false unless field
        pull_focus_clicked!(field)
        true
      end

      private def serve_rect_hit?(rect : Tuple(Int32, Int32, Int32, Int32)?, px : Int32, py : Int32) : Bool
        return false unless r = rect
        px >= r[0] && px < r[0] + r[2] && py >= r[1] && py < r[1] + r[3]
      end

      # A script's `click:x:y` in the panel: the click-away outside it, and
      # inside it what a release does to a row or a field. The code and
      # address lines are not reached; they copy and open.
      def serve_scripted_click(px : Int32, py : Int32) : Nil
        unless in_serve_panel?(px, py)
          @actions["escape"].call
          return
        end
        return if serve_in_band?(px, py) && disc_click_at?(px, py)
        serve_field_click_at?(px, py)
      end
    end
  end
end
