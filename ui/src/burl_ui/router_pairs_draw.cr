require "raylib-cr"
require "./palette"
require "./chrome"
require "./router_pairs"
require "./router_status"

module Burl
  module UI
    module RouterWindow
      # Where each control of the pairings page was drawn, so a click finds it (the window's loop reads these;
      # `PairsDraw.page` writes them while it draws). A box is {x, y, w, h}; a button of a waiting request or of
      # a key carries what it acts on (a request's id, a key's fingerprint).
      class PairsHits
        alias Box = {Int32, Int32, Int32, Int32}

        property back : Box = {0, 0, 0, 0}
        property detach : Box = {0, 0, 0, 0}
        property copy_code : Box = {0, 0, 0, 0}
        property remove_go : Box = {0, 0, 0, 0}
        property remove_stop : Box = {0, 0, 0, 0}
        property remove_cancel : Box = {0, 0, 0, 0}
        getter allow = [] of {String, Box}
        getter reject = [] of {String, Box}
        getter stop = [] of {String, Box}
        getter start = [] of {String, Box}
        getter remove = [] of {String, Box}

        def clear : Nil
          @back = @detach = @copy_code = @remove_go = @remove_stop = @remove_cancel = {0, 0, 0, 0}
          {@allow, @reject, @stop, @start, @remove}.each(&.clear)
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

        # The page, in place of the notebook list. `status` says where the service listens, for the address line.
        def self.page(page : PairsPage, status : ServiceStatus?, width : Int32, height : Int32, faces : Faces,
                      hits : PairsHits, now : Time = Time.local) : Nil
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
          address = status.try(&.url_for(page.address)) || page.address
          text(faces.mono, "#{address}    #{page.path}", MARGIN, 96, 12, Palette.muted)

          text(faces.bold, "Code to pair a new device", MARGIN, 124, 14, Palette.text)
          code_box(page, faces, hits, 144)

          y = 214
          y = requests(page, y, bottom - (KEY_H + 56), w, faces, hits)
          keys(page, y, bottom, w, faces, hits, now)

          error_lines.each_with_index { |line, i| text(faces.regular, line, MARGIN, bottom + 8 + i * 17, 13, Chrome.error) }
        end

        # "482 913", the seconds it has left, and Copy.
        private def self.code_box(page : PairsPage, faces : Faces, hits : PairsHits, y : Int32) : Nil
          outline(MARGIN, y, 360, 56, Chrome.border_quiet)
          code = page.code.size == 6 ? "#{page.code[0, 3]} #{page.code[3, 3]}" : page.code
          text(faces.mono, code, MARGIN + 16, y + 14, 26, Palette.text)
          text(faces.regular, "changes in #{page.code_left} s", MARGIN + 150, y + 20, 12, Palette.muted)
          box = {MARGIN + 360 - 98, y + 15, 88, 26}
          hits.copy_code = box
          button(box, "Copy", faces)
        end

        # The waiting requests, each in its amber box, as many as fit above `limit`; the rest are counted.
        private def self.requests(page : PairsPage, y : Int32, limit : Int32, w : Int32, faces : Faces, hits : PairsHits) : Int32
          fit = [(limit - y) // (REQUEST_H + 10), 1].max
          page.requests.first(fit).each do |request|
            Raylib.draw_rectangle(MARGIN, y, w, REQUEST_H, Palette.embed_band)
            outline(MARGIN, y, w, REQUEST_H, Palette.remark)
            text(faces.bold, "#{request.name} asks to pair with #{page.name}", MARGIN + 14, y + 12, 15, Palette.text)
            where = request.address.empty? ? "" : " from #{request.address}"
            text(faces.regular, "It typed this notebook's code#{where}.", MARGIN + 14, y + 34, 13, Palette.text)
            text(faces.bold, "Its words:  #{request.words}", MARGIN + 14, y + 56, 13, Palette.text)
            text(faces.regular, "Allow only if that screen shows these words.", MARGIN + 14, y + 76, 13, Palette.muted)
            allow = {MARGIN + 14, y + REQUEST_H - 44, 110, 30}
            reject = {MARGIN + 14 + 110 + 10, y + REQUEST_H - 44, 110, 30}
            hits.allow << {request.id, allow}
            hits.reject << {request.id, reject}
            primary(allow, "Allow", faces)
            button(reject, "Reject", faces)
            text(faces.regular, "Dropped in #{request.seconds_left} s if not answered.", MARGIN + 14 + 110 + 10 + 110 + 16, y + REQUEST_H - 36, 12, Palette.muted)
            y += REQUEST_H + 10
          end
          more = page.requests.size - fit
          if more > 0
            text(faces.regular, "#{more} more waiting: answer one to see the next.", MARGIN, y + 2, 13, Palette.muted)
            y += 24
          end
          y
        end

        # "Admitted without a code": each key with Stop or Start and Remove link, as many as fit.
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
            button(remove, "Remove link...", faces)
          end
          more = page.keys.size - shown.size
          text(faces.regular, "and #{more} more", MARGIN, y + shown.size * KEY_H + 6, 13, Palette.muted) if more > 0
          y + shown.size * KEY_H + 12
        end

        # Frame router-7: the confirmation to remove a link, over the dimmed window. It says in plain words what
        # happens and what does not, because removing reads as revoking and is not.
        def self.remove_dialog(dialog : RemoveLinkDialog, path : String, width : Int32, height : Int32, faces : Faces,
                               hits : PairsHits) : Nil
          Raylib.draw_rectangle(0, BAR_H + 1, width, height - BAR_H - STATUS_H - 1, Raylib::Color.new(r: 0, g: 0, b: 0, a: 90))
          w = 600
          x = (width - w) // 2
          y = 60
          lines = [
            {"What happens:", true},
            {"- The two link rows for #{dialog.key_name} are deleted from #{path}.", false},
            {"- #{dialog.key_name} can no longer sign in to #{dialog.notebook} without a code.", false},
            {"What does not:", true},
            {"- Copies of #{dialog.notebook} already made, on #{dialog.key_name} or a phone, keep the link.", false},
            {"- If one of those copies is sent back to #{dialog.notebook}, the link comes back with it, and #{dialog.key_name} can sign in again.", false},
            {"- Its earlier writes stay in #{dialog.notebook}.", false},
          ]
          wrapped = [] of {String, Bool}
          lines.each { |line, bold| wrap(line, w - 48, bold ? faces.bold : faces.regular, 13).each { |part| wrapped << {part, bold} } }
          stop_lines = wrap("To keep a key out whatever comes back, Stop it instead: Stop keeps it out on this router and is not undone by a copy.",
            w - 48, faces.regular, 13)
          error_lines = dialog.error ? wrap(dialog.error.not_nil!, w - 48, faces.regular, 13).first(3) : [] of String
          h = 92 + wrapped.size * 20 + 10 + stop_lines.size * 17 + (error_lines.empty? ? 0 : error_lines.size * 17 + 8) + 70
          Raylib.draw_rectangle(x, y, w, h, Palette.background)
          outline(x, y, w, h, Chrome.border)
          outline(x + 1, y + 1, w - 2, h - 2, Chrome.border)
          text(faces.bold, "Remove #{dialog.key_name}'s link from #{dialog.notebook}?", x + 24, y + 22, 17, Palette.text)
          ty = y + 58
          wrapped.each do |line, bold|
            text(bold ? faces.bold : faces.regular, line, x + 24, ty, 13, Palette.text)
            ty += 20
          end
          ty += 10
          stop_lines.each { |line| text(faces.regular, line, x + 24, ty, 13, Chrome.error); ty += 17 }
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
          primary(go, "Remove link", faces)
          button(stop, "Stop instead", faces)
          button(cancel, "Cancel", faces)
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
          Raylib.draw_rectangle(x, y, w, h, Raylib::SKYBLUE)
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
