require "json"
require "raylib-cr"
require "burl-backend/burl/json_whole"
require "burl-backend/burl/router/control"
require "burl-backend/burl/router/wire"
require "./code_use_words"
require "./palette"
require "./router_page_view"

module Burl
  module UI
    module RouterWindow
      # What was done with one notebook's code, as its page shows it (Paul, REVIEW 3026 item 4, drawing 9): the service's
      # lines, what End access would end, and which lines were drawn, which is what a press answers. Plain Crystal over
      # the control socket; `PairsPage` keeps the service's sentence when it does not allow a press.
      class CodeUseNotice
        getter uses = [] of CodeUseWords::Use
        getter more = 0
        getter more_moved = 0
        getter access = CodeUseWords::Access.new
        # End access was pressed here, and it worked. Said until the next use, or until the page is left.
        getter? ended = false
        # The lines that were on the screen whole, each as often as it said then: what a press answers.
        getter drawn = [] of CodeUseWords::Use
        # Those of them when the button went down.
        @held : String? = nil

        def initialize(@notebook : String)
        end

        # A service from before this command says it is not one; the page then has no notice, and the rest of it works.
        def reload!(client : Burl::Router::Control::Client) : Nil
          take(client.call("code-uses", {"name" => @notebook}))
          @ended = false unless @uses.empty?
        rescue Burl::Router::Refused
        end

        def was_me!(client : Burl::Router::Control::Client) : Nil
          take(client.call("clear-code-uses", {"name" => @notebook, "seen" => seen}))
        end

        def end_access!(client : Burl::Router::Control::Client) : Nil
          take(client.call("end-code-access", {"name" => @notebook, "seen" => seen}))
          @ended = true
        end

        # The draw has `lines` in the box, and `visible` of them are on the screen now. One seen before and scrolled away
        # since counts as it was; one never seen does not count.
        def saw!(lines : Array(CodeUseWords::Use), visible : Array(CodeUseWords::Use)) : Nil
          before = @drawn
          @drawn = lines.compact_map do |use|
            visible.includes?(use) ? use : before.find { |was| was.id == use.id } # rule:usesscrolled
          end
        end

        # `12:3,15:1`, each such line's id and count, as `Serve::CodeUses.seen_from` reads it.
        def seen : String
          @held || said
        end

        # The button went down: a line that comes before it is up is not answered.
        def hold! : Nil
          @held = said
        end

        private def said : String
          @drawn.join(',') { |use| "#{use.id}:#{use.count}" }
        end

        # What a scenario states: {"code_uses": {"lines": [{kind, address, count, at: "14:32", today}], "more",
        # "more_moved", "showing", "browsers", "links", "sending", "requests", "ended"}}.
        def from_fixture!(spec : JSON::Any?, today : Time = Time.local.at_beginning_of_day) : Nil
          return unless spec
          @uses = (spec["lines"]?.try(&.as_a) || [] of JSON::Any).map_with_index do |each, i|
            hours, minutes = each["at"].as_s.split(':').map(&.to_i)
            CodeUseWords::Use.new(i.to_i64 + 1, each["kind"].as_s, each["address"].as_s,
              Burl::JsonWhole.of(each["count"]?) || 1, today + hours.hours + minutes.minutes)
          end
          @more = Burl::JsonWhole.of(spec["more"]?) || 0
          @more_moved = Burl::JsonWhole.of(spec["more_moved"]?) || 0
          @access = CodeUseWords::Access.new(spec["showing"]?.try(&.as_bool?) || false, Burl::JsonWhole.of(spec["browsers"]?) || 0,
            Burl::JsonWhole.of(spec["links"]?) || 0, Burl::JsonWhole.of(spec["sending"]?) || 0,
            Burl::JsonWhole.of(spec["requests"]?) || 0)
          @ended = spec["ended"]?.try(&.as_bool?) || false
        end

        private def take(answer : JSON::Any) : Nil
          return unless answer.as_h?
          list = Burl::Router::CodeUseList.from_json(answer.to_json)
          @uses = list.lines.map { |row| CodeUseWords::Use.new(row.id, row.kind, row.address, row.count, Time.unix(row.at)) }
          @more = list.more
          @more_moved = list.more_moved
          @access = CodeUseWords::Access.new(list.showing, list.browsers, list.links, list.sending, list.requests)
        end
      end

      class PairsPage
        getter code_uses : CodeUseNotice { CodeUseNotice.new(@name) }

        def code_was_me!(client : Burl::Router::Control::Client) : Bool
          # A line that was not on the screen is left, and the page shows it.
          answer_code_use { code_uses.was_me!(client) }.tap { |answered| scroll_to_notice! if answered }
        end

        def end_code_access!(client : Burl::Router::Control::Client) : Bool
          answer_code_use { code_uses.end_access!(client) }
        end

        private def answer_code_use(& : -> Nil) : Bool
          yield
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end
      end

      class PairsHits
        property end_access : Box = {0, 0, 0, 0}
        property was_me : Box = {0, 0, 0, 0}
      end

      module PairsDraw
        USE_LINE_H   = 19
        USE_TEXT_H   = 15
        USE_BUTTON_H = 28
        USES_DRAWN   =  4
        # The box without its use lines: the heading, two sentences, the buttons and the room round them.
        USES_FIXED_H = 116
        # And of that, what is above them.
        USES_TOP_H = 31
        # Between the waiting card above the notice and the notice: small, so that on the smallest page both the card and
        # the notice's heading are whole.
        FIRST_CARD_GAP = 4

        # The lines the box has, how many are left out of it, and its height. As many lines as leave room above `limit`
        # for a waiting request's card, and at least one.
        private def self.uses_box(page : PairsPage, y : Int32, limit : Int32) : {Array(CodeUseWords::Use), String?, Int32}
          notice = page.code_uses
          room = limit - y - USES_FIXED_H - USE_LINE_H - (page.cards.empty? ? 0 : REQUEST_H + 10)
          drawn, folded, folded_moved = CodeUseWords.fold(notice.uses, (room // USE_LINE_H).clamp(1, USES_DRAWN))
          more = CodeUseWords.more(notice.more + folded, notice.more_moved + folded_moved)
          ends = CodeUseWords.ends(notice.access, page.name)
          {drawn, more, USES_FIXED_H + (drawn.size + (more ? 1 : 0) - (ends ? 0 : 1)) * USE_LINE_H}
        end

        # What is under the code, from `y` to `limit`. With no notice it is laid out as it always was. With one, the card
        # that is dropped soonest comes first, then the notice, then the other cards; and it scrolls when there is no room
        # for these, one more card, a key and a browser.
        def self.under_code(page : PairsPage, y : Int32, limit : Int32) : PageView
          return PageView.new(y, limit, 0, false, y) if page.code_uses.uses.empty?
          box = uses_box(page, y, limit)[2] + 10
          count = page.cards.size
          first = count > 0 ? REQUEST_H + FIRST_CARD_GAP : 0
          cards = first + {count - 1, 0}.max * (REQUEST_H + 10)
          keys = 28 + (page.keys.empty? ? 30 : page.keys.size * KEY_H + 12)
          browsers = page.browsers.empty? ? 0 : 28 + page.browsers.size * KEY_H
          least = box + first + (count > 1 ? REQUEST_H + 10 : 0) + 28 + (page.keys.empty? ? 30 : KEY_H) +
                  (browsers == 0 ? 0 : 28 + KEY_H + 12)
          PageView.new(y, limit, box + cards + keys + browsers, least > limit - y, y + first)
        end

        # The first waiting card, above the notice; only while there is one. Returns where the notice goes.
        private def self.first_card(page : PairsPage, y : Int32, w : Int32, faces : Faces, hits : PairsHits) : Int32
          return y if page.code_uses.uses.empty? || page.cards.empty?
          requests(page, page.cards.first(1), y, y, w, faces, hits) - 10 + FIRST_CARD_GAP
        end

        # The cards that come after the notice.
        private def self.later_cards(page : PairsPage) : Array(WaitingRequest | BrowserRequest)
          page.code_uses.uses.empty? ? page.cards : page.cards.skip(1)
        end

        # How much of the page the notice takes, for `PairsPage#placed!`.
        private def self.notice_height(page : PairsPage, view : PageView) : Int32
          return uses_box(page, view.top, view.bottom)[2] unless page.code_uses.uses.empty?
          page.code_uses.ended? ? USE_LINE_H + 8 : 0
        end

        # That part, scrolled, cut to its room, with its bar in the margin.
        private def self.scrolled(page : PairsPage, view : PageView, width : Int32, faces : Faces, hits : PairsHits, now : Time) : Nil
          w = width - 2 * MARGIN
          page.held_to!(view.content, view.height)
          y = view.top - page.scroll.offset
          all = y + view.content + REQUEST_H
          Raylib.begin_scissor_mode(0, view.top, width, view.height)
          y = first_card(page, y, w, faces, hits)
          y = code_uses(page, view, y, w, faces, hits, now)
          y = requests(page, later_cards(page), y, all, w, faces, hits)
          y = keys(page, y, all, w, faces, hits, now)
          browsers(page, y, all, w, faces, hits, now)
          Raylib.end_scissor_mode
          hits.clip!(view)
          track = {width - MARGIN + 8, view.top, 6, view.height}
          page.scroll_bar.drawn(track)
          x, top, bar_w, h = track
          thumb_y, thumb_h = page.scroll.thumb(h)
          Raylib.draw_rectangle(x, top, bar_w, h, Chrome.control)
          Raylib.draw_rectangle(x, top + thumb_y, bar_w, thumb_h, Chrome.thumb)
          outline(x, top, bar_w, h, Chrome.border)
        end

        # The notice, in its amber box. Returns where the next thing goes.
        private def self.code_uses(page : PairsPage, view : PageView, y : Int32, w : Int32, faces : Faces, hits : PairsHits,
                                   now : Time) : Int32
          notice = page.code_uses
          if notice.uses.empty?
            notice.saw!(notice.uses, notice.uses)
            return y unless notice.ended?
            text(faces.regular, CodeUseWords::ENDED, MARGIN, y + 2, 13, Palette.text)
            return y + USE_LINE_H + 8
          end
          drawn, more, h = uses_box(page, view.top, view.bottom)
          visible = drawn.each_with_index.compact_map do |use, i|
            use if view.shows?(y + USES_TOP_H + i * USE_LINE_H, USE_TEXT_H)
          end
          notice.saw!(drawn, visible.to_a)
          ends = CodeUseWords.ends(notice.access, page.name)
          Raylib.draw_rectangle(MARGIN, y, w, h, Palette.remark_band)
          outline(MARGIN, y, w, h, Palette.remark)
          x = MARGIN + 14
          at = y + 10
          text(faces.bold, CodeUseWords.router_heading(page.name), x, at, 14, Palette.text)
          at += USE_LINE_H + 2
          lines = drawn.map { |use| {CodeUseWords.router_line(use, now), Palette.text} }
          more.try { |line| lines << {line, Palette.text} }
          lines << {"#{CodeUseWords::ADDRESS} #{CodeUseWords::STAYS}", Palette.muted}
          ends.try { |line| lines << {line, Palette.text} }
          lines.each do |line, color|
            text(faces.regular, wrap(line, w - 28, faces.regular, 13).first, x, at, 13, color)
            at += USE_LINE_H
          end
          if notice.access.none?
            hits.was_me = {x, at + 6, 110, USE_BUTTON_H}
            button(hits.was_me, CodeUseWords::OK, faces)
          else
            hits.end_access = {x, at + 6, 110, USE_BUTTON_H}
            hits.was_me = {x + 120, at + 6, 110, USE_BUTTON_H}
            button(hits.end_access, CodeUseWords::END_ACCESS, faces)
            button(hits.was_me, CodeUseWords::WAS_ME, faces)
          end
          y + h + 10
        end
      end
    end
  end
end
