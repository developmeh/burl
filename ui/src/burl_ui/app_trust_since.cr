require "./app"
require "./footer_sync"
require "./trust_since_reads"
require "burl-backend/burl/identity_trust_seen"

module Burl
  module UI
    # A trust level that changed since Identity was last opened (REVIEW
    # 3080): what the window knows of it, and when it reads.
    #
    # - Nothing is asked when identity rows land. The bell's refresh asks
    #   the notebook for a stamp of its identity rows, and the levels are
    #   read again only when that stamp is not the one last read at: once
    #   when the notebook is opened, and once after rows landed.
    # - The read is off the frame, one at a time, on a handle of its own.
    #   It compares what stands with the levels kept in burl's state
    #   folder (`Burl::Identity::TrustSeen`), and the first time keeps what
    #   stands.
    # - With no key for the notebook on this computer nothing is read and
    #   nothing is kept.
    # - The footer says what a read found once, and again when a later
    #   read finds something else or the notebook is opened again.
    @[Part("identity")]
    class App
      TRUST_SINCE_JOB = "trust-since"

      # What the last read found. Nil before the first.
      @trust_since : Array(Burl::Identity::TrustChanges::Change)? = nil
      # The identity rows' stamp the last read was asked at.
      @trust_since_stamp : String? = nil
      # Counts each time what is kept as seen was written here, so a read
      # that was out meanwhile is asked for again.
      @trust_since_turn = 0_i64
      # What Identity marks as changed, in this opening of it.
      @trust_look = [] of Burl::Identity::TrustChanges::Change
      # The key the look read as, and for each change not yet kept as seen
      # the value the look read, nil for no level.
      @trust_look_home : String? = nil
      @trust_look_values = {} of String => Burl::Identity::TrustChanges::Kept?
      # Identity was opened and the frame has not yet seen it closed.
      @trust_look_open = false
      # The look could not be written in this opening.
      @trust_look_failed = false
      # What the footer last said in this opening of the notebook.
      @trust_since_said : Array(Burl::Identity::TrustChanges::Change)? = nil

      def trust_since : Array(Burl::Identity::TrustChanges::Change)
        @trust_since || [] of Burl::Identity::TrustChanges::Change
      end

      # Another notebook is open: what was read is not this one's.
      private def drop_trust_since! : Nil
        @trust_since = nil
        @trust_since_stamp = nil
        @trust_since_said = nil
        @trust_since_turn += 1
        trust_look_forget!
      end

      # Starts a read unless the identity rows are as the last read saw
      # them or a read is out; that one's landing asks again. A notebook
      # in memory has no file to open a second handle on and is read here.
      private def trust_since_ask! : Nil
        return unless TrustSinceReads.on?
        stamp = Burl::Identity::TrustSeen.stamp(@db.db)
        return if stamp == @trust_since_stamp
        return if @jobs.busy?(TRUST_SINCE_JOB)
        db, turn = @db, @trust_since_turn
        path = db.path
        home = Burl::Import.home_key(path)
        # No key for this notebook: nothing to read the levels as.
        return trust_since_landed!(db, stamp, turn, [] of Burl::Identity::TrustChanges::Change) unless home
        store = Burl::Identity::TrustSeen.new(db.notebook_id, path)
        if db.in_memory?
          read = App.trust_since_guarded { db.db.using_connection { |conn| store.changes(conn, home) } }
          return trust_since_landed!(db, stamp, turn, read)
        end
        @jobs.submit(TRUST_SINCE_JOB) do
          read = App.trust_since_job(path, store, home)
          -> { trust_since_landed!(db, stamp, turn, read) }
        end
      rescue ex
        STDERR.puts "burl: whose trust changed could not be asked for: #{ex.class}"
      end

      # The work, off the frame, on a read-only handle of its own. A class
      # method, so it cannot reach an `App` ivar by accident. Nil when the
      # read failed, which is said once in the log.
      def self.trust_since_job(path : String, store : Burl::Identity::TrustSeen,
                               home : String?) : Array(Burl::Identity::TrustChanges::Change)?
        trust_since_guarded do
          reader = Burl::Database.open_reader(path)
          begin
            reader.db.using_connection { |conn| store.changes(conn, home) }
          ensure
            reader.close
          end
        end
      end

      def self.trust_since_guarded(&) : Array(Burl::Identity::TrustChanges::Change)?
        yield
      rescue ex
        STDERR.puts "burl: whose trust changed could not be read: #{ex.class}"
        nil
      end

      # On the frame. An answer for a notebook that is no longer the open
      # one is dropped. A read that failed keeps what the last one found
      # and leaves the stamp unset, so the next refresh of the bell asks
      # again; the landing itself does not. The rows may have moved while
      # a read was out, so a read that worked asks again. Nothing is said
      # while Identity is open: it says what is left when it closes.
      private def trust_since_landed!(db : Burl::Database, stamp : String, turn : Int64,
                                      read : Array(Burl::Identity::TrustChanges::Change)?) : Nil
        return unless db.same?(@db)
        # What is kept was written while the read was out: read again.
        return trust_since_ask! unless turn == @trust_since_turn
        return unless read
        @trust_since_stamp = stamp
        @trust_since = read
        if !read.empty? && read != @trust_since_said && @mode != Mode::Identity
          @trust_since_said = read
          fit = ->(room : Int32, measure : Proc(String, Int32)) { Footer.trust_since_fitted(read, room) { |text| measure.call(text) } }
          say_status_fitted!(Footer.trust_since(read), fit)
        end
        trust_since_ask!
      end

      private def trust_seen_store : Burl::Identity::TrustSeen
        Burl::Identity::TrustSeen.new(@db.notebook_id, @db.path)
      end

      # Identity is opened, which is the look: what differs from the levels
      # last seen is marked in this opening of it. Nothing is kept here but
      # the first time, when what stands is: a change is kept as seen only
      # after a frame drew it (`#trust_look_drawn!`). Nothing is marked
      # with no key for the notebook, or when the rows moved under the read.
      private def trust_look! : Nil
        trust_look_forget!
        @trust_look_open = true
        return unless TrustSinceReads.on?
        home = link_home.try(&.fingerprint) || return
        changes, standing = trust_look_read(home) { } || return
        return trust_look_keep!(home, standing) if changes.empty?
        @trust_look = changes
        @trust_look_home = home
        changes.each { |change| @trust_look_values[change.subject] = standing.find { |kept| kept.subject == change.subject } }
      rescue ex
        STDERR.puts "burl: whose trust changed could not be read for Identity: #{ex.class}"
      end

      private def trust_look_forget! : Nil
        @trust_look = [] of Burl::Identity::TrustChanges::Change
        @trust_look_home = nil
        @trust_look_values = {} of String => Burl::Identity::TrustChanges::Kept?
        @trust_look_failed = false
      end

      # What differs from the levels last seen, and what stands, from one
      # state of the identity rows: nil when they moved between the two
      # stamps. The block runs between the read and the second stamp.
      private def trust_look_read(home : String, &) : {Array(Burl::Identity::TrustChanges::Change), Array(Burl::Identity::TrustChanges::Kept)}?
        before = Burl::Identity::TrustSeen.stamp(@db.db)
        kept = trust_seen_store.read(home)
        read = @db.db.using_connection do |conn|
          changes = kept ? Burl::Identity::TrustChanges.since(conn, home, kept) : [] of Burl::Identity::TrustChanges::Change
          {changes, Burl::Identity::TrustChanges.standing(conn, home)}
        end
        yield
        Burl::Identity::TrustSeen.stamp(@db.db) == before ? read : nil
      end

      # Keeps `standing` whole as seen: the look found nothing changed, or
      # nothing was kept yet.
      private def trust_look_keep!(home : String, standing : Array(Burl::Identity::TrustChanges::Kept)) : Nil
        return unless trust_seen_store.saw!(home, standing)
        @trust_since = [] of Burl::Identity::TrustChanges::Change
        @trust_since_said = nil
        @trust_since_stamp = nil
        @trust_since_turn += 1
      end

      # A frame of Identity drew the mark or the line of each of `subjects`:
      # those are kept as seen, each at the value the look read, and every
      # other entry stays as it was. So a change the box had no room for is
      # said again, and marked at the next opening. When the file cannot be
      # written nothing is seen, and it is not tried again in this opening.
      private def trust_look_drawn!(subjects : Array(String)) : Nil
        home = @trust_look_home || return
        return if @trust_look_failed
        given = {} of String => Burl::Identity::TrustChanges::Kept?
        subjects.each { |subject| given[subject] = @trust_look_values[subject] if @trust_look_values.has_key?(subject) }
        return if given.empty?
        unless trust_seen_store.saw_some!(home, given)
          @trust_look_failed = true
          return
        end
        given.each_key { |subject| @trust_look_values.delete(subject) }
        @trust_since = trust_since.reject { |change| given.has_key?(change.subject) }
        @trust_since_stamp = nil
        @trust_since_turn += 1
      end

      # Each frame: when Identity is no longer open, what it did not draw,
      # and what landed while it was open, is asked for again, and the
      # footer says it.
      def trust_look_tick! : Nil
        return if !@trust_look_open || @mode == Mode::Identity
        @trust_look_open = false
        trust_look_forget!
        @trust_since_said = nil
        @trust_since_stamp = nil
        trust_since_ask!
      end

      # A level this window just signed for `subject` is seen: that one
      # key's entry is kept as it stands now, every other as it was, and
      # the look no longer holds an older value or a mark for it.
      private def trust_saw_one!(subject : String) : Nil
        return unless TrustSinceReads.on?
        home = link_home.try(&.fingerprint) || return
        @trust_look_values.delete(subject)
        @trust_look.reject! { |change| change.subject == subject }
        now = @db.db.using_connection { |conn| Burl::Identity::TrustChanges.standing_of(conn, home, subject) }
        trust_seen_store.saw_one!(home, subject, now)
        @trust_since_turn += 1
      rescue ex
        STDERR.puts "burl: a level changed in Identity could not be kept as seen: #{ex.class}"
      end

      # The changes of `subjects` were kept as seen somewhere else than
      # Identity: they leave what is still to say, and the next ask reads
      # the kept levels again.
      private def trust_since_seen!(subjects : Enumerable(String)) : Nil
        @trust_since = trust_since.reject { |change| subjects.includes?(change.subject) }
        @trust_since_stamp = nil
        @trust_since_turn += 1
      end

      # The script step `trust-seen`: the levels that stand are what was
      # last seen in Identity, so a scenario can change one after it.
      private def script_trust_seen! : Nil
        home = link_home.try(&.fingerprint) || raise "trust-seen: no key for this notebook"
        standing = @db.db.using_connection { |conn| Burl::Identity::TrustChanges.standing(conn, home) }
        trust_look_keep!(home, standing)
      end

      # `changed: new.` or `changed: was trusted.` for a row of Other
      # people whose level is not as it was last seen; nil for any other.
      def people_row_mark(person : Burl::Identity::Trust::Person) : String?
        change = @trust_look.find { |each| each.subject == person.fingerprint } || return nil
        (was = change.before) ? "changed: was #{was}." : "changed: new."
      end

      # What changed and has no mark on a row of Other people: a person
      # removed, and an agent, this computer's own too.
      def trust_look_unlisted : Array(Burl::Identity::TrustChanges::Change)
        return @trust_look if @trust_look.empty?
        marked = trust_people.map(&.fingerprint).to_set
        @trust_look.reject { |change| marked.includes?(change.subject) }
      end

      # What Other people draws in `room` pixels under its heading: the
      # rows, people whose level changed first; the lines of what changed
      # and has no row; and how many changes are left for the next
      # opening, said on a line of its own.
      record TrustLookPlan, people : Array(Burl::Identity::Trust::Person),
        unlisted : Array(Burl::Identity::TrustChanges::Change), more : Int32

      def trust_look_plan(room : Int32) : TrustLookPlan
        people = trust_people
        return TrustLookPlan.new(people.first({room // LINK_ROW_H, 0}.max), @trust_look, 0) if @trust_look.empty?
        changed, same = people.partition { |person| people_row_mark(person) }
        fits = trust_look_fit(changed + same, changed.size, room, more: false)
        fits.more.zero? ? fits : trust_look_fit(changed + same, changed.size, room, more: true)
      end

      # With `more`, a line is held for "... and N more". Two lines are
      # held for the heading and one line of what has no row.
      private def trust_look_fit(people : Array(Burl::Identity::Trust::Person), changed : Int32, room : Int32,
                                 more : Bool) : TrustLookPlan
        unlisted = trust_look_unlisted
        room -= IDENTITY_LINE_H if more
        held = unlisted.empty? ? 0 : 2 * IDENTITY_LINE_H
        rows, used = 0, 0
        people.each_index do |index|
          cost = LINK_ROW_H + (index < changed ? TRUST_LOOK_MARK_H : 0)
          break if used + cost > room - held
          used += cost
          rows += 1
        end
        lines = unlisted.empty? ? 0 : ((room - used) // IDENTITY_LINE_H - 1).clamp(0, unlisted.size)
        left = {changed - rows, 0}.max + unlisted.size - lines
        TrustLookPlan.new(people.first(rows), unlisted.first(lines), left)
      end

      # The pixels the rows above Other people leave free in the box, so
      # that a change still has room: the section's heading, the line that
      # says nobody is added when nobody is, a changed
      # row or the heading and a line of what has no row, and the line
      # that counts the rest. Zero when nothing changed.
      def trust_look_held(ended : Bool = false) : Int32
        return 0 if @trust_look.empty?
        rest = @trust_look.size > 1 ? IDENTITY_LINE_H : 0
        return 26 + 2 * IDENTITY_LINE_H + rest if ended
        people = trust_people
        none = people.empty? ? IDENTITY_LINE_H + 8 : 0
        marked = people.any? { |person| people_row_mark(person) }
        TRUST_LOOK_HEAD + none + (marked ? LINK_ROW_H + TRUST_LOOK_MARK_H : 2 * IDENTITY_LINE_H) + rest
      end

      # The room `#trust_look_plan` has when `under` pixels are left under
      # the rows above Other people: less its heading, the buttons' row
      # and the line that says nobody is added.
      def trust_look_room(under : Int32) : Int32
        under - TRUST_LOOK_HEAD - LINK_BUTTON_H - (trust_people.empty? ? IDENTITY_LINE_H + 8 : 0)
      end

      # What is drawn in `room` pixels when this machine's key is ended:
      # no row of Other people, so every change is a line.
      def trust_look_plan_ended(room : Int32) : TrustLookPlan
        nobody = [] of Burl::Identity::Trust::Person
        all = @trust_look.size
        lines = (room // IDENTITY_LINE_H - 1).clamp(0, all)
        lines = ((room - IDENTITY_LINE_H) // IDENTITY_LINE_H - 1).clamp(0, all) if lines < all
        TrustLookPlan.new(nobody, @trust_look.first(lines), all - lines)
      end

      # A changed person's row is this much taller: its mark has a line of
      # its own, so the line under it is whole.
      TRUST_LOOK_MARK_H = IDENTITY_LINE_H

      # The rule, "Other people" and the gap under it.
      TRUST_LOOK_HEAD = 38

      # A line of what changed and has no row, fitted to `width`, and
      # whether what changed can be read in it. A line too narrow for the
      # key part and the change is cut at its end, and is not seen.
      def trust_look_line(change : Burl::Identity::TrustChanges::Change, width : Int32, & : String -> Int32) : {String, Bool}
        fitted = change.fitted(width, row: true) { |text| yield text }
        return {fitted, true} if yield(fitted) <= width
        {Footer.truncate(fitted, width) { |text| yield text }, false}
      end

      # "... and 2 more"
      def trust_look_more(count : Int32) : String
        "... and #{count} more"
      end
    end
  end
end
