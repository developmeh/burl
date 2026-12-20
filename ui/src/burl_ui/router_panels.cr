require "./router_form"
require "./router_start"
require "./router_detach"
require "./router_lan"
require "./router_pairs"
require "raylib-widgets/scrollbar"
require "./pane_scrollbar"

module Burl
  module UI
    module RouterWindow
      # What is open over the notebook list at this moment (plan 1629, ROUTER-4b): the attach form, the
      # row a person has selected, the detach confirmation, and how a start of the service is going. One
      # object so the window's loop holds one thing and `Draw.frame` is given one thing; a render scenario
      # states it in its fixture and a person changes it with the mouse and keys (`router.cr`).
      class Panels
        property form : AttachForm?
        property dialog : DetachDialog?
        property selected : String?
        property attempt : StartAttempt?
        # A restart of the service in progress (to apply the LAN choice), and what the service said when it refused one.
        property restart : RestartAttempt?
        property lan_error : String?
        # One notebook's pairings page, open in place of the list (plan 1629, ROUTER-5; frame router-4s).
        property pairs : PairsPage? = nil
        # How far the notebook list is scrolled, in pixels, when its cards do not fit above the buttons and
        # the LAN section (bug ROUTERSCROLL). `Draw.frame` gives it the list's height and room every frame,
        # which clamps it after a resize or a detach.
        getter list = RaylibWidgets::Scrollbar.new
        # The list's bar: a drag on its thumb and a press on its track.
        getter list_bar = PaneScrollbar.new
        # The window's one `Jobs` (ADR-0051): work that must not hold the frame, today the Sign press (plan 2745, HK6e).
        # `router.cr`'s loop applies what finished, once a frame.
        getter jobs = Jobs.new

        # A scenario's `"scroll"`: pixels from the top, or "end". Asked for before anything is drawn, so the
        # list's height is not known yet; the first frame's `Scrollbar#update` clamps it.
        def scroll_list_to(offset : Int32) : Nil
          @list = RaylibWidgets::Scrollbar.new(Int32::MAX, 0, offset)
        end

        # One frame's wheel and Page Up / Page Down on the list: a notch moves one card (`card` pixels, a card
        # and its gap), wheel up toward the top; a page moves the list's own height. Held by the scrollbar,
        # which keeps it between the top and the end.
        def scroll_list!(wheel : Float32, page_up : Bool, page_down : Bool, card : Int32) : Nil
          step = (-wheel * card).round.to_i
          step -= @list.visible if page_up
          step += @list.visible if page_down
          @list.scroll(step) unless step == 0
        end

        def initialize(@form : AttachForm? = nil, @dialog : DetachDialog? = nil,
                       @selected : String? = nil, @attempt : StartAttempt? = nil,
                       @restart : RestartAttempt? = nil, @lan_error : String? = nil, @pairs : PairsPage? = nil)
        end

        # Whether Escape, pressed now, quits the window: nothing is open that it would close first, in the
        # order a person reads them (the confirmations, the page, the form, the selected row).
        def escape_quits? : Bool
          @dialog.nil? && @form.nil? && @pairs.nil? && @selected.nil?
        end

        # One Escape closes one thing.
        def escape! : Nil
          if @dialog
            @dialog = nil
          elsif (page = @pairs) && (held = page.held)
            held.confirming ? held.cancel : page.close_forks
          elsif (form = @form) && form.browser
            form.close_browser!
          elsif (page = @pairs) && page.removing
            page.cancel_remove
          elsif @pairs
            @pairs = nil
          elsif @form
            @form = nil
          else
            @selected = nil
          end
        end
      end
    end
  end
end
