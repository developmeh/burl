require "raylib-cr/raygui"
require "burl-backend/burl/discovery/listing"
require "./app"
require "./app_discovery_remembered"
require "./footer"

module Burl
  module UI
    # The "On this network" list in the Serve panel: the burls that
    # answered, drawn as plan 411's D1a Revision 1 frames 03a-07 draw it
    # (approved by Paul, 2026-10-16), and placed as frame 08 Revision 2
    # places it (08a-08e, approved 2026-10-17): under the address and code
    # fields and anything Pull has written under them, 5 px down, above
    # Start and Pull. What is listed, and when a row stops answering, is the
    # listing's to decide (`Burl::Discovery::Listing`); this file draws a
    # snapshot of it each frame and turns a click on a row into an
    # address.
    #
    # The listing re-asks every `Listing::REASK` on its own, so the panel
    # keeps no timer. Every relative time drawn here ("looked 3 s ago",
    # "last answered 1 min ago") is measured against the snapshot's
    # `taken_at`, never the clock, so a golden drawn from a fake listing
    # reads the same on every run.
    class App
      DISC_HEADER_H         = 30
      DISC_BUTTON_W         = 96
      DISC_BUTTON_H         = 24
      DISC_ROW_H            = 45
      DISC_LOOKING_H        = 46
      DISC_EMPTY_LINE       = 20
      DISC_GAP              = 12
      DISC_ABOVE            =  5
      DISC_TAG_H            = 18
      DISC_DETAIL_FONT_SIZE = 14
      DISC_TAG_FONT_SIZE    = 12
      DISC_EMPTY_MAX_LINES  =  6

      # The frames' row tints and tag colours (D1a Revision 1). Fixed
      # rather than themed, as `SERVE_WARNING` is: the panel has no theme
      # slot for a selected row, and a tag that changed hue with the theme
      # would stop matching the frames Paul approved.
      DISC_SELECTED = Raylib::Color.new(r: 0xd6, g: 0xed, b: 0xff, a: 0xff)
      DISC_HOVER    = Raylib::Color.new(r: 0xea, g: 0xf5, b: 0xff, a: 0xff)
      DISC_RULE     = Raylib::Color.new(r: 0xe2, g: 0xe2, b: 0xe2, a: 0xff)
      DISC_BAR      = Raylib::Color.new(r: 0x66, g: 0xbf, b: 0xff, a: 0xff)
      DISC_BAR_BG   = Raylib::Color.new(r: 0xe2, g: 0xe2, b: 0xe2, a: 0xff)
      DISC_DIM      = Raylib::Color.new(r: 0x9a, g: 0x9a, b: 0x9a, a: 0xff)
      DISC_AMBER    = Raylib::Color.new(r: 0x9a, g: 0x5b, b: 0x00, a: 0xff)
      # The "trusted" chip, as j3-trust-from-discovery drew it (REVIEW 1097).
      DISC_GREEN     = Raylib::Color.new(r: 0x2e, g: 0x7d, b: 0x32, a: 0xff)
      DISC_GREEN_BG  = Raylib::Color.new(r: 0xe6, g: 0xf4, b: 0xe6, a: 0xff)
      DISC_AMBER_BG  = Raylib::Color.new(r: 0xff, g: 0xf4, b: 0xdc, a: 0xff)
      DISC_GREY_BG   = Raylib::Color.new(r: 0xec, g: 0xec, b: 0xec, a: 0xff)
      DISC_GREY_RULE = Raylib::Color.new(r: 0xcc, g: 0xcc, b: 0xcc, a: 0xff)
      DISC_PULLING   = Raylib::Color.new(r: 0x2c, g: 0x53, b: 0x6f, a: 0xff)

      # The listing the open panel draws, or nil while the panel is shut.
      # Opened by the "serve" action, or by Decorate freezing the panel,
      # and closed the first frame the panel is no longer up, whichever
      # way it left (`#close_discovery_if_shut!`).
      @disc_source : Burl::Discovery::Listing::Source? = nil

      # Whether `@disc_source` is the frozen panel's, so that opening the
      # real panel replaces it rather than keeping a fake that never
      # reaches the network.
      @disc_for_freeze = false

      # The fingerprint the live listing was built to hide, nil when the
      # machine had no host key yet. Something can mint or replace the
      # key while the panel is open: this window's Start, another
      # window's, or `burl-backend serve` (`#restart_discovery!`).
      @disc_own : String? = nil

      # The key file's device, inode, mtime and size when it was last read,
      # or nil when there was no file. `#restart_discovery!` re-reads the
      # key only when this changes.
      @disc_key_stamp : Tuple(UInt64, UInt64, Int64, Int64, Int64)? = nil

      # Where each row was drawn last frame, with the address a click on it
      # fills. Read by `#update_serve` on the next frame's release edge.
      @disc_row_rects = [] of Tuple(Int32, Int32, Int32, Int32, String)

      # A scripted hover, for the golden of frame 04: a script cannot move
      # the pointer, and the pointer test would clear a hover set any other
      # way (HANDOFF.md, "`BURL_UI_SCRIPT` replays before the first frame").
      @disc_hover_pin : Int32? = nil
      # A scripted absence of hover, for every other golden of the list.
      # The harness never moves the pointer, and where it rests falls on
      # a row, which frame 08b draws plain (BUG DISCHOVER).
      @disc_hover_off = false

      # What one drawn row said, kept for the manifest.
      record DiscDrawnRow, name : String, detail : String, tags : Array(String), look : String

      # What the list drew this frame, for the manifest: the header's
      # status, whether "Look again" took presses, the empty reason's
      # headline, the "Looking..." label, and each row.
      #
      # Kept apart from `@disc_source` because the manifest is written
      # after `#shutdown!` has closed the listing.
      @disc_drawn_state : String? = nil
      @disc_drawn_header : String = ""
      @disc_drawn_button : Bool = true
      @disc_drawn_reason : String? = nil
      @disc_drawn_detail : String? = nil
      @disc_drawn_looking : String? = nil
      @disc_drawn_rows = [] of DiscDrawnRow

      @disc_synced = [] of Burl::Serve::SyncRecord::Entry

      # "open here": this notebook has synced with that computer at that
      # address. synced.json holds the computer's root and the row its new
      # key, so the two meet at the key kept for the address under the root.
      private def disc_row_open_here?(r : Burl::Discovery::Listing::Row) : Bool
        key = r.new_fingerprint
        return false if @disc_synced.empty? || key.nil? || r.moved_from
        own = Burl::Identity::Link.notebook_of(@db.db)
        url = r.base_url.rstrip('/')
        @disc_synced.any? do |entry|
          next false unless entry.url.rstrip('/') == url
          next false unless entry.their_notebook.nil? || entry.their_notebook == own
          host = Burl::Serve::KnownHosts.host_of(entry.url) || next false
          kept = Burl::Serve::KnownHostKeys.entry_for(host) || next false
          kept.root == entry.computer && kept.ended.nil? && kept.fingerprint == key
        end
      end

      def disc_source : Burl::Discovery::Listing::Source?
        @disc_source
      end

      # Called by the "serve" action. Reopening onto a panel that is
      # already up keeps its listing, so rows that have answered stay.
      def open_discovery! : Nil
        @disc_hover_pin = nil
        @disc_hover_off = false
        close_discovery! if @disc_for_freeze
        @disc_source ||= new_discovery_source
      end

      # Decorate's frozen panel draws as the panel draws when opened
      # (plan 186 9b, F-b): the list on its first look, just begun. Always
      # the fake, because a frozen panel takes no presses and has no
      # reason to bind 5353.
      def open_frozen_discovery! : Nil
        close_discovery!
        @disc_hover_pin = nil
        @disc_hover_off = false
        @disc_source = first_look_fake
        @disc_for_freeze = true
      end

      # Whether opening the panel starts the live listing, which binds UDP
      # 5353 and probes recent hosts. False by default, so a spec or a
      # scenario never reaches the network unless it says so; `ui.cr` sets
      # it outside the render harness.
      property discovery_live : Bool = false

      # Builds the live listing from the fingerprint it hides. Nil means
      # the network's own; a spec sets one that records the fingerprint
      # and binds nothing.
      property disc_live_listing : Proc(String?, Burl::Discovery::Listing::Source)? = nil

      # The live listing on the network context, with this machine's own
      # server hidden by its fingerprint. Otherwise a fake still on its
      # first look, which a scenario replaces with a `disc:<state>` step
      # (`DiscFixtures`).
      #
      # The fingerprint is the machine's host key, read whether or not
      # this window serves: every burl window on a machine serves under
      # the one key, so another window's server is hidden too.
      private def new_discovery_source : Burl::Discovery::Listing::Source
        return first_look_fake unless @discovery_live
        @disc_key_stamp = disc_key_stamp
        own = @disc_own = own_host_fingerprint
        if build = @disc_live_listing
          return build.call(own)
        end
        Burl::Serve::RecentHosts.listing(own, launch: Network.launcher("discovery"),
          own_new_fingerprint: own_new_host_fingerprint, remembered: disc_remembered)
      end

      private def first_look_fake : Burl::Discovery::Listing::Source
        Burl::Discovery::FakeListing.new(
          Burl::Discovery::Listing::Snapshot.new(
            Burl::Discovery::Listing::State::Looking,
            look_progress: 0.0, taken_at: Time.utc))
      end

      # Read, never minted: a panel that only looks must not create the
      # key a server is later pinned by. A key that cannot be read hides
      # nothing rather than keep the panel from opening.
      private def own_host_fingerprint : String?
        Burl::Serve::HostKey.fingerprint_at
      rescue ArgumentError | Burl::Serve::HostKey::Error
        nil
      end

      # The key pair's fingerprint, read the same way: this machine's row
      # is hidden by either key.
      private def own_new_host_fingerprint : String?
        Burl::Serve::HostKeyPair.fingerprint_at
      rescue ArgumentError | Burl::Serve::HostKey::Error
        nil
      end

      # A listing takes this machine's fingerprint once, at construction.
      # When a key is minted on a machine that had none, or replaced by
      # a different one, the open panel's listing is replaced, at the cost
      # of one fresh look, rather than list this machine's own server.
      #
      # Run every frame as well as on this window's Start and Stop,
      # because another process can write the key while the panel is
      # open: `burl-backend serve` or a second window (BUG DISCLOOSE,
      # BUG DISCKEY). A frame costs one `stat`; the key is read only when
      # the file's device, inode, mtime or size moved. The size is there
      # because `HostKey.load` writes a key into an empty key file in
      # place, truncating and then writing: a frame between the two reads
      # an empty file, and the write usually lands in the same mtime tick.
      # A key file that is gone or unreadable keeps the listing, because a
      # server started under the old key still holds it in memory.
      def restart_discovery! : Nil
        return unless @disc_source && @discovery_live
        return if @disc_for_freeze
        stamp = disc_key_stamp
        return if stamp == @disc_key_stamp
        @disc_key_stamp = stamp
        own = own_host_fingerprint
        return if own.nil? || own == @disc_own
        close_discovery!
        @disc_source = new_discovery_source
      end

      private def disc_key_stamp : Tuple(UInt64, UInt64, Int64, Int64, Int64)?
        return nil unless LibC.stat(Burl::Serve::HostKey.path, out stat).zero?
        mtime = {% if flag?(:darwin) %} stat.st_mtimespec {% else %} stat.st_mtim {% end %}
        {stat.st_dev.to_u64, stat.st_ino.to_u64, mtime.tv_sec.to_i64, mtime.tv_nsec.to_i64, stat.st_size.to_i64}
      end

      # The listing's work at the top of every frame: close it if the
      # panel has gone, and otherwise rebuild it if a key has appeared.
      def tend_discovery! : Nil
        close_discovery_if_shut!
        restart_discovery!
      end

      # A LAN row leaves when the panel closes (frame 06), and the
      # listing's sockets go with it, whether the panel left by Escape, a
      # click away, the merge preview opening or another file being
      # opened.
      def close_discovery_if_shut! : Nil
        up = @disc_for_freeze ? decorate_frozen == "panel.serve" : @mode == Mode::Serve
        # Type their code (PAIR-PERSON P3) lists the same burls in the
        # Identity dialog, so its listing stays up while that box is open.
        up ||= @mode == Mode::Identity && person_stage.type?
        up ||= get_page_listing?
        # And while the file is chosen, so the row pressed is still listed.
        up ||= @mode == Mode::FileBrowser && @browse_purpose.get_notebook?
        @get_list = nil unless up
        close_discovery! unless up
      end

      # Also called by `#shutdown!`, because quitting with the panel open
      # never reaches another frame.
      def close_discovery! : Nil
        return unless source = @disc_source
        source.close
        @disc_source = nil
        @disc_for_freeze = false
        @disc_row_rects.clear
      end

      def disc_look_again! : Nil
        return unless source = @disc_source
        return if source.snapshot.looking?
        source.look_again
      end

      def pin_disc_hover!(index : Int32) : Nil
        @disc_hover_pin = index
      end

      def pin_disc_hover_off! : Nil
        @disc_hover_off = true
      end

      # A click on a row: the address takes the row's `http://address:port`
      # and the keyboard moves to the code (Paul's ruling on D1a Q2,
      # 2026-10-16). The code is left as it is: it is read off the other
      # machine, and only the person knows whether it is still current.
      # Nothing happens while a fetch or a send is running (frame 07,
      # send-sending).
      #
      # By index for the `disc-click:<row>` script step, which has no drawn
      # frame to hit-test; a pointer's click goes through `#disc_click_at?`.
      def disc_choose!(index : Int32) : Nil
        return unless source = @disc_source
        return unless row = source.snapshot.rows[index]?
        disc_choose_url!(row.base_url)
      end

      private def disc_choose_url!(url : String) : Nil
        return if transfer_running?
        fill_pull_address!(url)
        pull_focus_code!
      end

      # Replaces the open panel's listing, closing the one it held: the
      # `disc:<state>` script step (`DiscFixtures`).
      def use_discovery_source!(source : Burl::Discovery::Listing::Source) : Nil
        @disc_source.try(&.close)
        @disc_source = source
      end

      # The name of the listed row the address field names, or nil when the
      # address was typed. A pull records it in `recent_hosts`, so a host
      # pulled from a row is listed later under the same name (frame 05).
      def disc_pull_name : String?
        return nil unless source = @disc_source
        url = pull_address
        source.snapshot.rows.find { |r| r.base_url == url }.try(&.name)
      end

      # The new key's fingerprint the listed row at the address field's
      # address shows, or nil when there is no such row or it has no new
      # key. Pull and Send take only a host that proves this key at that
      # address. An old key is left out here, for every caller: no host
      # proves one any more, and a computer known by an old key alone is
      # met again by code, as burl-backend pull meets it (plan 2622, CH7).
      def disc_pull_fingerprint : String?
        return nil unless source = @disc_source
        url = pull_address
        source.snapshot.rows.find { |r| r.base_url == url }.try { |row| disc_row_key(row) }
      end

      # The new key `row` shows, or nil when it shows none or an old one.
      def disc_row_key(row : Burl::Discovery::Listing::Row) : String?
        shown = row.shown_fingerprint
        shown if shown.try(&.starts_with?(Burl::Serve::HostKeyPair::FINGERPRINT_PREFIX)) # rule:rownewkey
      end

      # Said when the host at a listed row's address proved a key other
      # than the one the row showed: the address, the row's name, and what
      # did not happen.
      DISC_OTHER_HOST = "%s is not %s. %s"

      # `DISC_OTHER_HOST` for the row the address field names, ending in
      # `outcome`; nil when that row named no new key.
      def disc_other_host_text(outcome : String) : String?
        return nil unless disc_pull_fingerprint
        name = disc_pull_name || return nil
        DISC_OTHER_HOST % {pull_address, name, outcome}
      end

      # The release edge of a click inside the band, from `#update_serve`.
      # True when it landed on a row.
      private def disc_click? : Bool
        return false unless serve_pointer_in_band?
        disc_click_at?(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # A click at (px, py) fills the address of the row drawn there last
      # frame, read off that frame's rectangle and never off the row's
      # index: the rows can change between the draw and the release (a LAN
      # host's goodbye removes its row), and every later index then names
      # a different host from the one under the pointer.
      def disc_click_at?(px : Int32, py : Int32) : Bool
        return false if transfer_running?
        return true if get_row_click?(px, py)
        # The list alone has no address field to fill.
        if get_panel?
          return false unless get_hit?(@get_type_rect, px, py)
          @actions["get-type-address"].call
          return true
        end
        hit = @disc_row_rects.find { |r| px >= r[0] && px < r[0] + r[2] && py >= r[1] && py < r[1] + r[3] }
        return false unless hit
        disc_choose_url!(hit[4])
        true
      end

      # The row under the pointer, or the pinned one, or none when a script
      # pinned that. No row is hot while a fetch or a send runs, because
      # none takes a click.
      private def disc_hover_index(rects : Array(Tuple(Int32, Int32, Int32, Int32, String))) : Int32?
        return nil if transfer_running?
        if pin = @disc_hover_pin
          return pin
        end
        return nil if @disc_hover_off
        return nil unless get_page_listing? || serve_pointer_in_band?
        px, py = Raylib.get_mouse_x, Raylib.get_mouse_y
        rects.index { |r| px >= r[0] && px < r[0] + r[2] && py >= r[1] && py < r[1] + r[3] }
      end

      # "3 s ago", "1 min ago", "2 days ago", or the date once it is a week
      # old ("9 Oct"), as the frames write them. The date is the day on
      # this machine's clock, whatever zone `at` was stored in (recent
      # hosts are stored in UTC), and carries its year when that is not
      # this year ("9 Oct 2025").
      def self.disc_ago(at : Time, now : Time, location : Time::Location = Time::Location.local) : String
        span = now - at
        secs = {span.total_seconds.to_i, 0}.max
        if secs < 60
          "#{secs} s ago"
        elsif secs < 3600
          "#{secs // 60} min ago"
        elsif secs < 86_400
          "#{secs // 3600} h ago"
        elsif secs < 7 * 86_400
          days = secs // 86_400
          days == 1 ? "1 day ago" : "#{days} days ago"
        else
          local = at.in(location)
          local.year == now.in(location).year ? local.to_s("%-d %b") : local.to_s("%-d %b %Y")
        end
      end

      # Whole seconds until the listing looks again, as the header counts
      # them down: `Listing::REASK` after the last look ended
      # (`Lister#main` waits that long once a look is over), rounded up so
      # it reads 0 only when the look is due. Measured against the
      # snapshot's `taken_at` like every other time here.
      def self.disc_next_look(looked_at : Time, taken_at : Time) : Int32
        reask = Burl::Discovery::Listing::REASK.total_seconds
        left = reask - (taken_at - looked_at).total_seconds
        left.clamp(0.0, reask).ceil.to_i
      end

      # The header's status candidates, left of "Look again", best first.
      # The first is the whole wording; the rest are what is left when the
      # panel is too narrow for it (the panel shrinks with the window), the
      # countdown going before the prefix because the prefix is the only
      # explanation of why the LAN half is missing. The last is always
      # drawable: nothing at all.
      private def disc_header_candidates(snap : Burl::Discovery::Listing::Snapshot) : Array(String)
        return ["looking...", ""] if snap.looking?
        secs = snap.looked_at.try { |t| App.disc_next_look(t, snap.taken_at) }
        return [""] unless secs
        # With rows listed, the box cannot say why the LAN half is missing,
        # so the header does (frame 05). The countdown is shorter there:
        # "next in N s" after "no multicast route", "next N s" after "inbound
        # mDNS filtered", the longest prefix. Not "next look in" (Paul,
        # 2026-11-16, REVIEW 1316): that form overran the title beside the
        # prefix (measured on disc-recent and disc-filtered-listed).
        unless snap.rows.empty?
          case snap.state
          when .no_route?
            return ["no multicast route · next in #{secs} s", "no multicast route", ""]
          when .filtered?
            return ["inbound mDNS filtered · next #{secs} s", "inbound mDNS filtered", ""]
          end
        end
        ["next look in #{secs} s", ""]
      end

      # The first candidate that fits in `room` pixels.
      private def disc_header_text(snap : Burl::Discovery::Listing::Snapshot, room : Int32) : String
        disc_header_candidates(snap).find { |s| measure_text(s, DISC_DETAIL_FONT_SIZE) <= room } || ""
      end

      # The empty box's headline and explanation, for a look that ended
      # with nothing listed (frames 03b and 03c). Nil while the first look
      # is still running, because the box never reads as empty while it is
      # asking (frame 03a).
      private def disc_empty_reason(snap : Burl::Discovery::Listing::Snapshot) : Tuple(String, String)?
        # The frames' own words: "are still tried" where the LAN half could
        # not ask (03b, 03c left), "were tried" where it asked and nothing
        # answered (03c right). With no recent host to try, the words are
        # Paul's (plan 411, 2026-10-17); no frame draws that case.
        tried = snap.state.nothing? ? "were tried" : "are still tried"
        recent = if snap.recent_tried > 0
                   "Recent hosts #{tried} by address: none answered (#{snap.recent_tried} tried)."
                 else
                   "No past hosts to check yet. Once you pull from a burl, it's tried here next time."
                 end
        case snap.state
        when .no_route?
          {"This machine cannot ask the network.",
           "No route to the mDNS group (224.0.0.251). On a VPN such as WiFiman this is expected. #{recent}"}
        when .filtered?
          {"Inbound mDNS is filtered on this machine.",
           "This machine did not hear its own question, so answers from the LAN cannot reach it either. " \
           "A firewall that drops UDP port 5353 is the usual cause. #{recent}"}
        when .nothing?, .listed?
          {"Nothing is serving on this network.",
           "This machine heard its own question, and no burl answered on the LAN for " \
           "#{Burl::Discovery::Listing::LOOK.total_seconds.to_i} s. #{recent}"}
        else
          nil
        end
      end

      # The list, from `DISC_ABOVE` under the last line the pull section
      # drew, with no rule between them (frame 08 Revision 2). Returns the
      # next free row; with no listing, nothing is drawn and the row is
      # returned as it came.
      #
      # The whole section, header to the box's foot, is recorded as
      # `panel.serve.disc`, the parent the list's own regions nest in.
      private def draw_disc_list(left : Int32, row : Int32, text_w : Int32) : Int32
        top = @disc_source ? row + DISC_ABOVE : row
        bottom = draw_disc_section(left, top, text_w)
        record_disc_rect("panel.serve.disc", left, top, text_w, bottom - DISC_GAP - top) if bottom > top
        bottom > top ? bottom : row
      end

      private def draw_disc_section(left : Int32, row : Int32, text_w : Int32) : Int32
        @disc_row_rects.clear
        @get_row_hits.clear
        @disc_synced = @db.in_memory? ? [] of Burl::Serve::SyncRecord::Entry : sync_record.computers(@db.path)
        @disc_drawn_rows.clear
        @disc_drawn_reason = nil
        @disc_drawn_detail = nil
        @disc_drawn_looking = nil
        @disc_drawn_state = nil
        return row unless source = @disc_source
        snap = source.snapshot
        @disc_drawn_state = snap.state.to_s

        row = draw_disc_header(left, row, text_w, snap)
        first_look = snap.state.looking?
        if snap.rows.empty? && !first_look
          return draw_disc_empty(left, row, text_w, snap)
        end

        # Remembered rows say "asking..." themselves, with no bar under them.
        bar = first_look && snap.rows.none?(&.synced_at)
        box_h = DISC_ROW_H * snap.rows.size + 1 + (bar ? DISC_LOOKING_H : 0)
        Raylib.draw_rectangle(left, row, text_w, box_h, RENAME_FIELD_BG)
        draw_thin_outline(left, row, text_w, box_h, find_border_color)
        record_disc_rect("panel.serve.disc.list", left, row, text_w, box_h)

        y = row + 1
        rects = snap.rows.map_with_index do |r, i|
          {left + 1, y + DISC_ROW_H * i, text_w - 2, DISC_ROW_H - 1, r.base_url}
        end
        hover = disc_hover_index(rects)
        snap.rows.each_with_index do |r, i|
          draw_disc_row(r, left, y, text_w, snap, i == hover)
          y += DISC_ROW_H
        end
        @disc_row_rects.concat(rects)
        y = draw_disc_looking(left, y, text_w, snap) if bar
        row + box_h + DISC_GAP
      end

      private def draw_disc_header(left : Int32, row : Int32, text_w : Int32,
                                   snap : Burl::Discovery::Listing::Snapshot) : Int32
        draw_text("Computers", left, row + 3, MENU_FONT_SIZE, Palette.text, Fonts::Face::Bold)
        bx = left + text_w - DISC_BUTTON_W
        button = Raylib::Rectangle.new(x: bx.to_f32, y: row.to_f32,
          width: DISC_BUTTON_W.to_f32, height: DISC_BUTTON_H.to_f32)
        # Greyed while a look runs: a second press would only start the
        # same look again (frame 03a). Drawn by hand in the frame's greys,
        # and not as a raygui button in its disabled state: raygui's
        # disabled colours are a blue-grey burl uses nowhere else, and
        # setting them is global to every button (`#todo_dropdown_disabled_style!`
        # sets them for the one dropdown that needs them). Not drawn as a
        # button at all, it takes no press.
        live = !snap.looking?
        if live
          @actions["disc-look-again"].call if Raygui.button(button, "Look again") != 0
        else
          Raylib.draw_rectangle(bx, row, DISC_BUTTON_W, DISC_BUTTON_H, DISC_GREY_BG)
          draw_thin_outline(bx, row, DISC_BUTTON_W, DISC_BUTTON_H, DISC_GREY_RULE)
          lw = measure_text("Look again", MENU_FONT_SIZE)
          draw_text("Look again", bx + (DISC_BUTTON_W - lw) // 2,
            row + (DISC_BUTTON_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, DISC_DIM)
        end
        record_disc_rect("panel.serve.disc.look_again", bx, row, DISC_BUTTON_W, DISC_BUTTON_H)

        # What the status may use: from the title's right edge to the
        # button. The status is right-aligned and grows leftward, so a long
        # one runs over the title rather than off the end: it is picked to
        # fit (`#disc_header_text`) and the rule
        # `region_within panel.serve.disc.status panel.serve.disc.status_room`
        # holds the picking to it.
        title_right = left + measure_text("Computers", MENU_FONT_SIZE, Fonts::Face::Bold)
        status = disc_header_text(snap, bx - 8 - title_right)
        sw = measure_text(status, DISC_DETAIL_FONT_SIZE)
        draw_text(status, bx - 8 - sw, row + 5, DISC_DETAIL_FONT_SIZE, Palette.muted)
        record_disc_rect("panel.serve.disc.status_room", title_right, row, bx - title_right, DISC_BUTTON_H)
        record_disc_rect("panel.serve.disc.status", bx - 8 - sw, row + 5, sw, DISC_DETAIL_FONT_SIZE) unless status.empty?
        @disc_drawn_header = status
        @disc_drawn_button = live
        row + DISC_HEADER_H
      end

      # The box that says why nothing is listed. One reason shows at a
      # time, in the listing's order (frame 03b).
      private def draw_disc_empty(left : Int32, row : Int32, text_w : Int32,
                                  snap : Burl::Discovery::Listing::Snapshot) : Int32
        return row unless reason = disc_empty_reason(snap)
        headline, body = reason
        lines = Footer.wrap(body, text_w - 20, DISC_EMPTY_MAX_LINES - 1) { |s|
          measure_text(s, DISC_DETAIL_FONT_SIZE)
        }
        box_h = 12 + DISC_EMPTY_LINE * (1 + lines.size)
        Raylib.draw_rectangle(left, row, text_w, box_h, RENAME_FIELD_BG)
        draw_thin_outline(left, row, text_w, box_h, find_border_color)
        record_disc_rect("panel.serve.disc.list", left, row, text_w, box_h)
        ty = row + 8
        draw_text(headline, left + 10, ty, MENU_FONT_SIZE, Chrome.ink)
        lines.each do |line|
          ty += DISC_EMPTY_LINE
          draw_text(line, left + 10, ty, DISC_DETAIL_FONT_SIZE, Palette.muted)
        end
        @disc_drawn_reason = headline
        @disc_drawn_detail = body
        row + box_h + DISC_GAP
      end

      # The first look's last line, under any rows that have answered:
      # "Looking..." and a bar for the `Listing::LOOK` it lasts (frame 03a).
      private def draw_disc_looking(left : Int32, y : Int32, text_w : Int32,
                                    snap : Burl::Discovery::Listing::Snapshot) : Int32
        frac = (snap.look_progress || 1.0).clamp(0.0, 1.0)
        look_s = Burl::Discovery::Listing::LOOK.total_seconds
        label = "#{disc_seconds(frac * look_s)} s of #{look_s.to_i}"
        draw_text("Looking...", left + 10, y + 6, MENU_FONT_SIZE, Chrome.ink)
        lw = measure_text(label, DISC_DETAIL_FONT_SIZE)
        draw_text(label, left + text_w - 10 - lw, y + 7, DISC_DETAIL_FONT_SIZE, Palette.muted)
        bar_w = text_w - 20
        Raylib.draw_rectangle(left + 10, y + 30, bar_w, 4, DISC_BAR_BG)
        fill = (bar_w * frac).round.to_i
        if fill > 0
          Raylib.draw_rectangle(left + 10, y + 30, fill, 4, DISC_BAR)
          record_disc_rect("panel.serve.disc.bar", left + 10, y + 30, fill, 4)
        end
        @disc_drawn_looking = label
        y + DISC_LOOKING_H
      end

      # "0.5" and "2", as frame 03a writes them.
      private def disc_seconds(s : Float64) : String
        tenths = (s * 10).round.to_i
        tenths % 10 == 0 ? (tenths // 10).to_s : "#{tenths // 10}.#{tenths % 10}"
      end

      private def draw_disc_row(r : Burl::Discovery::Listing::Row, left : Int32, y : Int32,
                                text_w : Int32, snap : Burl::Discovery::Listing::Snapshot,
                                hovered : Bool) : Nil
        fetching = transfer_running?
        target = pull_address == r.base_url
        # The row being pulled from or sent to: "pulling" or "sending", the
        # word that is both its look and its one tag (frame 07,
        # send-sending).
        moving = (fetching && target) ? (@send_stage == "sending" ? "sending" : "pulling") : nil
        pulling = !moving.nil?
        quiet = r.silent?
        # Every row but that one is greyed during a transfer, as it takes
        # no clicks.
        dim = quiet || (fetching && !pulling)
        look = if moving
                 moving
               elsif target
                 "selected"
               elsif dim
                 "dim"
               elsif hovered
                 "hover"
               else
                 "plain"
               end
        bg = case look
             when "pulling", "sending", "selected" then DISC_SELECTED
             when "hover"                          then DISC_HOVER
             else                                       RENAME_FIELD_BG
             end
        Raylib.draw_rectangle(left + 1, y, text_w - 2, DISC_ROW_H - 1, bg)
        Raylib.draw_rectangle(left + 1, y + DISC_ROW_H - 1, text_w - 2, 1, DISC_RULE)
        record_disc_rect("panel.serve.disc.row", left + 1, y, text_w - 2, DISC_ROW_H - 1)

        # Where only getting is asked for, a row says nothing about itself
        # beyond whether it answers.
        listing = get_panel? || get_page_listing?
        tags = disc_tags(r, moving, quiet)
        tags.clear if listing && moving.nil? && !quiet && !r.asking?
        # The button stands at the right edge, the tags to its left, and the
        # second line stops short of it.
        right = draw_get_row_button(r, left + text_w - 10, y, moving)
        detail_w = right - (left + 10)
        name = (suffix = r.suffix) && !r.synced_at ? "#{r.name} (#{suffix})" : r.name
        disc_make_room!(tags, measure_text(name, MENU_FONT_SIZE), right - 4 - (left + 10))
        drawn_tags = tags.map do |label, fg, bg_tag|
          tw = measure_text(label, DISC_TAG_FONT_SIZE) + 12
          if dim && label != "not answering"
            fg, bg_tag = DISC_DIM, DISC_GREY_BG
          end
          x = right - tw
          ty = y + 6
          Raylib.draw_rectangle(x, ty, tw, DISC_TAG_H, bg_tag)
          draw_thin_outline(x, ty, tw, DISC_TAG_H, fg)
          draw_text(label, x + 6, ty + 2, DISC_TAG_FONT_SIZE, fg)
          record_disc_rect("panel.serve.disc.tag", x, ty, tw, DISC_TAG_H)
          right = x - 6
          label
        end

        name_w = right - 4 - (left + 10)
        name = Footer.truncate(name, name_w) { |s| measure_text(s, MENU_FONT_SIZE) }
        draw_text(name, left + 10, y + 5, MENU_FONT_SIZE, dim ? DISC_DIM : Chrome.ink)
        detail = Footer.truncate(disc_detail(r, moving, snap), detail_w) { |s|
          measure_text(s, DISC_DETAIL_FONT_SIZE)
        }
        draw_text(detail, left + 10, y + 24, DISC_DETAIL_FONT_SIZE, dim ? DISC_DIM : Palette.muted)

        have, total = moving == "sending" ? send_progress : {@pull_bytes, @pull_total}
        if pulling && total && total > 0
          Raylib.draw_rectangle(left + 1, y + DISC_ROW_H - 4, text_w - 2, 3, DISC_BAR_BG)
          fill = ((text_w - 2) * (have / total).clamp(0.0, 1.0)).round.to_i
          if fill > 0
            Raylib.draw_rectangle(left + 1, y + DISC_ROW_H - 4, fill, 3, DISC_BAR)
            record_disc_rect("panel.serve.disc.bar", left + 1, y + DISC_ROW_H - 4, fill, 3)
          end
        end
        @disc_drawn_rows << DiscDrawnRow.new(name, detail, drawn_tags, look)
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

      # Right to left: what matters most sits at the right edge. A quiet
      # row and the row being pulled from or sent to carry one tag that
      # replaces the rest (frames 06 and 07, send-sending); every other row
      # says it is unverified and where it was found.
      private def disc_tags(r : Burl::Discovery::Listing::Row, moving : String?,
                            quiet : Bool) : Array(Tuple(String, Raylib::Color, Raylib::Color))
        return [{moving, DISC_PULLING, DISC_HOVER}] if moving
        return [{"not answering", Palette.muted, DISC_GREY_BG}] if quiet
        return [{"asking...", Palette.muted, DISC_GREY_BG}] if r.asking?
        return [{"open here", DISC_GREEN, DISC_GREEN_BG}] if disc_row_open_here?(r)
        # Green once a signed sync with that computer has finished, in this
        # window or an earlier one, and "sync to finish" from the pairing
        # until then (REVIEW 2414, Q2 b). `#paired_row` says which row is a
        # paired computer.
        tags = [case paired_row(r).try(&.synced?)
        when true  then {"trusted", DISC_GREEN, DISC_GREEN_BG}
        when false then {"sync to finish", DISC_AMBER, DISC_AMBER_BG}
        else            {"unverified", DISC_AMBER, DISC_AMBER_BG}
        end]
        tags << {"recent host", Palette.muted, DISC_GREY_BG} if r.sources.recent?
        tags
      end

      # The second line: the address a click fills, then whichever of the
      # transfer's progress, the last answer, where the row moved from or
      # the name's age applies. A row moves only once its old address has
      # stopped answering, and says so until the panel closes (REVIEW 2582).
      private def disc_detail(r : Burl::Discovery::Listing::Row, moving : String?,
                              snap : Burl::Discovery::Listing::Snapshot) : String
        base = disc_place(r)
        if moving == "sending"
          "#{base} · #{send_row_detail}"
        elsif moving && @pull_rebuilding
          "#{base} · pulling: rebuilding the copy"
        elsif moving
          have = Footer.human_size(@pull_bytes)
          got = (total = @pull_total) ? "#{have} of #{Footer.human_size(total)}" : have
          "#{base} · pulling: #{got}"
        elsif !r.synced_at && !r.answering? && (at = r.last_answered)
          "#{base} · last answered #{App.disc_ago(at, snap.taken_at)}"
        elsif from = r.moved_from
          "#{base} · moved from #{from}"
        elsif at = r.synced_at
          "#{base} · #{App.disc_synced(at, snap.taken_at)}"
        elsif at = r.name_recorded_at
          "#{base} · name from last pull, #{App.disc_ago(at, snap.taken_at)}"
        else
          base
        end
      end

      # A rectangle recorded as the part of it inside the band, as
      # `#record_in_serve_band` does for a line of text.
      private def record_disc_rect(name : String, x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        if get_page_listing?
          record_region(name.sub("panel.serve.", "body.get_"), x, y, w, h) if w > 0
          return
        end
        top, band_h = serve_scroll_band
        y0 = {y, top}.max
        y1 = {y + h, top + band_h}.min
        return unless y1 > y0 && w > 0
        record_region(name, x, y0, w, y1 - y0)
      end

      # The list as drawn this frame, for the manifest's `discovery` key.
      def write_discovery_manifest(j : JSON::Builder) : Nil
        return unless state = @disc_drawn_state
        j.field "discovery" do
          j.object do
            j.field "state", state
            j.field "header", @disc_drawn_header
            j.field "look_again", @disc_drawn_button ? "enabled" : "greyed"
            j.field "reason", @disc_drawn_reason
            # The explanation under the headline, whole rather than as
            # wrapped, so a rule can assert the sentence a person reads.
            j.field "detail", @disc_drawn_detail
            j.field "looking", @disc_drawn_looking
            # What a click on a row writes, so a rule can say the click
            # landed (and, during a fetch, that it did not).
            j.field "address", @pull_url_field.text
            j.field "rows" do
              j.array do
                @disc_drawn_rows.each do |r|
                  j.object do
                    j.field "name", r.name
                    j.field "detail", r.detail
                    j.field "tags" { j.array { r.tags.each { |t| j.string t } } }
                    j.field "look", r.look
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
