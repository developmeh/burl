require "burl-backend/burl"
require "./author_card"

module Burl
  module UI
    # Who changed what in the Updates view (plan 369 slice 4, REVIEW 1587
    # W-1 to W-3). No raylib here: `App` hands in the database, and this
    # says what each row names and how "sort by who" groups them, so
    # `updates_who_spec.cr` covers it under plain `crystal spec`.
    #
    # A line's writer is `Attribution.line_author`'s, the one function the
    # changes view's hover card reads, so a row and the card cannot name a
    # line two ways; the words and the ink are `AuthorCard.card`'s (W-1).
    module UpdatesWho
      # The Updates list's order: by time, as it always was, or by who (W-3).
      enum Sort
        Time
        Who
      end

      # One writer's part of one note's change: how many lines of each kind
      # they wrote, and when the newest was recorded. `at` is "" for no
      # author, which sorts after every real time.
      record Share, card : AuthorCard::Card, added : Int32, changed : Int32, removed : Int32, at : String do
        def name : String
          card.lines.first
        end

        def lines : Int32
          added + changed + removed
        end
      end

      # A heading in "sort by who": a writer, and the rows that writer's
      # lines are in, each with only that writer's part.
      record Section, card : AuthorCard::Card, at : String, entries : Array({Burl::Updates::Row, Share}) do
        def name : String
          card.lines.first
        end
      end

      # The writers of one note's change since you looked, newest first.
      # A removed line has no author to read, so removals count under "No
      # author recorded" (1587's mechanics, taken as the default).
      def self.shares(db : DB::Database, notes : Burl::Notes, note_id : Int64,
                      changes : Array(Burl::Seen::Change)) : Array(Share)
        spans = notes.blocks.of(note_id).to_h { |b| {b.stable_id, b.rich_spans} }
        tally = {} of String => {AuthorCard::Card, Int32, Int32, Int32, String}
        changes.each do |change|
          author = nil.as(Burl::Attribution::LineAuthor?)
          unless change.kind.removed?
            author = Burl::Attribution.line_author(db, change.stable_id, change.text, spans[change.stable_id]?)
          end
          card = AuthorCard.card(author)
          added, changed, removed, at = 0, 0, 0, author.try(&.at) || ""
          case change.kind
          in .added?   then added = 1
          in .changed? then changed = 1
          in .removed? then removed = 1
          end
          merge(tally, card, added, changed, removed, at)
        end
        order(tally)
      end

      # The one writer a row names under day, week or all, where it has no
      # line counts: whoever wrote the note's newest-recorded line, or "No
      # author recorded" when no line of it has one.
      def self.newest(db : DB::Database, notes : Burl::Notes, note_id : Int64) : Array(Share)
        spans = notes.blocks.of(note_id).to_h { |b| {b.stable_id, b} }
        # The newest few recorded writes to the note's lines; the first whose
        # text the line still holds names the writer (a line changed since its
        # row was written has no author until its new text gets one).
        ids = db.query_all(<<-SQL, note_id, as: String)
          SELECT l.line_stable_id FROM line_attributions l
          JOIN attribution_writes w USING (write_id)
          JOIN blocks b ON b.stable_id = l.line_stable_id
          WHERE b.note_id = ? ORDER BY w.at DESC, l.rowid DESC LIMIT 8
          SQL
        author = nil.as(Burl::Attribution::LineAuthor?)
        ids.each do |id|
          block = spans[id]? || next
          author = Burl::Attribution.line_author(db, id, block.text, block.rich_spans)
          break if author
        end
        [Share.new(AuthorCard.card(author), 0, 0, 0, author.try(&.at) || "")]
      end

      private def self.merge(tally : Hash(String, {AuthorCard::Card, Int32, Int32, Int32, String}),
                             card : AuthorCard::Card, added : Int32, changed : Int32, removed : Int32, at : String) : Nil
        key = card.lines.first
        if known = tally[key]?
          tally[key] = {known[0], known[1] + added, known[2] + changed, known[3] + removed, {known[4], at}.max}
        else
          tally[key] = {card, added, changed, removed, at}
        end
      end

      private def self.order(tally : Hash(String, {AuthorCard::Card, Int32, Int32, Int32, String})) : Array(Share)
        shares = tally.values.map { |(card, a, c, r, at)| Share.new(card, a, c, r, at) }
        shares.sort_by! { |s| {s.at, s.name} }
        shares.reverse!
      end

      # "sort by who": a heading per writer, writers ordered by their newest
      # change (ties by name), and under each the rows that writer's lines
      # are in, in the order `rows` came. A note two writers changed is
      # under each, with each one's own counts. A row `shares` has nothing
      # for is under "No author recorded".
      def self.sections(rows : Array(Burl::Updates::Row), shares : Hash(Int64, Array(Share))) : Array(Section)
        by_name = {} of String => Section
        rows.each do |row|
          (shares[row.note_id]? || [none_share]).each do |share|
            section = by_name[share.name]? || Section.new(share.card, share.at, [] of {Burl::Updates::Row, Share})
            section.entries << {row, share}
            by_name[share.name] = Section.new(section.card, {section.at, share.at}.max, section.entries)
          end
        end
        by_name.values.sort_by! { |s| {s.at, s.name} }.reverse!
      end

      def self.none_share : Share
        Share.new(AuthorCard.card(nil), 0, 0, 0, "")
      end

      # The writer of a note's newest remark, for a row whose only news is
      # remarks (1522 S3; 1587: under its remarks' author). This machine's
      # own device id, or a scripted one, is you; a name, such as an agent's,
      # is amber, as an unsigned name is; no author is no author.
      def self.remark_share(author : String?, at : String) : Share
        return none_share unless author
        card = if author == Burl::DeviceId.current
                 AuthorCard.card(Burl::Attribution::LineAuthor.new(Burl::Attribution::Kind::You, Burl::Attribution.host,
                   Burl::Attribution.host, false, nil, at))
               elsif Burl::DeviceId.shaped?(author)
                 # Another machine's person: named by the start of its device id.
                 AuthorCard.card(Burl::Attribution::LineAuthor.new(Burl::Attribution::Kind::OtherHost, author[0, 8], author[0, 8],
                   false, nil, at))
               else
                 AuthorCard.card(Burl::Attribution::LineAuthor.new(Burl::Attribution::Kind::Agent, author, Burl::Attribution.host,
                   false, nil, at))
               end
        Share.new(card, 0, 0, 0, at)
      end

      # What a row says about who, between its time and its counts: every
      # writer's name, newest first, joined with ", " (W-2). The caller
      # cuts it with ".." where it does not fit.
      def self.names(shares : Array(Share)) : String
        shares.map(&.name).join(", ")
      end
    end
  end
end
