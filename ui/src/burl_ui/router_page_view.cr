require "burl-backend/burl/json_whole"
require "raylib-widgets/scrollbar"
require "./pane_scrollbar"

module Burl
  module UI
    module RouterWindow
      # What is under the code on a notebook's page, when a notice that a code was used takes its room: how tall it all
      # is, and the part of the window it has. It scrolls when it does not fit; then nothing in it is left out, and it
      # ends above the service's sentence and the status line.
      #
      # `notice_top` is where the notice starts before any scrolling: under one waiting card, when one waits.
      record PageView, top : Int32, bottom : Int32, content : Int32, scrolls : Bool, notice_top : Int32 do
        def scrolls? : Bool
          scrolls
        end

        def height : Int32
          {bottom - top, 0}.max
        end

        # Whether a line of text at `y` is on the screen whole.
        def shows?(y : Int32, h : Int32) : Bool
          !scrolls? || (y >= top && y + h <= bottom)
        end
      end

      class PairsPage
        # One notch of the wheel: small enough that a waiting card is on the screen whole on the way past.
        WHEEL_STEP = 54

        # How far that part is scrolled. The draw gives it the height and the room, which holds it to the end when
        # something leaves; something that arrives moves nothing.
        getter scroll = RaylibWidgets::Scrollbar.new
        getter scroll_bar = PaneScrollbar.new
        # How long after something under the code moved by itself its buttons take no press: the pointer may be over
        # another one than the person aimed at.
        SETTLE = 0.5.seconds

        # What the button that is held down went down on.
        @down_on : PairsHits::Target? = nil
        # The waiting cards as last drawn, in order, and where they and the notice were; and when that last changed.
        @placed : {Array(String), Int32, Int32}? = nil
        @moved_at : Time::Instant? = nil
        # When the first card or the notice last moved: a card that comes or goes under them moves neither.
        @front_moved_at : Time::Instant? = nil
        # How far down to scroll for the notice to be at the top.
        @notice_down = 0

        # The draw put the cards and the notice at `view`, the notice `notice_h` tall.
        def placed!(view : PageView, notice_h : Int32, now : Time::Instant = Time.instant) : Nil
          @notice_down = view.notice_top - view.top
          placed = {cards.map(&.id), view.top, notice_h}
          before = @placed
          return if placed == before
          @placed = placed
          return unless before
          @moved_at = now
          @front_moved_at = now unless {before[0].first?, before[1], before[2]} == {placed[0].first?, placed[1], placed[2]}
        end

        # What is under the code is `content` tall in `room`. When that alone moves the page, as when a card or a key leaves
        # at its end, all of it moved by itself.
        def held_to!(content : Int32, room : Int32, now : Time::Instant = Time.instant) : Nil
          was = @scroll.offset
          @scroll.update(content, room)
          @moved_at = @front_moved_at = now unless @scroll.offset == was
        end

        # When what `target` is on last moved by itself; nil for what is above the code.
        private def moved_at(target : PairsHits::Target?) : Time::Instant?
          return unless PairsHits.under_code?(target) && target
          first = @placed.try(&.[0].first?)
          front = PairsHits::NOTICE.includes?(target[0]) || (PairsHits::CARD.includes?(target[0]) && target[1] == first)
          front ? @front_moved_at : @moved_at # rule:usesfront
        end

        def scroll_to_notice! : Nil
          @scroll.scroll_to(@notice_down)
        end

        # A scenario's `"scroll"`: pixels from the top, or "end". The first draw holds it to the end.
        def scroll_from_fixture(spec : JSON::Any?) : Nil
          return unless spec
          offset = spec.as_s? == "end" ? Int32::MAX : (Burl::JsonWhole.of(spec) || raise "fixture scroll is neither a number nor \"end\": #{spec.inspect}")
          @scroll = RaylibWidgets::Scrollbar.new(Int32::MAX, 0, offset)
        end

        def scroll!(wheel : Float32, page_up : Bool, page_down : Bool) : Nil
          step = (-wheel * WHEEL_STEP).round.to_i
          step -= @scroll.visible if page_up
          step += @scroll.visible if page_down
          @scroll.scroll(step) unless step == 0
        end

        # One frame of the left button over `target`, what is drawn under the pointer. True when it came up on what it
        # went down on: the same button, of the same request, key or browser. The lines a notice's button answers are
        # those on the screen when it went down.
        def press?(target : PairsHits::Target?, down : Bool, up : Bool, now : Time::Instant = Time.instant) : Bool
          if down
            settling = moved_at(target).try { |moved| now - moved < SETTLE } || false
            @down_on = settling ? nil : target # rule:usessettle
            code_uses.hold!
          end
          return false unless up
          went_down = @down_on
          @down_on = nil
          !target.nil? && target == went_down # rule:usespress
        end
      end

      class PairsHits
        alias Box = {Int32, Int32, Int32, Int32}

        # A control's name, and the id or fingerprint it acts on, or "".
        alias Target = {String, String}

        ABOVE_CODE = {"back", "detach", "copy", "show", "hide", "receive", "forks", "sign-key"}

        NOTICE = {"end-access", "was-me"}
        CARD   = {"allow", "reject", "allow-browser", "reject-browser"}

        # Whether it is one of those the cards and the notice move.
        def self.under_code?(target : Target?) : Bool
          !target.nil? && !ABOVE_CODE.includes?(target[0])
        end

        # The control drawn under the pointer.
        def at(px : Int32, py : Int32) : Target?
          { {"back", @back}, {"detach", @detach}, {"copy", @copy_code}, {"show", @show_code}, {"hide", @hide_code},
           {"end-access", @end_access}, {"was-me", @was_me}, {"receive", @receive_tick}, {"forks", @forks_open},
           {"sign-key", @sign_key} }.each { |name, box| return {name, ""} if PairsHits.inside?(box, px, py) }
          { {"allow", @allow}, {"reject", @reject}, {"allow-browser", @allow_browser}, {"reject-browser", @reject_browser},
           {"sign-out", @sign_out}, {"stop", @stop}, {"start", @start}, {"remove", @remove} }.each do |name, list|
            PairsHits.find(list, px, py).try { |id| return {name, id} }
          end
          nil
        end

        # Of each button under the code, only the part inside the view takes a press.
        def clip!(view : PageView) : Nil
          self.end_access = clipped(@end_access, view)
          self.was_me = clipped(@was_me, view)
          {@allow, @reject, @allow_browser, @reject_browser, @sign_out, @stop, @start, @remove}.each do |list|
            list.map! { |id, box| {id, clipped(box, view)} } # rule:usesclip
          end
        end

        private def clipped(box : Box, view : PageView) : Box
          x, y, w, h = box
          top = {y, view.top}.max
          height = {y + h, view.bottom}.min - top
          height > 0 ? {x, top, w, height} : {0, 0, 0, 0}
        end
      end
    end
  end
end
