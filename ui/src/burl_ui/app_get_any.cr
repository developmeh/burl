require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # Get notebook from any computer that serves one (REVIEW 2026-12-27,
      # note 3100): from a row of the Computers list, from a typed address,
      # from the empty page's button and from the File menu (note 3106).
      # `app_get_notebook.cr` holds the fetch both of these share with the
      # window a link opened.

      GET_ROW_LABEL      = "Get notebook..."
      GET_ADDRESS_LABEL  = "Get notebook from this address..."
      GET_EMPTY_LABEL    = "Get a notebook from another computer"
      GET_TYPE_LABEL     = "Type an address..."
      GET_LIST_TITLE     = "Get notebook"
      GET_PULL_UNRELATED = "Pull cannot join this notebook and theirs: they share no history. " \
                           "Nothing was fetched. Get notebook saves theirs as a file of its own."
      # An empty page's pane narrower than this has no room for the list, which
      # then comes up in a panel.
      GET_INLINE_MIN   = 420
      GET_ROW_BUTTON_H =  22
      GET_OFFER_H      =  28
      GET_OFFER_PAD    =   8

      # Where the Computers list shows when it was asked for to get a
      # notebook: on the empty page, or alone in the panel.
      enum GetList
        Page
        Panel
      end

      @get_list : GetList? = nil

      # The fetch under way is a get: the computer named, and whether a code
      # was needed for it.
      @get_landing : {String, String, Bool}? = nil
      # The offer to pair with the computer a notebook came from: that
      # computer's name and address, and the notebook it is about.
      @get_offer : {String, String, String}? = nil

      @empty_get_rect : {Int32, Int32, Int32, Int32}? = nil
      @get_type_rect : {Int32, Int32, Int32, Int32}? = nil
      @get_address_rect : {Int32, Int32, Int32, Int32}? = nil
      @pairing_strip_hits = [] of {Int32, Int32, Int32, Int32, String}
      # The "Get notebook..." buttons of the rows as last drawn.
      @get_row_hits = [] of {Int32, Int32, Int32, Int32, String, String}

      # "Get notebook..." for the notebook `stated` names at `url`: the save
      # picker, with the name filled in. A typed address states no name.
      def get_from!(url : String, stated : String, on_computer : String? = nil) : Nil
        name, on, host = stated.rpartition(" on ")
        name, host = stated, on_computer || pull_host_of(url) || url if on.empty?
        @get_asked = {url, App.bare_file_stem(name), host, name}

        last = @settings.existing_recent_paths.first?
        open_file_browser!(BrowsePurpose::GetNotebook, start_dir: last.try { |path| File.dirname(path) })
      end

      # The first button's word: while getting, Pull would mean something else.
      def pull_button_label : String
        get_destination_for(pull_address) ? "Get" : "Pull"
      end

      # Whether what the computer just asked serves is the notebook open here.
      # Its id is compared here and nothing of this notebook is sent.
      private def get_same_as_open?(identity : Burl::Serve::Client::Identity) : Bool
        return false if @db.in_memory?
        theirs = identity.notebook || return false
        theirs == Burl::Identity::Link.notebook_of(@db.db)
      end

      def second_copy_line : String?
        return unless @pull_stage == "second"
        "#{File.basename(@db.path, ".burl")} is open here. This gets a second copy of it."
      end

      private def get_second! : Nil
        return unless @pull_stage == "second"
        pull_stage!("related")
        pull_fetch!
      end

      private def get_cancel! : Nil
        return unless @pull_stage == "second"
        pull_get_cancel!
        forget_get!
      end

      # The line at the top of the panel while the notebook comes in.
      private def get_fetching_line : String?
        return unless @pull_stage == "fetching" && (landing = @get_landing)
        return unless asked = @get_asked
        "Getting #{get_quoted(asked[3])} from \"#{landing[0]}\"."
      end

      # The word a row of the list wears while the fetch from `url` is under
      # way.
      private def disc_fetch_word(url : String) : String
        @get_landing.try(&.[1]) == url ? "getting" : "pulling"
      end

      private def get_quoted(name : String) : String
        name.empty? ? "the notebook" : "\"#{name}\""
      end

      # A got notebook is open: offer to pair, where a code was needed.
      private def offer_pairing!(computer : String, url : String) : Nil
        @get_offer = {computer, url, @db.path}
        async_changed!
      end

      def pair_offer : String?
        @get_offer.try { |computer, _, path| pair_offer_line(File.basename(path), computer) if path == @db.path }
      end

      private def pair_offer_line(file : String, computer : String) : String
        "Got #{file} from #{computer}. Pair with #{computer}, so that no code is needed next time?"
      end

      # The offer in `room` pixels: the names are cut, never the question.
      private def pair_offer_fitted(room : Int32) : String?
        return unless (line = pair_offer) && (offer = @get_offer)
        return line if measure_text(line, MENU_FONT_SIZE) <= room
        each = {(room - measure_text(pair_offer_line("", ""), MENU_FONT_SIZE)) // 3, 0}.max
        file, computer = {File.basename(offer[2]), offer[0]}.map do |name|
          Footer.truncate(name, each) { |s| measure_text(s, MENU_FONT_SIZE) }
        end
        pair_offer_line(file, computer)
      end

      private def get_pair! : Nil
        return unless offer = @get_offer
        @get_offer = nil
        @actions["serve"].call
        fill_pull_address!(offer[1])
        pull_focus_code!
      end

      private def get_pair_not_now! : Nil
        @get_offer = nil
      end

      # Whether the address field holds an address that no row of the list
      # names.
      def get_address_offered? : Bool
        return false if transfer_running?
        typed = @pull_url_field.text.strip
        return false unless typed.includes?('.') || typed.includes?(':')
        url = pull_address
        @disc_source.try(&.snapshot.rows.none? { |r| r.base_url == url }) != false
      end

      private def get_from_address! : Nil
        get_from!(pull_address, "") if get_address_offered?
      end

      # The empty page's button: the list, and only now is anything asked.
      private def empty_get! : Nil
        _, _, w, _ = empty_state_bounds
        return get_list_panel! if w < GET_INLINE_MIN
        @get_list = GetList::Page
        open_discovery!
        async_changed!
      end

      # The list alone in a panel, with another notebook open or where the
      # page has no room.
      private def get_list_panel! : Nil
        @actions["serve"].call
        @get_list = GetList::Panel
      end

      private def get_page_listing? : Bool
        @get_list == GetList::Page && @mode.tree? && empty_tree? && @db.in_memory?
      end

      private def get_panel? : Bool
        @get_list == GetList::Panel && @mode == Mode::Serve
      end

      # "Type an address...": the whole panel, with the address field focused.
      private def get_type_address! : Nil
        @actions["serve"].call
        pull_focus_clicked!("url")
      end

      # The get list closes first, then Decorate's own steps.
      private def outer_escape! : Bool
        get_escape! || decorate_escape!
      end

      private def get_escape! : Bool
        return false unless get_page_listing? || get_panel?
        close_get_list!
        close_to_tree!
        close_discovery!
        async_changed!
        true
      end

      private def get_hit?(rect : {Int32, Int32, Int32, Int32}?, px : Int32, py : Int32) : Bool
        return false unless r = rect
        px >= r[0] && px < r[0] + r[2] && py >= r[1] && py < r[1] + r[3]
      end

      # The action of the pairing strip's button under (px, py), or nil.
      private def pairing_strip_hit(px : Int32, py : Int32) : String?
        return unless pair_offer
        @pairing_strip_hits.find { |r| get_hit?({r[0], r[1], r[2], r[3]}, px, py) }.try(&.[4])
      end

      # What a press on a listed row's button does, or nil.
      private def get_row_hit(px : Int32, py : Int32) : Proc(Nil)?
        return unless row = @get_row_hits.find { |r| get_hit?({r[0], r[1], r[2], r[3]}, px, py) }
        url, stated = row[4], row[5]
        -> { get_from!(url, stated) }
      end

      # A press on a row's button, which the row under it does not take.
      private def get_row_click?(px : Int32, py : Int32) : Bool
        return false unless press = get_row_hit(px, py)
        press.call
        true
      end

      # What a press at (px, py) does on the empty page's button or its list,
      # or nil. A row's button is asked first: the row under it does not take
      # the press.
      private def empty_get_hit(px : Int32, py : Int32) : Proc(Nil)?
        return unless @mode.tree? && empty_tree? && @db.in_memory?
        unless get_page_listing?
          return get_hit?(@empty_get_rect, px, py) ? -> { @actions["empty-get"].call; nil } : nil
        end
        if press = get_row_hit(px, py)
          return press
        end
        get_hit?(@get_type_rect, px, py) ? -> { @actions["get-type-address"].call; nil } : nil
      end

      # The address `get-pin:` states are about.
      GET_PIN_URL = "http://192.168.1.40:7373/research"

      # `get-pin:<code|second|fetching|offer>`: "research on nixos" being
      # got, at the step named, with no computer behind it. `get-pin:row`
      # says the fetch already pinned is a get.
      def pin_get!(which : String) : Nil
        return offer_pairing!("nixos", GET_PIN_URL) if which == "offer"
        return pin_get_landing!("nixos", pull_address) if which == "row"
        fill_pull_address!(GET_PIN_URL)
        pull_focus_code!
        @get_asked = {GET_PIN_URL, "research", "nixos", "research"}
        pin_get_into!(GET_PIN_URL, File.join(File.dirname(@db.path), "research.burl"))
        return if which == "code"
        @pull_code_field.set("482913")
        pin_pull_checked!(which == "second" ? "second" : "fetching")
        pin_get_landing!("nixos", GET_PIN_URL) if which == "fetching"
      end

      # `get-row:<i>`: the press on the listed row's button.
      def press_get_row!(index : Int32) : Nil
        return unless row = @disc_source.try(&.snapshot.rows[index]?)
        get_from!(row.base_url, row.name)
      end

      # `get-open-here:<i>`: that row marked as synced with, which takes key
      # files no scenario has.
      @get_open_pin : String? = nil

      def pin_get_open_here!(index : Int32) : Nil
        @get_open_pin = @disc_source.try(&.snapshot.rows[index]?).try(&.base_url)
      end

      private def draw_get_button(label : Array(String), x : Int32, y : Int32, w : Int32, h : Int32,
                                  size : Int32) : Nil
        theme = Palette.current
        fill, outline, ink = {theme.control_fill, theme.control_outline, theme.control_text}.map do |c|
          Raylib::Color.new(r: c.r, g: c.g, b: c.b, a: 255_u8)
        end
        Raylib.draw_rectangle(x, y, w, h, fill)
        draw_thin_outline(x, y, w, h, outline)
        step = size + 2
        top = y + (h - label.size * step + 2) // 2
        label.each_with_index do |line, i|
          draw_text(line, x + (w - measure_text(line, size)) // 2, top + i * step, size, ink)
        end
      end

      # The button under the hints and the recent list: its lines and height
      # in a pane `pane_w` wide.
      private def empty_get_lines(pane_w : Int32) : Array(String)
        # A narrow pane gives the words the padding, to keep them two lines.
        room = pane_w - 2 * EMPTY_PAD - 2 * EMPTY_LINE_GAP
        return [] of String if room <= 0
        link_wrap(GET_EMPTY_LABEL, room, EMPTY_TEXT_SIZE)
      end

      private def draw_empty_get(pane_x : Int32, pane_w : Int32, y : Int32) : Nil
        lines = empty_get_lines(pane_w)
        return if lines.empty?
        w = lines.max_of { |l| measure_text(l, EMPTY_TEXT_SIZE) } + 2 * LINK_BUTTON_PADDING
        w = {w, pane_w - 2 * EMPTY_PAD}.min
        h = {lines.size * (EMPTY_TEXT_SIZE + 2) + 10, LINK_BUTTON_HEIGHT}.max
        x = pane_x + (pane_w - w) // 2
        draw_get_button(lines, x, y, w, h, EMPTY_TEXT_SIZE)
        record_region("body.get_button", x, y, w, h)
        @empty_get_rect = {x, y, w, h}
      end

      # The list on the empty page, where the button was.
      private def draw_get_page(pane_x : Int32, pane_w : Int32, y : Int32) : Nil
        w = {LINK_ROW_WIDTH, pane_w - 2 * EMPTY_PAD}.min
        x = pane_x + (pane_w - w) // 2
        y = draw_disc_list(x, y, w)
        lw = measure_text(GET_TYPE_LABEL, EMPTY_TEXT_SIZE)
        lx = pane_x + (pane_w - lw) // 2
        draw_text(GET_TYPE_LABEL, lx, y, EMPTY_TEXT_SIZE, Palette.link)
        record_region("body.get_type", lx, y, lw, EMPTY_TEXT_SIZE)
        @get_type_rect = {lx, y - 4, lw, EMPTY_TEXT_SIZE + 8}
      end

      private def close_get_list! : Nil
        @get_list = nil
      end

      private def forget_empty_get_rects! : Nil
        @empty_get_rect = nil
        @get_type_rect = nil unless get_panel?
      end

      private def forget_get_address! : Nil
        @get_address_rect = nil
      end

      # "Type an address..." under the list alone, centred in the panel.
      private def draw_get_type_link(x : Int32, row : Int32) : Nil
        _, _, w, _ = serve_panel_bounds
        lw = measure_text(GET_TYPE_LABEL, MENU_FONT_SIZE)
        lx = x + (w - lw) // 2
        draw_text(GET_TYPE_LABEL, lx, row, MENU_FONT_SIZE, Palette.link)
        record_disc_rect("panel.serve.get_type", lx, row, lw, MENU_FONT_SIZE)
        @get_type_rect = {lx, row - 4, lw, MENU_FONT_SIZE + 8}
      end

      # Pull's line for a copy that would not import: two notebooks with no
      # shared history get plain words, and the cause is kept for Pair's line.
      private def get_pull_refused(url : String, ex : Burl::Import::Refused) : String
        cause = error_line(url, ex, "Pull")
        @pull_unrelated_cause = cause
        ex.message.try(&.starts_with?("no shared root")) ? GET_PULL_UNRELATED : cause
      end

      private def get_actions : Hash(String, Proc(Nil))
        verb_table({
          "empty-get"        => -> { empty_get! },
          "get-list"         => -> { get_list_panel! },
          "get-type-address" => -> { get_type_address! },
          "get-from-address" => -> { get_from_address! },
          "get-second"       => -> { get_second! },
          "get-cancel"       => -> { get_cancel! },
          "get-pair"         => -> { get_pair! },
          "get-pair-not-now" => -> { get_pair_not_now! },
        } of String => Proc(Nil))
      end

      # The height the offer to pair takes above the footer.
      def pairing_strip_h : Int32
        pair_offer ? GET_OFFER_H : 0
      end

      private def draw_get_offer : Nil
        @pairing_strip_hits.clear
        return unless pair_offer
        y = content_h
        Raylib.draw_rectangle(0, y, @window_w, GET_OFFER_H, SHADER_OFFER_BG)
        draw_hrule(0, y, @window_w, shader_offer_line_color)
        buttons = [{"Pair...", "get-pair"}, {"Not now", "get-pair-not-now"}]
        widths = buttons.map { |label, _| measure_text(label, MENU_FONT_SIZE) + 24 }
        right = @window_w - GET_OFFER_PAD - widths.sum - GET_OFFER_PAD * buttons.size
        text = pair_offer_fitted({right - GET_OFFER_PAD, 0}.max) || return
        draw_text(text, GET_OFFER_PAD, y + (GET_OFFER_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE,
          shader_offer_text_color)
        x = right + GET_OFFER_PAD
        buttons.each_with_index do |(label, action), i|
          draw_get_button([label], x, y + 3, widths[i], GET_ROW_BUTTON_H, MENU_FONT_SIZE)
          record_region("get_offer.button", x, y + 3, widths[i], GET_ROW_BUTTON_H)
          @pairing_strip_hits << {x, y + 3, widths[i], GET_ROW_BUTTON_H, action}
          x += widths[i] + GET_OFFER_PAD
        end
        record_region("get_offer", 0, y, @window_w, GET_OFFER_H)
      end

      # "open here": the row is a computer this notebook is paired with
      # (`#paired_row`), and that computer has not said its copy is another
      # notebook.
      private def disc_row_open_here?(r : Burl::Discovery::Listing::Row) : Bool
        return true if @get_open_pin == r.base_url
        computer = paired_row(r) || return false
        theirs = computer.entry.their_notebook
        theirs.nil? || theirs == Burl::Identity::Link.notebook_of(@db.db)
      end

      # The name comes first: "recent host" leaves a row too narrow for both.
      private def disc_make_room!(tags : Array(Tuple(String, Raylib::Color, Raylib::Color)),
                                  name_w : Int32, room : Int32) : Nil
        taken = tags.sum { |label, _, _| measure_text(label, DISC_TAG_FONT_SIZE) + 18 }
        tags.reject! { |label, _, _| label == "recent host" } if name_w > room - taken
      end

      # "Get notebook..." on a row, but not while a transfer runs. Returns
      # where the space left of it ends.
      private def draw_get_row_button(r : Burl::Discovery::Listing::Row, right : Int32, y : Int32,
                                      moving : String?) : Int32
        return right if moving || transfer_running?
        w = measure_text(GET_ROW_LABEL, DISC_DETAIL_FONT_SIZE) + 12
        x = right - w
        by = y + (DISC_ROW_H - GET_ROW_BUTTON_H) // 2
        draw_get_button([GET_ROW_LABEL], x, by, w, GET_ROW_BUTTON_H, DISC_DETAIL_FONT_SIZE)
        record_disc_rect("panel.serve.disc.get", x, by, w, GET_ROW_BUTTON_H)
        @get_row_hits << {x, by, w, GET_ROW_BUTTON_H, r.base_url, r.name}
        x - 6
      end

      # Beside the label, once the field holds an address no row names.
      private def draw_get_address(left : Int32, row : Int32, text_w : Int32) : Nil
        return unless get_address_offered? && get_destination_for(pull_address).nil?
        w = measure_text(GET_ADDRESS_LABEL, MENU_FONT_SIZE)
        return if w + measure_text("Address of the host", MENU_FONT_SIZE) + 8 > text_w
        x = left + text_w - w
        draw_text(GET_ADDRESS_LABEL, x, row, MENU_FONT_SIZE, Palette.link)
        record_in_serve_band("panel.serve.get_address", x, row, w)
        @get_address_rect = {x, row - 2, w, MENU_FONT_SIZE + 4}
      end

      # The open notebook was asked for: say so, and wait for the press.
      private def draw_get_second(left : Int32, row : Int32, text_w : Int32) : Int32
        return row unless line = second_copy_line
        Footer.wrap(line, text_w, PULL_REFUSAL_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |chunk|
          draw_text(chunk, left, row, MENU_FONT_SIZE, Palette.remark)
          row += PULL_LINE_H
        end
        {% for spec in [{"Get", "get-second", 0}, {"Cancel", "get-cancel", 110}] %}
          serve_button(Raylib::Rectangle.new(x: (left + {{spec[2]}}).to_f32, y: row.to_f32,
            width: 100_f32, height: SERVE_BUTTON_H.to_f32), {{spec[0]}}, {{spec[1]}})
        {% end %}
        row + SERVE_BUTTON_H + 6
      end

      private def get_address_click?(px : Int32, py : Int32) : Bool
        return false unless serve_in_band?(px, py) && get_hit?(@get_address_rect, px, py)
        @actions["get-from-address"].call
        true
      end
    end
  end
end
