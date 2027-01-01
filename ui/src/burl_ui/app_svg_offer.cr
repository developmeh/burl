require "raylib-cr/raygui"
require "./app"
require "./footer"
require "./svg_refs"

module Burl
  module UI
    @[Part("window")]
    class App
      # Plan 418 slice 1b, frames 1b-1 to 1b-5 (approved by Paul,
      # 2026-10-14): an SVG just attached names pictures by path, and
      # this panel offers to copy the ones on this disk in as attachments
      # of the same note, so the SVG still draws them. The SVG is already
      # attached when the panel opens; the panel decides only its
      # pictures, and Esc never undoes the attach.
      #
      # It is the Attach file panel's shape (`#file_browser_bounds`),
      # grown in height to its rows up to the space above the footer
      # (1b-5), and its rows scroll past that.

      # One line of the panel's list. `name` is the attachment name a
      # copyable picture will take (nil for a row with nothing to do);
      # `reuse` is an attachment of the note already holding the same
      # bytes under `name`.
      record SvgOfferRow, ref : SvgRefs::Ref, name : String?, note : String,
        reuse : Bool = false do
        def copy? : Bool
          !name.nil? && !reuse
        end
      end

      @svg_offer_svg : Burl::Attachment? = nil
      @svg_offer_rows = [] of SvgOfferRow
      @svg_offer_inline = 0
      @svg_offer_return : Mode = Mode::Tree
      @svg_offer_scroll = 0
      # The folder the offer read its paths against: Copy reads them
      # again, against the same folder (burl-ff's F1 and F2).
      @svg_offer_dir = ""

      private def svg_offer_actions : Hash(String, Proc(Nil))
        verb_table({
          "svg-offer-copy" => -> { svg_offer_copy!; nil },
          "svg-offer-skip" => -> { svg_offer_skip!; nil },
        } of String => Proc(Nil))
      end

      # After an attach (the browser's "+ add file" or a drop): opens the
      # offer when `path` is an SVG naming at least one picture on this
      # disk that is not already attached, or says in the footer that its
      # pictures were not found (1b-4). `svg` is the attachment just made.
      private def offer_svg_pictures!(svg : Burl::Attachment, path : String) : Nil
        return unless InlineImages.svg?(svg.filename)
        bytes = File.read(path).to_slice rescue return
        dir = File.dirname(File.expand_path(path))
        remember_svg_origin!(svg, dir)
        offer_svg_pictures!(svg, bytes, dir)
      end

      # The offer from an SVG's bytes and the folder its paths are read
      # against: at attach time, the file just attached; from the "+ copy"
      # row, the attachment as stored and the folder it came from.
      private def offer_svg_pictures!(svg : Burl::Attachment, bytes : Bytes, dir : String) : Nil
        refs = SvgRefs.of(bytes, dir) || return
        paths = refs.select(&.kind.path?)
        refused = refs.select(&.kind.refused?)
        return if paths.empty? && refused.empty?
        rows = svg_offer_rows_for(refs, dir)
        copies = rows.count(&.copy?)
        if copies.zero?
          # Nothing to copy: say why, refusals first (burl-ff's F1), since
          # a file that exists and is refused is the one a user would look
          # for. A picture already attached says nothing, as before.
          if !refused.empty?
            say_status!(Footer.svg_pictures_refused(svg.filename, refused.size))
          elsif !paths.any?(&.found?)
            say_status!(Footer.svg_pictures_not_found(svg.filename, paths.size))
          end
          return
        end
        @svg_offer_svg = svg
        @svg_offer_rows = rows
        # Frames 1b-1 and 1b-5 show no "+ copy" row under an SVG whose
        # offer is open: that row is the way back after a decline (1b-3).
        @svg_reoffers.reject! { |r| r.svg == svg }
        @svg_offer_inline = SvgRefs.inline_count(bytes)
        @svg_offer_return = @mode
        @svg_offer_scroll = 0
        invalidate_svg_reoffers!
        @svg_offer_dir = dir
        enter_svg_offer_mode!
      end

      # The rows, copyable first (1b-5's TO COPY), then the rest. Names
      # are given in that order, so the second of two different files
      # with one name is the one that takes `-2`.
      private def svg_offer_rows_for(refs : Array(SvgRefs::Ref), svg_dir : String) : Array(SvgOfferRow)
        existing = @attachments.dup
        taken = existing.map(&.filename)
        copy = [] of SvgOfferRow
        rest = [] of SvgOfferRow
        refs.each do |ref|
          if ref.kind.remote?
            rest << SvgOfferRow.new(ref, nil, "remote: not fetched")
            next
          end
          if ref.kind.refused?
            rest << SvgOfferRow.new(ref, nil, ref.reason || "not copied")
            next
          end
          path = ref.path
          size = ref.size
          unless path && size
            rest << SvgOfferRow.new(ref, nil, "not found: stays empty")
            next
          end
          if same = existing.find { |a| a.filename == File.basename(path) && same_bytes?(a, path) }
            rest << SvgOfferRow.new(ref, same.filename, "already attached, reused", reuse: true)
            next
          end
          name = SvgRefs.attachment_name(path) { |n| taken.includes?(n) }
          taken << name
          copy << SvgOfferRow.new(ref, name, svg_offer_note(ref, name, path, size, svg_dir))
        end
        copy + rest
      end

      private def svg_offer_note(ref : SvgRefs::Ref, name : String, path : String, size : Int64, svg_dir : String) : String
        text = Footer.human_size(size)
        linked = size > @settings.attachment_link_threshold_mb.to_i64 * 1024 * 1024
        if linked
          "#{text}, linked"
        elsif name != ref.shown
          "#{text}, as #{name}"
        elsif File.dirname(path) == (File.realpath(svg_dir) rescue svg_dir)
          "#{text}, in its folder"
        else
          text
        end
      end

      # Whether `attachment` already holds the bytes at `path` (1b-5's
      # "already attached, reused"). By size, then by the bytes: a stored
      # digest exists only for the chunked tier (`Attachments#content_hash`
      # answers nil for a `sqlar` row), which is where small pictures live.
      private def same_bytes?(attachment : Burl::Attachment, path : String) : Bool
        return false unless attachment.embedded?
        return false unless attachment.size == File.size(path)
        @attachment_store.open_bytes(attachment) == File.read(path).to_slice
      rescue
        false
      end

      # Copy (1b-2): each found picture attached to the same note, by
      # the existing link threshold, then the SVG's hrefs rewritten to
      # the names they were attached under (1b-6). A linked SVG, whose
      # bytes burl never writes, is left as it is and draws its pictures
      # by name (`#svg_picture_data`).
      #
      # **Every row is decided again at Copy time** (burl-ff's break pass,
      # F1 and F2). The store is re-read, so a name another writer took
      # while the offer was open is reused when it holds the same bytes
      # and stepped around when it does not, where it used to die on
      # `UNIQUE constraint failed: sqlar.name`. Each path is classified
      # again, and an embedded picture's bytes are sniffed as they are
      # read, so what is stored is what was judged. A row that still fails
      # says why on its own line, and the offer stays open over those.
      private def svg_offer_copy! : Nil
        return close_svg_offer! unless svg = @svg_offer_svg
        existing = @attachment_store.list(svg.note_id)
        taken = existing.map(&.filename)
        names = {} of String => String
        copied = 0
        failed = [] of SvgOfferRow
        @svg_offer_rows.each do |row|
          next unless row.name
          begin
            name, added = svg_offer_copy_row!(svg, row.ref, existing, taken)
            copied += 1 if added
            names[row.ref.href] = name unless row.ref.href == name
          rescue ex
            failed << SvgOfferRow.new(row.ref, nil, "not copied: #{svg_offer_reason(ex)}")
          end
        end
        rewrite_refused = nil
        unless names.empty?
          begin
            rewrite_svg_hrefs!(svg, names)
          rescue ex
            rewrite_refused = svg_offer_reason(ex)
          end
        end
        # The SVG may be rewritten at the size it had, in the same second.
        invalidate_svg_reoffers!
        @tail_autosaver.edited
        refresh_attachments
        reset_svgs!
        title = @notes.find(svg.note_id).try(&.title) || ""
        unless failed.empty?
          @svg_offer_rows = failed
          @svg_offer_scroll = 0
          say_status!(Footer.svg_pictures_some_failed(svg.filename, copied, failed.size))
          return
        end
        close_svg_offer!
        if reason = rewrite_refused
          say_status!(Footer.svg_names_not_rewritten(svg.filename, reason))
        else
          say_status!(Footer.attached_with_pictures(svg.filename, copied, title))
        end
      end

      # A row Copy refuses after all, with the reason its line prints.
      class SvgOfferRowRefused < Exception
      end

      # One row's Copy: the name it ends up under, and whether that was a
      # new attachment (false for the same bytes already attached).
      # `existing` and `taken` are this Copy's view of the store, and a
      # new name is added to `taken`.
      private def svg_offer_copy_row!(svg : Burl::Attachment, ref : SvgRefs::Ref,
                                      existing : Array(Burl::Attachment), taken : Array(String)) : {String, Bool}
        fresh = SvgRefs.classify(ref.href, @svg_offer_dir)
        raise SvgOfferRowRefused.new(fresh.reason || "not found") unless fresh.found?
        path = fresh.path.not_nil!
        if same = existing.find { |a| a.filename == File.basename(path) && same_bytes?(a, path) }
          return {same.filename, false}
        end
        name = SvgRefs.attachment_name(path) { |n| taken.includes?(n) }
        threshold = @settings.attachment_link_threshold_mb
        if File.size(path) > threshold.to_i64 * 1024 * 1024
          # Linked: burl records the path and never reads the file, so
          # there are no bytes to sniff here; classify sniffed its head.
          @attachment_store.add_file(svg.note_id, path, link_threshold_mb: threshold, filename: name)
        else
          bytes = File.open(path, &.getb_to_end)
          unless SvgRefs.picture?(bytes[0, {bytes.size, SvgRefs::SNIFF_BYTES}.min])
            raise SvgOfferRowRefused.new("not a picture")
          end
          @attachment_store.add(svg.note_id, name, bytes)
        end
        taken << name
        {name, true}
      end

      private def svg_offer_reason(ex : Exception) : String
        ex.message.try(&.split('\n').last) || ex.class.name
      end

      # burl-ff's F4: the SVG's new bytes go in by `Attachments#replace`,
      # one write, where they used to be a remove and then an add in two
      # windows -- and a refusal between the two lost the SVG.
      private def rewrite_svg_hrefs!(svg : Burl::Attachment, names : Hash(String, String)) : Nil
        return unless svg.embedded?
        before = @attachment_store.open_bytes(svg)
        after = SvgRefs.rewrite(before, names)
        return if after == before
        @attachment_store.replace(svg, after)
      end

      # Attach SVG only (1b-3): the SVG stays as it is, and the footer
      # says what was not copied.
      private def svg_offer_skip! : Nil
        return close_svg_offer! unless svg = @svg_offer_svg
        count = @svg_offer_rows.count(&.copy?)
        close_svg_offer!
        # The decline is what puts the "+ copy" row up (1b-3).
        invalidate_svg_reoffers!
        refresh_svg_reoffers!
        say_status!(Footer.svg_pictures_not_copied(svg.filename, count))
      end

      private def close_svg_offer! : Nil
        @svg_offer_svg = nil
        @svg_offer_rows = [] of SvgOfferRow
        leave_svg_offer_mode!(@svg_offer_return)
      end

      # --- the way back: "+ copy its N pictures" (1b-3) ---------------------

      # An SVG of this note with pictures still to copy: which attachment,
      # how many, and the folder it came from.
      record SvgReoffer, svg : Burl::Attachment, count : Int32, dir : String

      @svg_reoffers = [] of SvgReoffer

      getter svg_reoffers : Array(SvgReoffer)

      # How many times an SVG's references were read for the "+ copy"
      # row (`SvgRefs.of` in `#refresh_svg_reoffers!`), for the manifest:
      # burl-ff's finding A, that this ran every frame, is a count.
      getter svg_reoffer_scans = 0

      private def remember_svg_origin!(svg : Burl::Attachment, dir : String) : Nil
        return unless db_on_disk?
        @settings.svg_origins[Settings.svg_origin_key(@db.path, svg.note_id, svg.filename)] = dir
        @settings.save
      end

      # Each SVG whose origin this machine remembers, and that names found
      # pictures this note does not hold.
      #
      # **Asked every frame, worked out only when something it depends on
      # moved** (burl-ff's finding A on 4c991163). `#refresh_attachments`
      # calls this every frame, and every call used to read each SVG again
      # -- a full `SvgRefs.of` scan, a stat and a sniff per reference --
      # so one SVG that took 3 s to read froze its note at 3 s a frame,
      # for good. The rows now depend on `#svg_reoffer_key`: the note,
      # what it holds, the origins remembered for it, whether an offer is
      # open, and `@svg_reoffer_generation`, which the app's own Copy,
      # decline and attach and another writer's change all move. Between
      # those the rows stand, so a folder that moves on disk is noticed at
      # the next of them -- opening the note again is one -- and never
      # mid-frame.
      @svg_reoffer_key : String? = nil
      @svg_reoffer_generation = 0

      # Works the rows out again at the next frame, whatever else moved.
      # `Attachment` carries no content hash, so a same-name, same-size
      # replace inside one second would leave the key as it was: the
      # writes that can do that bump this instead.
      def invalidate_svg_reoffers! : Nil
        @svg_reoffer_generation += 1
      end

      private def svg_reoffer_key : String
        offer = @mode == Mode::SvgOffer ? @svg_offer_svg.try(&.filename) : nil
        String.build do |key|
          key << @svg_reoffer_generation << '|' << @body_note_id << '|' << (db_on_disk? ? @db.path : "") << '|' << offer
          @attachments.each do |a|
            key << '|' << a.kind << ':' << a.filename << ':' << a.size << ':' << a.created_at << ':' << a.file_id
            if InlineImages.svg?(a.filename) && db_on_disk?
              key << ':' << @settings.svg_origins[Settings.svg_origin_key(@db.path, a.note_id, a.filename)]?
            end
          end
        end
      end

      def refresh_svg_reoffers! : Nil
        key = svg_reoffer_key
        return if key == @svg_reoffer_key
        @svg_reoffer_key = key
        @svg_reoffers = [] of SvgReoffer
        return unless db_on_disk?
        @attachments.each do |svg|
          next unless InlineImages.svg?(svg.filename)
          # Only while the offer really is open (burl-ff's F3): a stale
          # @svg_offer_svg must never hide its SVG's row for good.
          next if @mode == Mode::SvgOffer && svg == @svg_offer_svg
          next unless dir = @settings.svg_origins[Settings.svg_origin_key(@db.path, svg.note_id, svg.filename)]?
          count = svg_reoffer_count(svg, dir)
          @svg_reoffers << SvgReoffer.new(svg, count, dir) if count > 0
        end
      end

      # How many pictures `svg`'s row would offer. This runs in a frame and
      # not in an action, so an SVG whose pictures cannot be looked for is
      # logged and gets no row. Errors the frame loop answers, and those
      # that end burl from an action, go on as they are.
      private def svg_reoffer_count(svg : Burl::Attachment, dir : String) : Int32
        return 0 unless bytes = attachment_image_bytes(svg)
        @svg_reoffer_scans += 1
        return 0 unless refs = SvgRefs.of(bytes, dir)
        svg_offer_rows_for(refs, dir).count(&.copy?)
      rescue ex
        raise ex if ex.is_a?(SQLite3::Exception) || loop_refusal?(ex) || fatal_in_action?(ex)
        begin
          @action_failure_io.puts "burl: could not look for the pictures #{svg.filename.inspect} names: #{ex.class}: #{ex.message.inspect}"
        rescue IO::Error
        end
        0
      end

      # The row's text, as frame 1b-3 draws it: it sits straight under its
      # SVG, so "its" is that SVG (Paul's approval of 2026-10-14).
      def svg_reoffer_label(reoffer : SvgReoffer) : String
        "+ copy its #{reoffer.count == 1 ? "1 picture" : "#{reoffer.count} pictures"}"
      end

      # The row's click: the offer again, from the SVG as stored.
      def reopen_svg_offer!(index : Int32) : Nil
        return unless reoffer = @svg_reoffers[index]?
        return unless bytes = attachment_image_bytes(reoffer.svg)
        offer_svg_pictures!(reoffer.svg, bytes, reoffer.dir)
      end

      # --- the panel ------------------------------------------------------

      SVG_OFFER_HINT = "Enter copies; Esc keeps the SVG without them"

      # The lines the list draws, top to bottom: a summary, then rows. A
      # plain offer (only pictures to copy and pictures not found) is
      # 1b-1's single list; anything else is 1b-5's two sections.
      private def svg_offer_lines : Array({String, String, Symbol})
        lines = [] of {String, String, Symbol}
        svg_name = @svg_offer_svg.try(&.filename) || ""
        plain = @svg_offer_rows.all? { |r| r.copy? || !r.ref.found? } &&
                @svg_offer_rows.none? { |r| r.ref.kind.remote? || r.ref.kind.refused? } && @svg_offer_inline.zero?
        if plain
          lines << {"#{svg_name} names #{@svg_offer_rows.size} pictures by path:", "", :summary}
          lines << {"", "", :blank}
          @svg_offer_rows.each { |r| lines << {r.ref.shown, r.note, r.copy? ? :row : :muted} }
          lines << {"", "", :blank}
          lines << {"Copied pictures become attachments of this note, and", "", :summary}
          lines << {"burl's copy of #{svg_name} names them.", "", :summary}
          lines << {"The file on disk is not changed.", "", :summary}
        else
          svg_offer_wrap(svg_offer_summary(svg_name)).each { |line| lines << {line, "", :summary} }
          lines << {"", "", :blank}
          lines << {"TO COPY", "", :section}
          @svg_offer_rows.select(&.copy?).each { |r| lines << {r.ref.shown, r.note, :row} }
          lines << {"", "", :blank}
          lines << {"NOTHING TO DO", "", :section}
          @svg_offer_rows.reject(&.copy?).each { |r| lines << {r.ref.shown, r.note, :muted} }
        end
        lines
      end

      # A summary line broken at words to the list's width, as frame 1b-5
      # draws its two-line summary.
      private def svg_offer_wrap(text : String) : Array(String)
        _, _, w, _ = file_browser_bounds
        width = w - 4 * FILE_BROWSER_PAD
        lines = [] of String
        current = ""
        text.split(' ').each do |word|
          trial = current.empty? ? word : "#{current} #{word}"
          if current.empty? || measure_text(trial, MENU_FONT_SIZE) <= width
            current = trial
          else
            lines << current
            current = word
          end
        end
        lines << current unless current.empty?
        lines
      end

      private def svg_offer_summary(svg_name : String) : String
        total = @svg_offer_rows.size + @svg_offer_inline
        parts = ["#{@svg_offer_rows.count(&.copy?)} to copy"]
        reused = @svg_offer_rows.count(&.reuse)
        missing = @svg_offer_rows.count { |r| r.ref.kind.path? && !r.ref.found? }
        remote = @svg_offer_rows.count(&.ref.kind.remote?)
        refused = @svg_offer_rows.count(&.ref.kind.refused?)
        parts << "#{reused} already attached" if reused > 0
        parts << "#{missing} not found" if missing > 0
        parts << "#{remote} remote" if remote > 0
        parts << "#{refused} rejected" if refused > 0
        parts << "#{@svg_offer_inline} drawn inside the SVG" if @svg_offer_inline > 0
        "#{svg_name} names #{total} pictures: #{parts.join(", ")}."
      end

      def svg_offer_bounds : Tuple(Int32, Int32, Int32, Int32)
        bx, _, w, bh = file_browser_bounds
        list_h = svg_offer_lines.size * ROW_HEIGHT
        want = FILE_BROWSER_TITLE_H + 2 * FILE_BROWSER_PAD + list_h +
               FILE_BROWSER_HINT_H + FILE_BROWSER_BUTTON_H + FILE_BROWSER_PAD
        h = {want, bh}.max
        h = {h, content_h - 2 * FILE_BROWSER_MARGIN}.min
        {bx, (content_h - h) // 2, w, h}
      end

      private def svg_offer_list_rect : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, h = svg_offer_bounds
        top = y + FILE_BROWSER_TITLE_H + FILE_BROWSER_PAD
        bottom = y + h - FILE_BROWSER_PAD - FILE_BROWSER_BUTTON_H - FILE_BROWSER_HINT_H
        {x + FILE_BROWSER_PAD, top, w - 2 * FILE_BROWSER_PAD, {bottom - top, 0}.max}
      end

      private def svg_offer_button_bounds(index : Int32) : Raylib::Rectangle
        x, y, w, h = svg_offer_bounds
        inner = w - 2 * FILE_BROWSER_PAD
        bw = (inner - FILE_BROWSER_BUTTON_GAP) // 2
        Raylib::Rectangle.new(
          x: (x + FILE_BROWSER_PAD + index * (bw + FILE_BROWSER_BUTTON_GAP)).to_f32,
          y: (y + h - FILE_BROWSER_PAD - FILE_BROWSER_BUTTON_H).to_f32,
          width: bw.to_f32, height: FILE_BROWSER_BUTTON_H.to_f32)
      end

      private def update_svg_offer : Nil
        return if dispatch_keys(Keys::Chain::SvgOfferCommit) { |row| fire!(row); true }
        wheel = Raylib.get_mouse_wheel_move
        return if wheel.zero?
        _, _, _, list_h = svg_offer_list_rect
        overflow = {svg_offer_lines.size - list_h // ROW_HEIGHT, 0}.max
        @svg_offer_scroll = (@svg_offer_scroll - wheel.round.to_i).clamp(0, overflow)
      end

      private def draw_svg_offer : Nil
        x, y, w, h = svg_offer_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, file_browser_border_color)
        record_thin_outline("panel.svg_offer.border", x, y, w, h)
        svg_name = @svg_offer_svg.try(&.filename) || ""
        draw_text("Copy #{svg_name}'s pictures in?", x + FILE_BROWSER_PAD,
          y + (FILE_BROWSER_TITLE_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, Chrome.ink)
        draw_hrule(x + 1, y + FILE_BROWSER_TITLE_H, w - 2, file_browser_border_color)

        lx, ly, lw, lh = svg_offer_list_rect
        note_x = lx + lw * 48 // 100
        visible = lh // ROW_HEIGHT
        svg_offer_lines.skip(@svg_offer_scroll).first(visible).each_with_index do |(left, right, kind), index|
          row_y = ly + index * ROW_HEIGHT
          case kind
          when :summary
            draw_text(Footer.truncate(left, lw) { |s| measure_text(s, MENU_FONT_SIZE) }, lx + FILE_BROWSER_PAD, row_y + 3,
              MENU_FONT_SIZE, file_browser_label_color)
          when :section
            draw_text(left, lx + FILE_BROWSER_PAD, row_y + 4, MENU_FONT_SIZE, Palette.muted)
          when :row, :muted
            ink = kind == :row ? Chrome.ink : Palette.muted
            name = Footer.truncate(left, note_x - lx - 2 * FILE_BROWSER_PAD) { |s| measure_text(s, @settings.font_size) }
            draw_text(name, lx + FILE_BROWSER_PAD, row_y, @settings.font_size, ink)
            note = Footer.truncate(right, lx + lw - note_x) { |s| measure_text(s, MENU_FONT_SIZE) }
            draw_text(note, note_x, row_y + 3, MENU_FONT_SIZE, Palette.muted)
          end
        end

        hint_y = y + h - FILE_BROWSER_PAD - FILE_BROWSER_BUTTON_H - FILE_BROWSER_HINT_H
        draw_text(SVG_OFFER_HINT, x + FILE_BROWSER_PAD, hint_y + 4, MENU_FONT_SIZE, file_browser_label_color)

        copies = @svg_offer_rows.count(&.copy?)
        copy_clicked = Raygui.button(svg_offer_button_bounds(0), Footer.copy_pictures_label(copies)) != 0
        skip_clicked = Raygui.button(svg_offer_button_bounds(1), "Attach SVG only") != 0
        if skip_clicked
          @actions["svg-offer-skip"].call
        elsif copy_clicked
          @actions["svg-offer-copy"].call
        end
      end
    end
  end
end
