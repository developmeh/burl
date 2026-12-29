require "./app"

module Burl
  module UI
    class App
      # A row's tags, right to left from `right`; returns their words and
      # where the space left of them ends.
      private def draw_disc_tags(tags : Array(Tuple(String, Raylib::Color, Raylib::Color)),
                                 right : Int32, y : Int32, dim : Bool) : {Array(String), Int32}
        drawn = tags.map do |label, fg, bg_tag|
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
        {drawn, right}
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

      # Step one's answer, which is the whole reason `/roots` is asked
      # before a byte moves: what a merge would use, and who the host
      # turned out to be.
      private def draw_pull_related(left : Int32, row : Int32, text_w : Int32) : Int32
        draw_text("#{@pull_shared} shared root(s)", left, row, MENU_FONT_SIZE, Palette.text)
        row += PULL_LINE_H
        if base = @pull_base
          draw_text("a merge would use #{base[0, 12]}", left, row,
            MENU_FONT_SIZE, Palette.text)
          row += PULL_LINE_H
        end
        # Both of the lines below **wrap**, and both were found
        # overflowing by driving the real binary rather than by the
        # golden -- which photographs the empty first stage at 1000x700
        # and can show neither. A `SHA256:` fingerprint is 43 characters
        # after its prefix and an absolute path is unbounded; at the
        # render suite's 800x450 both ran off the panel's right edge and
        # over the CONTEXT column.
        if fingerprint = @pull_fingerprint
          row = draw_pull_host(fingerprint, left, row, text_w)
        end
        row += PULL_LINE_H // 2
        # Where the bytes are going, before the button rather than after
        # (#433's ask, restated for this surface).
        #
        # Relative to the notebook, not absolute: the directory is the
        # one this database already lives in, so the interesting half is
        # `.pulls/<host>.burl` and the rest is the path the person is
        # already standing in -- the same argument `Footer.file_details`
        # makes for showing a basename.
        if destination = @pull_destination
          row = draw_pull_wrapped("into #{pull_relative(destination)}",
            left, row, text_w)
        end
        row
      end

      private def draw_pull_fetching(left : Int32, row : Int32, text_w : Int32) : Int32
        have = @pull_bytes
        total = @pull_total
        line = if @pull_rebuilding
                 "#{Footer.human_size(have)} received; rebuilding the copy here"
               elsif total
                 "#{Footer.human_size(have)} of #{Footer.human_size(total)}"
               else
                 Footer.human_size(have)
               end
        draw_text(line, left, row, MENU_FONT_SIZE, Palette.text)
        row += PULL_LINE_H
        if destination = @pull_destination
          draw_text("into #{File.basename(destination)}", left, row,
            MENU_FONT_SIZE, Palette.muted)
          row += PULL_LINE_H
        end
        row
      end

      # The panel's lower half: the address and code to reach, whatever
      # the last attempt learned, and any refusal.
      private def draw_pull_section(left : Int32, row : Int32, text_w : Int32) : Int32
        # **The fields are drawn in every stage**, which is the fix for
        # "i cannot change the pull host if it errors" (Paul).
        #
        # A failed fetch used to put the stage back to `"related"` and
        # leave the error beside it -- and `related` drew no fields at
        # all, while `#update_serve` accepted keys only in `"ask"`. So a
        # person holding "connection refused" about a mistyped address
        # could neither see nor edit the address. The property this now
        # satisfies is stronger than a Back button: **an error must never
        # leave somebody somewhere they cannot correct the thing the
        # error is about**, and every one of these errors -- wrong
        # address, wrong code, host gone away -- is corrected by typing
        # in a field.
        row = draw_pull_ask(left, row, text_w)
        row = case @pull_stage
              when "fetching" then draw_pull_fetching(left, row, text_w)
              when "related"  then draw_pull_related(left, row, text_w)
              when "second"   then draw_get_second(left, row, text_w)
              else                 row
              end
        if message = @pull_error
          Footer.wrap(message, text_w, PULL_REFUSAL_MAX_LINES) { |s|
            measure_text(s, MENU_FONT_SIZE)
          }.each do |chunk|
            draw_text(chunk, left, row, MENU_FONT_SIZE, PULL_ERROR)
            row += PULL_LINE_H
          end
        end
        row = draw_pull_stop(left, row, text_w)
        # Send's lines in the same place, under the fields they read. A
        # check of either gesture clears the other's, so the two never
        # stack (`app_send.cr`).
        draw_send_section(left, row, text_w)
      end

      # The `burl-backend` that builds a served fork in a child process
      # (plan 1507, BUG syncfreeze): a fork build is seconds with no yield
      # in it, and built here it held one frame for 17.3 s. `BURL_BACKEND`
      # when it is set, and then only that: one that is not executable (say
      # `none`) is nil, so a run can ask for the build in this process.
      # Otherwise one beside this executable, then PATH. None found is nil,
      # and the host builds in this process as before.
      def fork_exe : String?
        if named = ENV["BURL_BACKEND"]?.presence
          return File.executable?(named) ? named : nil
        end
        beside = Process.executable_path.try { |exe| File.join(File.dirname(exe), "burl-backend") }
        return beside if beside && File.executable?(beside)
        Process.find_executable("burl-backend")
      end

      # The host `#start_serving!` runs, built apart so a spec can build
      # the same one without binding `DEFAULT_PORT`. Pairing and signed
      # requests (plan 411, SLICE ID1-PAIR): this file's root, read again
      # per request, and home's Stop list.
      #
      # `forks_enabled` (plan 1507, FIX F3, desk test 1639): a phone adds a
      # notebook by listing titles (`/titles`) and pulling a fork of one
      # note (`/fork`). Both were refused here, so a phone could add a
      # notebook only from `burl-backend serve --forks`. It is on whenever
      # the panel serves, with no box of its own, because neither route
      # admits anyone the gate does not: a caller holding the code or a
      # linked key can already fetch the whole file at `/burl`, so the
      # titles show it nothing new. What a fork leaves at home is a fork
      # record, pinned until that phone's next pull retires it
      # (`burl-backend forks` lists them).
      def serve_host_for(gate : Burl::Serve::Gate, host_key : Burl::Serve::HostKey) : Burl::Serve::Host
        Burl::Serve::Host.new(@db, gate, host_key: host_key,
          receive_enabled: @serve_receive,
          forks_enabled: true,
          home_root: -> { link_home },
          stopped: ->(fingerprint : String) { serve_stopped_list.stopped?(fingerprint, stop_notebook) },
          fork_exe: fork_exe)
      end
    end
  end
end
