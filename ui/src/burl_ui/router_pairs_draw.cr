require "raylib-cr"
require "./palette"
require "./chrome"
require "./router_pairs"
require "./router_status"
require "./router_code_uses"
require "./router_page_view"

module Burl
  module UI
    module RouterWindow
      # Where each control of the pairings page was drawn, so a click finds it (the window's loop reads these;
      # `PairsDraw.page` writes them while it draws). A box is {x, y, w, h}; a button of a waiting request or of
      # a key carries what it acts on (a request's id, a key's fingerprint).
      class PairsHits
        property back : Box = {0, 0, 0, 0}
        property detach : Box = {0, 0, 0, 0}
        property copy_code : Box = {0, 0, 0, 0}
        property remove_go : Box = {0, 0, 0, 0}
        property remove_stop : Box = {0, 0, 0, 0}
        property remove_cancel : Box = {0, 0, 0, 0}
        # Plan 1702: the Receiving tick and "Held forks...", and the Held forks page's Back, Close and its question.
        property receive_tick : Box = {0, 0, 0, 0}
        property forks_open : Box = {0, 0, 0, 0}
        property held_back : Box = {0, 0, 0, 0}
        property held_close : Box = {0, 0, 0, 0}
        property held_cancel : Box = {0, 0, 0, 0}
        property held_go : Box = {0, 0, 0, 0}
        # Plan 2583, PF3: Show a code, while none shows, and Hide, while one does.
        property show_code : Box = {0, 0, 0, 0}
        property hide_code : Box = {0, 0, 0, 0}
        # Plan 2745, HK6e: "Sign this computer's key", while it takes a press.
        property sign_key : Box = {0, 0, 0, 0}
        getter held_forget = [] of {String, Box}
        getter allow = [] of {String, Box}
        getter reject = [] of {String, Box}
        getter stop = [] of {String, Box}
        getter start = [] of {String, Box}
        getter remove = [] of {String, Box}
        # Plan 2583, PF5: Allow and Reject on a browser's card, and Sign out on a browser signed in, by sign-in id.
        getter allow_browser = [] of {String, Box}
        getter reject_browser = [] of {String, Box}
        getter sign_out = [] of {String, Box}

        def clear : Nil
          @back = @detach = @copy_code = @remove_go = @remove_stop = @remove_cancel = {0, 0, 0, 0}
          @receive_tick = @forks_open = @held_back = @held_close = @held_cancel = @held_go = {0, 0, 0, 0}
          @show_code = @hide_code = @sign_key = @end_access = @was_me = {0, 0, 0, 0}
          {@allow, @reject, @stop, @start, @remove, @held_forget, @allow_browser, @reject_browser, @sign_out}.each(&.clear)
        end

        def self.inside?(box : Box, px : Int32, py : Int32) : Bool
          x, y, w, h = box
          px >= x && px < x + w && py >= y && py < y + h
        end

        def self.find(list : Array({String, Box}), px : Int32, py : Int32) : String?
          list.find { |_, box| inside?(box, px, py) }.try(&.[0])
        end
      end

      # One notebook's pairings page and the confirmation to remove a link (plan 1629, ROUTER-5 and ROUTER-8;
      # frames router-4s and router-7 on REVIEW 1696 and REVIEW 1633). A pure function of the page and the window's
      # size, like `Draw.frame`: nothing here reads input or the service, so a render scenario states a page and
      # gets a frame. The helpers are small copies of `Draw`'s own, which are private to it.
      module PairsDraw
        MARGIN    =  24
        BAR_H     =  28
        STATUS_H  =  24
        REQUEST_H = 134
        KEY_H     =  54

        # The page, in place of the notebook list. `status` says where the service listens, for the address line, and
        # `key_signed` is what the notebook's list row says about this computer's key, for the Sign band.
        def self.page(page : PairsPage, status : ServiceStatus?, width : Int32, height : Int32, faces : Faces,
                      hits : PairsHits, now : Time = Time.local, key_signed : Bool? = nil) : Nil
          hits.clear
          w = width - 2 * MARGIN
          bottom = height - STATUS_H - 8
          error_lines = page.error ? wrap(page.error.not_nil!, w, faces.regular, 13).first(2) : [] of String
          bottom -= error_lines.size * 17 + 8 unless error_lines.empty?

          text(faces.regular, "< Notebooks", MARGIN, 38, 13, Palette.muted)
          hits.back = {MARGIN, 34, 110, 22}
          text(faces.bold, page.name, MARGIN, 62, 22, Palette.text)
          pill(page.state, page.state == "serving" ? Palette.seen_added : Chrome.error,
            MARGIN + width_of(faces.bold, page.name, 22) + 12, 66, faces)
          detach = {width - MARGIN - 130, 58, 130, 30}
          hits.detach = detach
          button(detach, "Detach...", faces)
          forks = {width - MARGIN - 130 - 10 - 130, 58, 130, 30}
          hits.forks_open = forks
          button(forks, page.forks_held > 0 ? "Held forks (#{page.forks_held})..." : "Held forks...", faces)
          address = status.try(&.url_for(page.address)) || page.address
          text(faces.mono, "#{address}    #{page.path}", MARGIN, 96, 12, Palette.muted)

          # Everything from the code down sits under the Sign band, when there is one.
          band = sign_band(page.sign_key.view(key_signed), w, faces, hits)
          text(faces.bold, "Code to pair a new device", MARGIN, 124 + band, 14, Palette.text)
          code_box(page, faces, hits, 144 + band)

          receiving(page, faces, hits, band)

          y = 214 + band
          # This router's words, under the code while it shows (plan 2583, PF3; frame f3-router-code-with-words).
          if words = page.words
            text(faces.regular, PairsPage::WORDS_LABEL, MARGIN, y + 2, 13, Palette.muted)
            text(faces.bold, words, MARGIN + 150, y + 2, 13, Palette.text)
          end
          # Which phone asked for the code that shows (PHONECODE; frame home-1-router-page), beside the words.
          page.asked.try { |asked| text(faces.regular, asked, MARGIN + ASKED_X, y + 2, 13, Palette.text) }
          y += WORDS_H if words || page.asked
          view = under_code(page, y, bottom)
          page.placed!(view, notice_height(page, view))
          if view.scrolls?
            scrolled(page, view, width, faces, hits, now)
          else
            page.held_to!(0, 0)
            page.scroll_bar.drawn(nil)
            y = first_card(page, y, w, faces, hits)
            y = code_uses(page, view, y, w, faces, hits, now)
            y = requests(page, later_cards(page), y, bottom - (KEY_H + 56), w, faces, hits)
            # Room under the keys for one row of "Browsers signed in" when any browser is (plan 2583, PF5).
            browsers_h = page.browsers.empty? ? 0 : 28 + KEY_H + 12
            y = keys(page, y, bottom - browsers_h, w, faces, hits, now)
            browsers(page, y, bottom, w, faces, hits, now)
          end

          error_lines.each_with_index { |line, i| text(faces.regular, line, MARGIN, bottom + 8 + i * 17, 13, Chrome.error) }
        end

        # The Sign band (plan 2745, HK6e; frame F7b): under the address line, the sentence at 13 px, and under it the
        # button, in the Serve panel's four states. With a button the band is 60 px, without one 30 px, and every line a
        # long sentence wraps onto adds a line's 17 px; with no band, nothing. Returns the band's height, which
        # everything from the code down moves by.
        SIGN_TOP      = 116
        SIGN_LINE_H   =  17
        SIGN_MAX      =   3
        SIGN_BUTTON_H =  28

        private def self.sign_band(view : KeySign::View?, w : Int32, faces : Faces, hits : PairsHits) : Int32
          return 0 unless view
          lines = wrap(view.line, w, faces.regular, 13).first(SIGN_MAX)
          lines.each_with_index { |line, i| text(faces.regular, line, MARGIN, SIGN_TOP + 4 + i * SIGN_LINE_H, 13, Palette.text) }
          extra = (lines.size - 1) * SIGN_LINE_H
          return 30 + extra if view.button.none?
          # This window's own button, not raygui's: the label at 14 px, spacing 1, and 14 px either side. Signing...
          # keeps the width, so nothing moves on the press.
          box = {MARGIN, SIGN_TOP + 24 + extra, width_of(faces.regular, SignKeyWords::LABEL, 14) + 28, SIGN_BUTTON_H}
          if view.button.press?
            hits.sign_key = box
            button(box, SignKeyWords::LABEL, faces)
          else
            # Greyed, and it takes no press.
            x, y, bw, bh = box
            Raylib.draw_rectangle(x, y, bw, bh, Chrome.control)
            outline(x, y, bw, bh, Chrome.border_quiet)
            text(faces.regular, SignKeyWords::BUSY_LABEL, x + 14, y + (bh - 14) // 2, 14, Palette.muted)
          end
          60 + extra
        end

        # Receiving (plan 1702; frames router-9a to router-9c): the tick that lets other devices send changes back into
        # this notebook, in the empty space right of the code, and one line on what the choice means. What cannot merge
        # is never decided here: it waits in the notebook until it is opened in burl, and this says how many.
        RECEIVING_X = 410

        private def self.receiving(page : PairsPage, faces : Faces, hits : PairsHits, dy : Int32) : Nil
          x = RECEIVING_X
          text(faces.bold, "Receiving", x, 124 + dy, 14, Palette.text)
          box = {x, 146 + dy, 20, 20}
          outline(box[0], box[1], box[2], box[3], Chrome.border)
          Raylib.draw_rectangle(box[0] + 4, box[1] + 4, 12, 12, Chrome.ink) if page.receive
          text(faces.regular, "Let other devices send changes back", x + 30, 149 + dy, 13, Palette.text)
          hits.receive_tick = {x, 142 + dy, 380, 28}
          if page.receive
            text(faces.regular, "other devices can send changes back into this notebook", x, 176 + dy, 12, Chrome.error)
          else
            text(faces.regular, "Off: a phone can fetch #{page.name} but not send to it.", x, 176 + dy, 12, Palette.muted)
          end
          if page.waiting_changes > 0
            noun = page.waiting_changes == 1 ? "change waits" : "changes wait"
            text(faces.regular, "#{page.waiting_changes} #{noun} in #{page.name}: open it in burl to decide.", x, 194 + dy, 12, Palette.remark)
          elsif page.receive
            text(faces.regular, "Changes that cannot merge wait in #{page.name} for burl.", x, 194 + dy, 12, Palette.muted)
          end
        end

        # The code box (plan 2583, PF3): while a code shows, "482 913", the seconds until it changes, how long it keeps
        # showing, Copy and Hide; while none does, "No code showing", why, and Show a code. Its right side is the same
        # width either way, so the Receiving column beside it does not move.
        CODE_BOX_W = 360
        CODE_BOX_H =  64
        WORDS_H    =  30
        ASKED_X    = 452

        private def self.code_box(page : PairsPage, faces : Faces, hits : PairsHits, y : Int32) : Nil
          outline(MARGIN, y, CODE_BOX_W, CODE_BOX_H, Chrome.border_quiet)
          right = MARGIN + CODE_BOX_W - 10
          unless page.showing?
            text(faces.regular, PairsPage::NO_CODE, MARGIN + 16, y + 12, 16, Palette.text)
            text(faces.regular, page.no_code_line, MARGIN + 16, y + 40, 12, Palette.muted)
            show = {right - 118, y + 17, 118, 30}
            hits.show_code = show
            primary(show, "Show a code", faces)
            return
          end
          code = page.code.size == 6 ? "#{page.code[0, 3]} #{page.code[3, 3]}" : page.code
          text(faces.mono, code, MARGIN + 16, y + 8, 26, Palette.text)
          text(faces.regular, "changes in #{page.code_left} s", MARGIN + 150, y + 14, 12, Palette.muted)
          text(faces.regular, page.showing_line, MARGIN + 16, y + 44, 12, Palette.muted)
          copy = {right - 88, y + 6, 88, 26}
          hide = {right - 88, y + 34, 88, 26}
          hits.copy_code = copy
          hits.hide_code = hide
          button(copy, "Copy", faces)
          button(hide, "Hide", faces)
        end

        # The waiting requests, each in its amber box, as many as fit above `limit`; the rest are counted. A device's
        # asks to pair; a browser's (plan 2583, PF5; frame f2-router-sign-in-request) asks to sign in, with the two words
        # its own page shows. Both on one list, the one dropped soonest first.
        private def self.requests(page : PairsPage, cards : Array(WaitingRequest | BrowserRequest), y : Int32, limit : Int32,
                                  w : Int32, faces : Faces, hits : PairsHits) : Int32
          fit = [(limit - y) // (REQUEST_H + 10), 1].max
          cards.first(fit).each do |card|
            Raylib.draw_rectangle(MARGIN, y, w, REQUEST_H, Palette.embed_band)
            outline(MARGIN, y, w, REQUEST_H, Palette.remark)
            browser = card.is_a?(BrowserRequest)
            title = browser ? "A browser asks to sign in to #{page.name}" : "#{card.as(WaitingRequest).name} asks to pair with #{page.name}"
            text(faces.bold, title, MARGIN + 14, y + 12, 15, Palette.text)
            where = card.address.empty? ? "" : " from #{card.address}"
            text(faces.regular, "It typed this notebook's code#{where}.", MARGIN + 14, y + 34, 13, Palette.text)
            text(faces.bold, "Its words:  #{card.words}", MARGIN + 14, y + 56, 13, Palette.text)
            check = browser ? "Allow only if that browser shows these words." : "Allow only if that screen shows these words."
            text(faces.regular, check, MARGIN + 14, y + 76, 13, Palette.muted)
            allow = {MARGIN + 14, y + REQUEST_H - 44, 110, 30}
            reject = {MARGIN + 14 + 110 + 10, y + REQUEST_H - 44, 110, 30}
            (browser ? hits.allow_browser : hits.allow) << {card.id, allow}
            (browser ? hits.reject_browser : hits.reject) << {card.id, reject}
            primary(allow, "Allow", faces)
            button(reject, "Reject", faces)
            text(faces.regular, "Dropped in #{card.seconds_left} s if not answered.", MARGIN + 14 + 110 + 10 + 110 + 16, y + REQUEST_H - 36, 12, Palette.muted)
            y += REQUEST_H + 10
          end
          more = cards.size - fit
          if more > 0
            text(faces.regular, "#{more} more waiting: answer one to see the next.", MARGIN, y + 2, 13, Palette.muted)
            y += 24
          end
          y
        end

        # "Admitted without a code": each key with Stop or Start and Revoke key, as many as fit.
        private def self.keys(page : PairsPage, y : Int32, bottom : Int32, w : Int32, faces : Faces, hits : PairsHits,
                              now : Time) : Int32
          text(faces.bold, "Admitted without a code", MARGIN, y + 6, 14, Palette.text)
          y += 28
          if page.keys.empty?
            text(faces.regular, "No device is paired with this notebook yet. A device types its code to ask.", MARGIN, y + 4, 13, Palette.muted)
            return y + 30
          end
          fit = [(bottom - y) // KEY_H, 1].max
          shown = page.keys.first(fit)
          outline(MARGIN, y, w, shown.size * KEY_H, Chrome.border_quiet)
          shown.each_with_index do |key, i|
            top = y + i * KEY_H
            Raylib.draw_rectangle(MARGIN + 1, top, w - 2, 1, Chrome.border_quiet) if i > 0
            text(faces.regular, key.name, MARGIN + 14, top + 9, 14, Palette.text)
            text(faces.regular, key.detail(now), MARGIN + 14, top + 30, 12, key.stopped ? Chrome.error : Palette.muted)
            remove = {MARGIN + w - 10 - 130, top + 13, 130, 28}
            toggle = {remove[0] - 10 - 100, top + 13, 100, 28}
            hits.remove << {key.fingerprint, remove}
            (key.stopped ? hits.start : hits.stop) << {key.fingerprint, toggle}
            button(toggle, key.stopped ? "Start" : "Stop", faces)
            button(remove, "Revoke key...", faces)
          end
          more = page.keys.size - shown.size
          text(faces.regular, "and #{more} more", MARGIN, y + shown.size * KEY_H + 6, 13, Palette.muted) if more > 0
          y + shown.size * KEY_H + (more > 0 ? 30 : 12)
        end

        # "Browsers signed in" (plan 2583, PF5; frame f2-router-signed-in-list): each browser allowed to read this
        # notebook, by its address, with when it was allowed and last read, and Sign out; as many as fit, the rest
        # counted. Nothing at all while none is signed in.
        private def self.browsers(page : PairsPage, y : Int32, bottom : Int32, w : Int32, faces : Faces, hits : PairsHits,
                                  now : Time) : Nil
          return if page.browsers.empty?
          text(faces.bold, "Browsers signed in", MARGIN, y + 6, 14, Palette.text)
          y += 28
          fit = [(bottom - y) // KEY_H, 1].max
          shown = page.browsers.first(fit)
          outline(MARGIN, y, w, shown.size * KEY_H, Chrome.border_quiet)
          shown.each_with_index do |browser, i|
            top = y + i * KEY_H
            Raylib.draw_rectangle(MARGIN + 1, top, w - 2, 1, Chrome.border_quiet) if i > 0
            text(faces.regular, browser.address.empty? ? "a browser" : "browser at #{browser.address}", MARGIN + 14, top + 9, 14, Palette.text)
            text(faces.regular, browser.detail(now), MARGIN + 14, top + 30, 12, Palette.muted)
            sign_out = {MARGIN + w - 10 - 130, top + 13, 130, 28}
            hits.sign_out << {browser.id, sign_out}
            button(sign_out, "Sign out", faces)
          end
          more = page.browsers.size - shown.size
          text(faces.regular, "and #{more} more", MARGIN, y + shown.size * KEY_H + 6, 13, Palette.muted) if more > 0
        end

        # The Held forks page (plan 1702; frames router-9d, router-9e and router-9f): the forks this notebook holds for a
        # phone, each with Forget, in place of the pairings page, and Forget's question over it. The wording is the app's
        # own panel's (`app_held_forks.cr`).
        CARD_H   = 76
        CARD_GAP = 12

        def self.held(held : HeldForksPage, width : Int32, height : Int32, faces : Faces, hits : PairsHits) : Nil
          hits.clear
          w = width - 2 * MARGIN
          bottom = height - STATUS_H - 8
          text(faces.regular, "< #{held.notebook}", MARGIN, 38, 13, Palette.muted)
          hits.held_back = {MARGIN, 34, 110, 22}
          text(faces.bold, "#{HeldForksPage::TITLE} #{held.notebook}", MARGIN, 62, 22, Palette.text)
          y = 100
          wrap(HeldForksPage::INTRO, w, faces.regular, 13).each do |line|
            text(faces.regular, line, MARGIN, y, 13, Palette.muted)
            y += 18
          end
          y += 10
          close = {width - MARGIN - 112, bottom - 32 - 8, 112, 32}
          hits.held_close = close
          if held.cards.empty?
            text(faces.bold, HeldForksPage::EMPTY, MARGIN, y + 14, 14, Palette.text)
            text(faces.regular, HeldForksPage::EMPTY_HINT, MARGIN, y + 36, 13, Palette.muted)
          else
            fit = [(close[1] - 8 - y) // (CARD_H + CARD_GAP), 1].max
            held.cards.first(fit).each_with_index do |card, i|
              outline(MARGIN, y, w, CARD_H, Chrome.border_quiet)
              text(faces.regular, truncate(card.title, w - 140, faces.regular, 16), MARGIN + 14, y + 12, 16, Palette.text)
              text(faces.regular, card.served_line, MARGIN + 14, y + 36, 12, Palette.muted)
              text(faces.regular, card.holds_line(i == 0), MARGIN + 14, y + 54, 12, i == 0 ? Palette.remark : Palette.muted)
              forget = {MARGIN + w - 12 - 100, y + 20, 100, 30}
              hits.held_forget << {card.copy_id, forget}
              button(forget, "Forget", faces)
              y += CARD_H + CARD_GAP
            end
            more = held.cards.size - fit
            text(faces.regular, "and #{more} more", MARGIN, y, 13, Palette.muted) if more > 0
          end
          button(close, "Close", faces)
          if said = held.error || held.notice
            text(faces.regular, wrap(said, w - 140, faces.regular, 13).first, MARGIN, bottom - 28, 13, held.error ? Chrome.error : Palette.muted)
          end
          held_question(held, width, height, faces, hits) unless held.confirming.nil?
        end

        private def self.held_question(held : HeldForksPage, width : Int32, height : Int32, faces : Faces, hits : PairsHits) : Nil
          Raylib.draw_rectangle(0, BAR_H + 1, width, height - BAR_H - STATUS_H - 1, Raylib::Color.new(r: 0, g: 0, b: 0, a: 90))
          w = 580
          h = 190
          x = (width - w) // 2
          y = 160
          Raylib.draw_rectangle(x, y, w, h, Palette.background)
          outline(x, y, w, h, Chrome.border)
          outline(x + 1, y + 1, w - 2, h - 2, Chrome.border)
          text(faces.bold, held.question, x + 20, y + 20, 15, Palette.text)
          ty = y + 52
          wrap(held.question_body, w - 40, faces.regular, 13).each do |line|
            text(faces.regular, line, x + 20, ty, 13, Palette.text)
            ty += 18
          end
          cancel = {x + w - 20 - 120 - 12 - 120, y + h - 54, 120, 32}
          go = {x + w - 20 - 120, y + h - 54, 120, 32}
          hits.held_cancel = cancel
          hits.held_go = go
          button(cancel, "Cancel", faces)
          primary(go, "Forget", faces)
        end

        # `text` cut with an ellipsis to fit `max` pixels.
        private def self.truncate(text : String, max : Int32, face : Raylib::Font, size : Int32) : String
          return text if width_of(face, text, size) <= max
          cut = text
          while cut.size > 1 && width_of(face, "#{cut}...", size) > max
            cut = cut[0, cut.size - 1]
          end
          "#{cut}..."
        end

        # Frames f4b-r2r and f4b-r3: the confirmation to end a key, over the dimmed window. It says in plain words what
        # happens, what does not, and that it is final; a refusal from the agent or the service is its last line.
        def self.remove_dialog(dialog : RevokeKeyDialog, path : String, width : Int32, height : Int32, faces : Faces,
                               hits : PairsHits) : Nil
          Raylib.draw_rectangle(0, BAR_H + 1, width, height - BAR_H - STATUS_H - 1, Raylib::Color.new(r: 0, g: 0, b: 0, a: 90))
          w = 600
          x = (width - w) // 2
          y = 60
          lines = [
            {"What happens:", true},
            {"- Records in #{tilde(path)}, signed with #{dialog.signer}'s key, that #{dialog.key_name}'s key is ended.", false},
            {"- No machine counts #{dialog.key_name}'s writes as yours, and it can no longer sign in.", false},
            {"- The record travels with every copy of #{dialog.notebook}. A copy sent back cannot bring the key back, whenever it arrives.", false},
            {"- What #{dialog.key_name} wrote stays in #{dialog.notebook} and reads as another machine's.", false},
            {"What does not:", true},
            {"- A copy that has not met the record yet, on #{dialog.key_name} or a phone, still reads the key as live until a file carrying the record reaches it.", false},
          ]
          wrapped = [] of {String, Bool}
          lines.each { |line, bold| wrap(line, w - 48, bold ? faces.bold : faces.regular, 13).each { |part| wrapped << {part, bold} } }
          final_lines = wrap("- It cannot be undone. This key cannot be linked again; #{dialog.key_name} needs a new key.", w - 48, faces.regular, 13)
          stop_lines = wrap("To keep a key out for now and let it back later, Stop it instead.", w - 48, faces.regular, 13)
          error_lines = dialog.error ? wrap(dialog.error.not_nil!, w - 48, faces.regular, 13).first(3) : [] of String
          h = 92 + wrapped.size * 20 + 10 + final_lines.size * 17 + 8 + stop_lines.size * 17 + (error_lines.empty? ? 0 : error_lines.size * 17 + 8) + 70
          Raylib.draw_rectangle(x, y, w, h, Palette.background)
          outline(x, y, w, h, Chrome.border)
          outline(x + 1, y + 1, w - 2, h - 2, Chrome.border)
          text(faces.bold, "Revoke #{dialog.key_name}'s key in #{dialog.notebook}?", x + 24, y + 22, 17, Palette.text)
          ty = y + 58
          wrapped.each do |line, bold|
            text(bold ? faces.bold : faces.regular, line, x + 24, ty, 13, Palette.text)
            ty += 20
          end
          ty += 10
          final_lines.each { |line| text(faces.regular, line, x + 24, ty, 13, Chrome.error); ty += 17 }
          ty += 8
          stop_lines.each { |line| text(faces.regular, line, x + 24, ty, 13, Palette.muted); ty += 17 }
          unless error_lines.empty?
            ty += 8
            error_lines.each { |line| text(faces.regular, line, x + 24, ty, 13, Chrome.error); ty += 17 }
          end
          go = {x + 24, y + h - 54, 140, 34}
          stop = {x + 24 + 140 + 10, y + h - 54, 130, 34}
          cancel = {x + 24 + 140 + 10 + 130 + 10, y + h - 54, 110, 34}
          hits.remove_go = go
          hits.remove_stop = stop
          hits.remove_cancel = cancel
          primary(go, "Revoke key", faces)
          button(stop, "Stop instead", faces)
          button(cancel, "Cancel", faces)
        end

        # A path as the frames write it: under the home directory, "~/" first.
        private def self.tilde(path : String) : String
          home = ENV["HOME"]?
          home && !home.empty? && path.starts_with?("#{home}/") ? "~#{path[home.size..]}" : path
        end

        private def self.text(face : Raylib::Font, text : String, x : Int32, y : Int32, size : Int32, color : Raylib::Color) : Nil
          Raylib.draw_text_ex(face, text, Raylib::Vector2.new(x: x.to_f32, y: y.to_f32), size.to_f32, 1_f32, color)
        end

        # A one-pixel outline as four rectangles, as `Draw` draws them (a line primitive is not pixel-exact
        # across drivers, `ui/gl-primitive-check.sh`).
        private def self.outline(x : Int32, y : Int32, w : Int32, h : Int32, color : Raylib::Color) : Nil
          Raylib.draw_rectangle(x, y, w, 1, color)
          Raylib.draw_rectangle(x, y + h - 1, w, 1, color)
          Raylib.draw_rectangle(x, y, 1, h, color)
          Raylib.draw_rectangle(x + w - 1, y, 1, h, color)
        end

        private def self.width_of(face : Raylib::Font, text : String, size : Int32) : Int32
          Raylib.measure_text_ex(face, text, size.to_f32, 1_f32).x.to_i
        end

        private def self.pill(label : String, color : Raylib::Color, x : Int32, y : Int32, faces : Faces) : Nil
          w = width_of(faces.regular, label, 13) + 20
          outline(x, y, w, 22, color)
          text(faces.regular, label, x + 10, y + 4, 13, color)
        end

        private def self.button(box : PairsHits::Box, label : String, faces : Faces) : Nil
          x, y, w, h = box
          Raylib.draw_rectangle(x, y, w, h, Chrome.control)
          outline(x, y, w, h, Chrome.border_quiet)
          text(faces.regular, label, x + 14, y + (h - 14) // 2, 14, Chrome.text)
        end

        private def self.primary(box : PairsHits::Box, label : String, faces : Faces) : Nil
          x, y, w, h = box
          Raylib.draw_rectangle(x, y, w, h, Chrome.accent)
          outline(x, y, w, h, Chrome.border)
          text(faces.regular, label, x + 14, y + (h - 14) // 2, 14, Chrome.ink)
        end

        private def self.wrap(text : String, max : Int32, face : Raylib::Font, size : Int32) : Array(String)
          lines = [] of String
          current = ""
          text.split(' ').each do |word|
            candidate = current.empty? ? word : "#{current} #{word}"
            if width_of(face, candidate, size) > max && !current.empty?
              lines << current
              current = word
            else
              current = candidate
            end
          end
          lines << current unless current.empty?
          lines
        end
      end
    end
  end
end
