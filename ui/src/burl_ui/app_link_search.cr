require "burl-backend/burl/discovery/notebook_look"
require "./app"
require "./network"

module Burl
  module UI
    # What the empty window a link opened knows about that link (plan 187,
    # LINKHOME parts 2 and 4). The look fills `#found` from another context.
    class LinkSearch
      getter url : String
      getter hint : String?
      @mutex = Mutex.new
      @found : Burl::Discovery::NotebookLook::Found? = nil

      def initialize(@url : String, @hint : String?)
      end

      def found : Burl::Discovery::NotebookLook::Found?
        @mutex.synchronize { @found }
      end

      def found=(found : Burl::Discovery::NotebookLook::Found?)
        @mutex.synchronize { @found = found }
      end
    end

    @[Part("window")]
    class App
      # Paul's drawings, approved 2026-12-23.
      LINK_NOT_HERE       = "The linked note is not in your notebooks."
      LINK_LOOKING        = "Looking on the network for its notebook..."
      LINK_FOUND_ONE      = "A computer on this network says it serves its notebook:"
      LINK_FOUND_TWO      = "Two computers on this network say they serve its notebook:"
      LINK_FOUND_MANY     = "Several computers on this network say they serve its notebook:"
      LINK_FOUND_NONE     = "No computer found on this network serves its notebook."
      LINK_NOT_MET        = "not met before"
      LINK_PICK           = "Pick one to get it from."
      LINK_GET            = "Get notebook..."
      LINK_LOOK_AGAIN     = "Look again"
      LINK_ROW_WIDTH      = 420
      LINK_ROW_HEIGHT     =  58
      LINK_BUTTON_PADDING =  14
      LINK_BUTTON_WIDTH   = 140
      LINK_BUTTON_HEIGHT  =  28
      LINK_HEAD_SIZE      =  18
      LINK_ROW_PAD        =  16
      LINK_ROW_GAP        =   6
      # The headline's top, in hundredths of the pane's height, the same in
      # every state: what comes under it grows downward.
      LINK_HEAD_AT = 37
      # And in a pane too narrow for a row at its full width, where
      # everything wraps and needs the height.
      LINK_HEAD_AT_NARROW = 6

      getter link_search : LinkSearch? = nil

      # The look. Nil means the network's own, and only in a live window; a
      # spec sets one that asks nothing.
      property notebook_look : Proc(String, Burl::Discovery::NotebookLook::Found)? = nil

      # What has a press to take in the last frame drawn: a rectangle, and
      # the address to get the notebook from, or nil for "Look again".
      @link_search_hits = [] of {Int32, Int32, Int32, Int32, String?}
      @link_search_drawn : Burl::Discovery::NotebookLook::Found? = nil
      # The address "Get notebook..." filled, and the eight characters the
      # pull from it must find.
      @link_pull_hint : {String, String}? = nil

      private def begin_link_search!(url : String) : Nil
        @link_search = LinkSearch.new(url, NoteRef.parse(url).try(&.notebook_hint))
        start_link_look!
      end

      private def start_link_look! : Nil
        return unless search = @link_search
        return unless hint = search.hint
        return unless look = @notebook_look || live_notebook_look
        search.found = nil
        Network.launcher("linklook").call(-> { search.found = look.call(hint) })
      end

      private def live_notebook_look : Proc(String, Burl::Discovery::NotebookLook::Found)?
        return nil unless @discovery_live
        own = own_host_fingerprint
        own_new = own_new_host_fingerprint
        ->(hint : String) do
          Burl::Discovery::NotebookLook.new(hint, recent: Burl::Serve::RecentHosts.recent,
            own_fingerprint: own, own_new_fingerprint: own_new).run
        end
      end

      # Once a frame: an idle window draws again when the answer arrives.
      private def poll_link_search! : Nil
        return unless search = @link_search
        found = search.found
        return if found == @link_search_drawn
        @link_search_drawn = found
        async_changed!
      end

      # The `link-found:<state>` script step: an answer with no look behind
      # it, for the frames no scenario could reach without a computer.
      def pin_link_found!(state : String) : Nil
        near = Burl::Discovery::NotebookLook::Computer.new("research on studio-mac", "192.0.2.14", 8080_u16, "", met: state != "notmet")
        far = Burl::Discovery::NotebookLook::Computer.new("research on nixos", "192.0.2.77", 8080_u16, "", met: false)
        computers = case state
                    when "one", "notmet" then [near]
                    when "two"           then [near, far]
                    when "none"          then [] of Burl::Discovery::NotebookLook::Computer
                    else                      return
                    end
        @link_search.try(&.found = Burl::Discovery::NotebookLook::Found.new(true, computers))
      end

      # Deletes the copy fetched to `destination` and raises, unless the file
      # itself is the notebook `hint` names: what a computer states about its
      # notebook is not what it sent.
      def self.hold_to_hint!(destination : String, hint : String?) : Nil
        return unless hint
        return if NoteLocator.notebook_id(destination).try(&.starts_with?(hint))
        File.delete?(destination)
        raise Burl::Serve::Client::OtherNotebook.new(Burl::Serve::Client::OTHER_NOTEBOOK)
      end

      # The address a pull is checked against the link's notebook for.
      def link_pull_hint_for(url : String) : String?
        @link_pull_hint.try { |at, hint| hint if at == url }
      end

      private def hint_link_pull!(url : String, hint : String?) : Nil
        @link_pull_hint = hint.try { |named| {url, named} }
      end

      private def link_search_hit(px : Int32, py : Int32)
        return nil unless @link_search && empty_tree?
        @link_search_hits.find { |r| px >= r[0] && px < r[0] + r[2] && py >= r[1] && py < r[1] + r[3] }
      end

      def click_link_search?(px : Int32, py : Int32) : Bool
        hit = link_search_hit(px, py)
        return false unless hit
        if url = hit[4]
          ask_where_to_get!(url)
        else
          start_link_look!
          async_changed!
        end
        true
      end

      # The usual pull, at that address: its pairing or code, its check.
      private def get_linked_notebook!(url : String) : Nil
        return unless hint = @link_search.try(&.hint)
        @link_pull_hint = {url, hint}
        @actions["serve"].call
        fill_pull_address!(url)
        pull_focus_code!
      end

      # In the body pane, in place of the empty state's own words.
      private def draw_link_search : Nil
        @link_search_hits.clear
        return unless search = @link_search
        x, _, w, _ = empty_state_bounds
        at = w - 2 * EMPTY_PAD < LINK_ROW_WIDTH ? LINK_HEAD_AT_NARROW : LINK_HEAD_AT
        y = draw_link_text(LINK_NOT_HERE, x, w, content_h * at // 100, LINK_HEAD_SIZE, empty_title_color)
        return unless search.hint
        y += EMPTY_LINE_GAP
        unless found = search.found
          draw_link_text(LINK_LOOKING, x, w, y, EMPTY_TEXT_SIZE, empty_text_color)
          return
        end
        computers = found.computers
        line = computers.empty? ? LINK_FOUND_NONE : link_found_line(computers.size)
        y = draw_link_text(line, x, w, y, EMPTY_TEXT_SIZE, empty_text_color) + EMPTY_LINE_GAP
        return draw_link_button(LINK_LOOK_AGAIN, x, w, y, nil) if computers.empty?
        computers.each do |computer|
          y += draw_link_row(computer, x, w, y, pick: computers.size > 1) + LINK_ROW_GAP
        end
        if computers.size > 1
          draw_link_text(LINK_PICK, x, w, y + EMPTY_LINE_GAP + LINK_ROW_GAP, EMPTY_TEXT_SIZE, empty_hint_color)
        else
          draw_link_button(LINK_GET, x, w, y + EMPTY_LINE_GAP, computers.first.base_url)
        end
      end

      private def link_found_line(count : Int32) : String
        case count
        when 1 then LINK_FOUND_ONE
        when 2 then LINK_FOUND_TWO
        else        LINK_FOUND_MANY
        end
      end

      # `text` centred in the pane and wrapped to it, never cut; returns the
      # `y` the next thing starts at.
      private def draw_link_text(text : String, pane_x : Int32, pane_w : Int32,
                                 y : Int32, size : Int32, color : Raylib::Color) : Int32
        link_wrap(text, pane_w - 2 * EMPTY_PAD, size).each do |line|
          y = draw_empty_line(line, pane_x, pane_w, y, size, color)
        end
        y
      end

      # `text` in lines no wider than `room`: broken at spaces, and inside a
      # word only when the word alone is wider.
      private def link_wrap(text : String, room : Int32, size : Int32) : Array(String)
        lines = [] of String
        line = ""
        text.split(' ').each do |word|
          joined = line.empty? ? word : "#{line} #{word}"
          if measure_text(joined, size) <= room
            line = joined
            next
          end
          lines << line unless line.empty?
          line = ""
          word.each_char do |char|
            if !line.empty? && measure_text("#{line}#{char}", size) > room
              lines << line
              line = ""
            end
            line += char
          end
        end
        lines << line unless line.empty?
        lines
      end

      # An address too wide for one line breaks after its `//` first, so
      # the host and port stay whole where they can.
      private def link_address_lines(url : String, room : Int32) : Array(String)
        return [url] if measure_text(url, EMPTY_TEXT_SIZE) <= room
        scheme, slashes, rest = url.partition("//")
        return link_wrap(url, room, EMPTY_TEXT_SIZE) if slashes.empty?
        ["#{scheme}//"] + link_wrap(rest, room, EMPTY_TEXT_SIZE)
      end

      # A row's fill: white on a light page, and on a dark one the page
      # lifted a little toward its text. The theme has no panel slot.
      private def link_panel_color : Raylib::Color
        page = Palette.current.base00
        fill = page.luminance > 0.5 ? Theme::RGB.new(255, 255, 255) : page.toward(Palette.current.base05, 5)
        Raylib::Color.new(r: fill.r, g: fill.g, b: fill.b, a: 255_u8)
      end

      # One computer: its name and address, and whether it has been met.
      # With more than one, the row itself is what is picked. In a pane too
      # narrow for the mark beside the name, the mark has a line of its own.
      # Returns the row's height.
      private def draw_link_row(computer : Burl::Discovery::NotebookLook::Computer,
                                pane_x : Int32, pane_w : Int32, y : Int32, *, pick : Bool) : Int32
        w = {LINK_ROW_WIDTH, pane_w - 2 * EMPTY_PAD}.min
        pad = w < LINK_ROW_WIDTH ? EMPTY_LINE_GAP : LINK_ROW_PAD
        room = w - 2 * pad
        return 0 if room <= 0
        x = pane_x + (pane_w - w) // 2
        mark = computer.met ? "" : LINK_NOT_MET
        mark_w = mark.empty? ? 0 : measure_text(mark, EMPTY_TEXT_SIZE)
        beside = mark.empty? || measure_text(computer.name, EMPTY_TEXT_SIZE) + pad + mark_w <= room
        names = beside ? [computer.name] : link_wrap(computer.name, room, EMPTY_TEXT_SIZE)
        addresses = link_address_lines(computer.base_url, room)
        step = EMPTY_TEXT_SIZE + 4
        lines = names.size + (beside ? 0 : 1) + addresses.size
        h = {LINK_ROW_HEIGHT, lines * step + 2 * EMPTY_LINE_GAP + LINK_ROW_GAP}.max
        Raylib.draw_rectangle(x, y, w, h, link_panel_color)
        draw_thin_outline(x, y, w, h, Chrome.rule)
        line_y = y + 12
        draw_text(mark, x + w - pad - mark_w, line_y, EMPTY_TEXT_SIZE, Palette.remark) if beside && !mark.empty?
        names.each do |name|
          draw_text(name, x + pad, line_y, EMPTY_TEXT_SIZE, empty_title_color)
          line_y += step
        end
        unless beside
          draw_text(mark, x + pad, line_y, EMPTY_TEXT_SIZE, Palette.remark)
          line_y += step
        end
        line_y += LINK_ROW_GAP - 1
        addresses.each do |address|
          draw_text(address, x + pad, line_y, EMPTY_TEXT_SIZE, empty_hint_color)
          line_y += step
        end
        @link_search_hits << {x, y, w, h, computer.base_url} if pick
        h
      end

      # The app's gray button, as "menu" is, drawn here so that the press
      # is taken with the pane's others.
      private def draw_link_button(label : String, pane_x : Int32, pane_w : Int32, y : Int32, url : String?) : Nil
        w = {LINK_BUTTON_WIDTH, measure_text(label, EMPTY_TEXT_SIZE) + 2 * LINK_BUTTON_PADDING}.max
        return if w > pane_w
        h = LINK_BUTTON_HEIGHT
        x = pane_x + (pane_w - w) // 2
        theme = Palette.current
        fill, outline, ink = {theme.control_fill, theme.control_outline, theme.control_text}.map do |c|
          Raylib::Color.new(r: c.r, g: c.g, b: c.b, a: 255_u8)
        end
        Raylib.draw_rectangle(x, y, w, h, fill)
        draw_thin_outline(x, y, w, h, outline)
        draw_thin_outline(x + 1, y + 1, w - 2, h - 2, outline)
        tx = x + (w - measure_text(label, EMPTY_TEXT_SIZE)) // 2
        draw_text(label, tx, y + (h - EMPTY_TEXT_SIZE) // 2, EMPTY_TEXT_SIZE, ink)
        @link_search_hits << {x, y, w, h, url}
      end
    end
  end
end
