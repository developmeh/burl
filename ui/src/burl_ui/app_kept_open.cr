require "./app"
require "./recovered"

module Burl
  module UI
    # **The next open of a notebook offers the text kept when a save
    # failed** (plan SAVEKEEPS slice 4; Paul, REVIEW 2026-12-24, A).
    #
    # The file zone says whose text it is, with "Open it" and "Not now".
    # "Open it" makes a note holding the whole kept file beside the note it
    # came from, shows it, and then removes the file; the original is never
    # written. When that note is gone, archived or in Deleted, the new one
    # goes at the end of the top level. "Not now" writes nothing and asks
    # again at the next open.
    #
    # What is offered is a kept file with a `.ask` file beside it
    # (`Recovered.ask!`). It is written with the copy and removed once the
    # same window saves the text.
    @[Part("window")]
    class App
      # The copies to offer, oldest first; nil until first asked for.
      @kept_offers : Array(Recovered::Ask)? = nil

      # The copies this window marked in the failure now going on.
      @kept_asked = [] of String

      KEPT_OFFER_TAIL = "  #{Footer::KEPT_OPEN_LINK}  #{Footer::KEPT_NOT_NOW_LINK}"

      @footer_open_rect : RaylibCompose::Rect? = nil
      @footer_not_now_rect : RaylibCompose::Rect? = nil

      # Read once per notebook, and before this window marks a copy of its
      # own (`#keep_away_edits!`), so it never offers what it holds itself.
      private def kept_offers : Array(Recovered::Ask)
        @kept_offers ||= @db.in_memory? ? [] of Recovered::Ask : Recovered.asks(@db.path)
      end

      # Another notebook (`#reset_to!`).
      private def forget_kept_offers! : Nil
        @kept_offers = nil
        @kept_asked.clear
      end

      # The copy at *path* holds text no save has landed.
      private def ask_about_kept!(path : String) : Nil
        id = @mode.rename? ? @tree.selected_row.try(&.item.id) : @body_note_id
        note = begin
          id.try { |held| @notes.find(held) }
        rescue SQLite3::Exception | Burl::Merkle::Error
          nil
        end
        return unless note
        @kept_asked << path if Recovered.ask!(path, @db.path, note.stable_id, note.title)
      end

      # A save landed (`#save_landed!`): what was marked is in the notebook.
      private def settle_kept_asks! : Nil
        @kept_asked.each { |path| Recovered.unask!(path) }
        @kept_asked.clear
      end

      # The offer to show now, or nil. Not while the window cannot write.
      private def kept_offer : Recovered::Ask?
        return nil if @save_failure || replaced_on_disk? || held_read_only? || read_only? ||
                      notebook_away? || @db.damaged
        kept_offers.first?
      end

      private def kept_offer_text : String?
        offer = kept_offer || return nil
        "#{Footer.kept_offer(offer.title)}#{KEPT_OFFER_TAIL}"
      end

      # `FooterSurface::Host`: the part of the file zone that is never cut,
      # while the zone shows the offer.
      def footer_file_tail : String?
        offered = kept_offer_text || return nil
        footer_file_details == offered ? KEPT_OFFER_TAIL : nil
      end

      def footer_offer_drawn(open : RaylibCompose::Rect?, not_now : RaylibCompose::Rect?) : Nil
        @footer_open_rect = open
        @footer_not_now_rect = not_now
      end

      private def in_footer_link?(rect : RaylibCompose::Rect?, px : Int32, py : Int32) : Bool
        return false unless rect
        px >= rect.x && px < rect.x + rect.w && py >= rect.y && py < rect.y + rect.h
      end

      # The `kept-copy:<text>` script step, at a fixed time for a golden.
      def script_kept_copy!(text : String) : Nil
        id = @body_note_id || return
        note = @notes.find(id) || return
        at = Time.local(2026, 12, 24, 22, 10)
        entry = Recovered::Entry.new(%(The text of "#{note.title}"), text)
        # A fixed path for the text it names, so a golden is the same each run.
        path = Recovered.write!("/notes/scenario.burl", [entry], at, why: Recovered::Why::Failed) || return
        Recovered.ask!(path, @db.path, note.stable_id, note.title, at)
        @kept_offers = nil
      end

      # "Not now": nothing is written, and the next open asks again.
      def kept_not_now! : Nil
        return unless offer = kept_offer
        kept_offers.delete(offer)
        async_changed!
      end

      # "Open it". The copy goes only once the note is saved.
      def kept_open! : Nil
        return unless offer = kept_offer
        made = make_kept_note(offer)
        unless made
          say_refusal!(Footer.kept_not_opened(Recovered.dir_for_footer))
          return
        end
        Recovered.remove!(offer.copy)
        kept_offers.delete(offer)
        reload_from_disk!
        navigate_to!(made.id)
        async_changed!
      end

      # The new note, saved, or nil when it could not be made and saved.
      private def make_kept_note(offer : Recovered::Ask) : Burl::Note?
        flush_body! if @body_autosaver.dirty?
        raise_armed_save_fault!
        text = File.read(offer.copy)
        original = offer.note.try { |sid| @notes.resolve_stable_id(sid) }.try { |id| @notes.find(id) }
        original = nil if original && (original.archived? || original.deleted?)
        parent = original.try(&.parent_id)
        key = original.try do |from|
          siblings = @notes.children(parent)
          after = siblings.index { |note| note.id == from.id }.try { |at| siblings[at + 1]? }
          @notes.sort_key_between(from.sort_key, after.try(&.sort_key), under: parent)
        end
        title = "#{offer.title} - kept #{offer.at.to_local.to_s("%-d %b %H:%M")}"
        made = @notes.create(parent, title, body: text, sort_key: key)
        @db.save
        made
      rescue ex
        raise ex if @notebook_swap_unfinished
        STDERR.puts "burl: could not make a note of the kept text: #{ex.message}"
        nil
      end
    end
  end
end
