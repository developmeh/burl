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
      LINK_ROW_HEIGHT     =  52
      LINK_BUTTON_PADDING =  14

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
        return if found.same?(@link_search_drawn)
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

      def click_link_search?(px : Int32, py : Int32) : Bool
        return false unless @link_search && empty_tree?
        hit = @link_search_hits.find { |r| px >= r[0] && px < r[0] + r[2] && py >= r[1] && py < r[1] + r[3] }
        return false unless hit
        if url = hit[4]
          get_linked_notebook!(url)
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
        computers = search.found.try(&.computers) || [] of Burl::Discovery::NotebookLook::Computer
        y = (content_h - link_search_height(search, computers.size)) // 2
        y = draw_empty_line(LINK_NOT_HERE, x, w, y, EMPTY_TEXT_SIZE, empty_text_color)
        return unless search.hint
        y += EMPTY_LINE_GAP * 2
        unless search.found
          draw_empty_line(LINK_LOOKING, x, w, y, EMPTY_TEXT_SIZE, empty_hint_color)
          return
        end
        if computers.empty?
          y = draw_empty_line(LINK_FOUND_NONE, x, w, y, EMPTY_TEXT_SIZE, empty_text_color)
          draw_link_button(LINK_LOOK_AGAIN, x, w, y + EMPTY_LINE_GAP * 2, nil)
          return
        end
        y = draw_empty_line(link_found_line(computers.size), x, w, y, EMPTY_TEXT_SIZE, empty_text_color)
        y += EMPTY_LINE_GAP * 2
        computers.each do |computer|
          draw_link_row(computer, x, w, y, pick: computers.size > 1)
          y += LINK_ROW_HEIGHT + EMPTY_LINE_GAP
        end
        y += EMPTY_LINE_GAP * 2
        if computers.size > 1
          draw_empty_line(LINK_PICK, x, w, y, EMPTY_TEXT_SIZE, empty_hint_color)
        else
          draw_link_button(LINK_GET, x, w, y, computers.first.base_url)
        end
      end

      private def link_found_line(count : Int32) : String
        case count
        when 1 then LINK_FOUND_ONE
        when 2 then LINK_FOUND_TWO
        else        LINK_FOUND_MANY
        end
      end

      private def link_search_height(search : LinkSearch, rows : Int32) : Int32
        line = EMPTY_TEXT_SIZE + EMPTY_LINE_GAP
        return line unless search.hint
        line * 3 + rows * (LINK_ROW_HEIGHT + EMPTY_LINE_GAP) + line * 2
      end

      # One computer: its name and address, and whether it has been met.
      # With more than one, the row itself is what is picked.
      private def draw_link_row(computer : Burl::Discovery::NotebookLook::Computer,
                                pane_x : Int32, pane_w : Int32, y : Int32, *, pick : Bool) : Nil
        w = {LINK_ROW_WIDTH, pane_w - 2 * EMPTY_PAD}.min
        return if w <= 2 * EMPTY_PAD
        x = pane_x + (pane_w - w) // 2
        draw_thin_outline(x, y, w, LINK_ROW_HEIGHT, Chrome.border)
        mark = computer.met ? "" : LINK_NOT_MET
        mark_w = mark.empty? ? 0 : measure_text(mark, EMPTY_TEXT_SIZE) + EMPTY_PAD
        room = {w - 2 * EMPTY_PAD - mark_w, 0}.max
        name = Footer.truncate(computer.name, room) { |s| measure_text(s, EMPTY_TEXT_SIZE) }
        draw_text(name, x + EMPTY_PAD, y + 8, EMPTY_TEXT_SIZE, empty_title_color)
        address = Footer.truncate(computer.base_url, w - 2 * EMPTY_PAD) { |s| measure_text(s, EMPTY_TEXT_SIZE) }
        draw_text(address, x + EMPTY_PAD, y + 28, EMPTY_TEXT_SIZE, empty_hint_color)
        draw_text(mark, x + w - mark_w, y + 8, EMPTY_TEXT_SIZE, empty_text_color) unless mark.empty?
        @link_search_hits << {x, y, w, LINK_ROW_HEIGHT, computer.base_url} if pick
      end

      private def draw_link_button(label : String, pane_x : Int32, pane_w : Int32, y : Int32, url : String?) : Nil
        w = measure_text(label, EMPTY_TEXT_SIZE) + 2 * LINK_BUTTON_PADDING
        return if w > pane_w
        h = EMPTY_TEXT_SIZE + LINK_BUTTON_PADDING
        x = pane_x + (pane_w - w) // 2
        draw_thin_outline(x, y, w, h, Chrome.border)
        draw_text(label, x + LINK_BUTTON_PADDING, y + LINK_BUTTON_PADDING // 2, EMPTY_TEXT_SIZE, empty_title_color)
        @link_search_hits << {x, y, w, h, url}
      end
    end
  end
end
