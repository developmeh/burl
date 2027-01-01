require "raylib-cr/raygui"
require "./app_serve"
require "./app_serve_code"
require "./code_use_words"

module Burl
  module UI
    # The notice that a code was used, in the Serve panel under the code and
    # in the footer while the panel is closed (Paul, REVIEW 3026 item 4,
    # drawings 7 and 8). It stays until a person answers it, after Stop too.
    @[Part("window")]
    class App
      CODE_USE_BUTTON_W = 130

      # The uses of the open notebook's code, and which file they are about.
      # Kept here and not by the host, so they outlast Stop and Start.
      @code_uses_held : {String, Burl::Serve::CodeUses}? = nil
      @code_uses_seen_version = 0_i64
      # The lines that were on the screen, each as often as it said then: what
      # "It was me" and End access answer. A small window scrolls the panel,
      # so a line the panel has may not have been.
      @code_uses_drawn = [] of {Int64, Int32}
      # "It was me" left a line that was not: the next draw scrolls to it.
      @code_uses_reveal = false
      @code_uses_lines : Array(String)? = nil
      # What End access would end, pinned by a scenario.
      @code_access_pinned : CodeUseWords::Access? = nil
      @code_use_now_pinned : Time? = nil

      def code_uses : Burl::Serve::CodeUses
        held = @code_uses_held
        return held[1] if held && held[0] == @db.path
        fresh = Burl::Serve::CodeUses.new
        @code_uses_held = {@db.path, fresh}
        @code_uses_seen_version = 0_i64
        @code_uses_drawn.clear
        fresh
      end

      # `Serve::Host#handled` when last looked at.
      @serve_handled_seen = 0_i64

      # Once a pass: a request the host answered since the last pass may
      # have changed what the Serve panel or the footer shows, and came in
      # with no key pressed (plan 1509 IDLECPU).
      private def notice_serve_requests! : Nil
        notice_code_uses!
        handled = @serve_host.try(&.handled) || return
        return if handled == @serve_handled_seen
        @serve_handled_seen = handled
        async_changed!
      end

      # Once a pass, beside `#notice_serve_requests!`: a use is drawn as it
      # begins, and a long fetch is not answered for a while.
      private def notice_code_uses! : Nil
        version = code_uses.version
        return if version == @code_uses_seen_version
        @code_uses_seen_version = version
        async_changed!
      end

      # "It was me": clears the lines that were on the screen, and no use
      # since. A line that was not is scrolled to.
      def code_was_me! : Nil
        code_uses.clear!(@code_uses_drawn)
        @code_uses_drawn.clear
        @code_uses_reveal = !code_uses.empty? # rule:usesreveal
        async_changed!
      end

      # End access: what codes opened ends, the lines that were drawn clear,
      # and the footer says it is done.
      def end_code_access! : Nil
        @serve_host.try(&.end_code_access!)
        # And what a host that was stopped still answers.
        code_uses.end_answering!
        code_uses.clear!(@code_uses_drawn)
        serve_notice!(CodeUseWords::ENDED)
      end

      # The panel drew `seen`, but for the lines at `hidden`, which were
      # scrolled away. One seen before and hidden now counts as it was.
      def saw_code_uses!(seen : Array({Int64, Int32}), hidden : Set(Int32)) : Nil
        before = @code_uses_drawn.to_h
        @code_uses_drawn = seen.each_with_index.compact_map do |(id, count), i|
          hidden.includes?(i) ? before[id]?.try { |was| {id, was} } : {id, count}
        end.to_a
      end

      # The footer's part, with the panel closed.
      private def code_use_footer : String?
        return nil if @mode.serve?
        code_uses.foremost.try { |line| CodeUseWords.footer(code_use_of(line), code_use_now) }
      end

      # `FooterSurface::Host`: the end of the file zone's line that is this
      # notice, and drawing it in the notice's color.
      def footer_file_notice : String?
        notice = code_use_footer || return nil
        footer_file_details.ends_with?(notice) ? notice : nil
      end

      def footer_notice_draw(text : String, x : Int32, y : Int32, size : Int32) : Nil
        draw_text(text, x, y, size, Palette.remark)
      end

      private def code_use_of(line : Burl::Serve::CodeUses::Line) : CodeUseWords::Use
        CodeUseWords::Use.new(line.id, line.kind.to_s.underscore, line.address, line.count, line.at)
      end

      # Today, for whether a line needs its day.
      private def code_use_now : Time
        @code_use_now_pinned || Time.local
      end

      # What End access would end. After Stop, only what is still being sent.
      def code_access : CodeUseWords::Access
        return @code_access_pinned.not_nil! if @code_access_pinned
        open = @serve_host.try(&.code_access_open) || Burl::Serve::CodeUses::Access.new(sending: code_uses.sending)
        CodeUseWords::Access.new(open.showing, open.browsers, open.links, open.sending, open.requests)
      end

      # The box under the code. Draws nothing, and takes no room, when no use
      # waits for an answer.
      private def draw_code_uses(x : Int32, row : Int32, text_w : Int32) : Int32
        view = code_uses.view
        @code_uses_lines = nil
        if view.lines.empty?
          @code_uses_drawn.clear
          @code_uses_reveal = false
          return row
        end
        uses = view.lines.map { |line| code_use_of(line) }
        now = code_use_now
        access = code_access
        inner = text_w - 2 * SERVE_PANEL_PAD
        lines = [] of {String, Raylib::Color}
        uses.each { |use| lines << {CodeUseWords.line(use, now), Palette.text} }
        CodeUseWords.more(view.more, view.more_moved).try { |text| lines << {text, Palette.text} }
        lines << {CodeUseWords::ADDRESS, Palette.muted}
        CodeUseWords.ends(access, that: CodeUseWords.one_sign_in?(uses, view.more))
          .try { |text| lines << {text, Palette.text} }
        lines << {CodeUseWords::STAYS, Palette.text}
        drawn = lines.each_with_index.flat_map do |(text, color), i|
          Footer.wrap(text, inner, SERVE_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.map { |part| {part, color, i} }
        end.to_a
        row += SERVE_PANEL_PAD // 2
        left = x + SERVE_PANEL_PAD
        height = SERVE_PANEL_PAD + (1 + drawn.size) * SERVE_LINE_H + SERVE_CONTROL_H + SERVE_PANEL_PAD
        Raylib.draw_rectangle(left, row, text_w, height, Palette.remark_band)
        draw_thin_outline(left, row, text_w, height, Palette.remark)
        at = row + SERVE_PANEL_PAD
        draw_text(CodeUseWords::HERE, left + SERVE_PANEL_PAD, at, MENU_FONT_SIZE, Palette.text, Fonts::Face::Bold)
        at += SERVE_LINE_H
        band_top, band_h = serve_scroll_band
        hidden = Set(Int32).new
        drawn.each do |text, color, i|
          draw_text(text, left + SERVE_PANEL_PAD, at, MENU_FONT_SIZE, color)
          hidden << i if at < band_top || at + MENU_FONT_SIZE > band_top + band_h
          at += SERVE_LINE_H
        end
        # The panel's first frame is about to scroll to its field.
        saw_code_uses!(view.seen, hidden) unless @serve_reveal_focus
        reveal_code_uses!(row)
        buttons = access.none? ? { {CodeUseWords::OK, "serve-was-me"} } : { {CodeUseWords::END_ACCESS, "serve-end-access"}, {CodeUseWords::WAS_ME, "serve-was-me"} }
        buttons.each_with_index do |(label, action), i|
          code_use_button(left + SERVE_PANEL_PAD + i * (SERVE_PANEL_PAD + CODE_USE_BUTTON_W), at, label, action)
        end
        @code_uses_lines = [CodeUseWords::HERE] + lines.map(&.[0]) + buttons.map(&.[0]).to_a
        row + height + SERVE_PANEL_PAD // 2
      end

      private def reveal_code_uses!(top : Int32) : Nil
        return unless @code_uses_reveal
        @code_uses_reveal = false
        return if @code_uses_drawn.size == code_uses.view.lines.size
        reveal_serve_row!(top)
      end

      private def code_use_button(left : Int32, top : Int32, label : String, action : String) : Nil
        rect = Raylib::Rectangle.new(x: left.to_f32, y: top.to_f32,
          width: CODE_USE_BUTTON_W.to_f32, height: SERVE_CONTROL_H.to_f32)
        @actions[action].call if Raygui.button(rect, label) != 0
      end

      # What a scenario pins, since the harness cannot make a use over the
      # network: what was done, from where, the day of December 2026 and the
      # time. Drawings 7 and 8's.
      PIN_DRAWN = ["Fetched 192.168.1.77 25 14:32", "SignedIn 192.168.1.77 25 14:33"]
      # Sign-ins from two addresses.
      PIN_BROWSERS = ["Fetched 192.168.1.77 25 14:32", "SignedIn 192.168.1.77 25 14:33", "SignedIn 192.168.1.80 25 14:40"]
      # A phone that asked to pair and waits for Allow.
      PIN_ASKED = ["AskedToLink 192.168.1.61 25 14:31"]
      # The fullest box: four lines, one of the day before and one with a
      # count, and nine more.
      PIN_FULL = Array.new(4) { |i| "FetchedPart 192.168.1.#{61 + i} 24 20:0#{i}" } +
                 Array.new(3) { |i| "AskedToLink 192.168.1.#{65 + i} 24 20:1#{i}" } +
                 ["SignedIn 192.168.1.77 24 20:20", "SignedIn 192.168.1.80 24 20:21", "FetchedPart 192.168.1.71 24 22:10",
                  "Sent 192.168.1.72 25 13:01", "Sent 192.168.1.72 25 13:03", "Sent 192.168.1.72 25 13:05",
                  "Fetched 192.168.1.77 25 14:32", "FetchedPart 192.168.1.78 25 14:33"]

      # Drawn as on 25 December 2026, so a golden says the same on any day.
      def pin_code_uses!(done : Array(String) = PIN_DRAWN, access : CodeUseWords::Access = CodeUseWords::Access.new(true, 1)) : Nil
        at = Time.local(2026, 12, 25)
        uses = Burl::Serve::CodeUses.new(clock: -> { at })
        done.each do |each|
          kind, address, day, clock = each.split(' ')
          hours, minutes = clock.split(':').map(&.to_i)
          at = Time.local(2026, 12, day.to_i, hours, minutes)
          uses.note!(Burl::Serve::CodeUses::Kind.parse(kind), address)
        end
        @code_uses_held = {@db.path, uses}
        @code_access_pinned = access
        @code_use_now_pinned = Time.local(2026, 12, 25, 15, 0)
      end
    end
  end
end
