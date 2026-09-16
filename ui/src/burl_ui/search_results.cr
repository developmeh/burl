require "burl-backend/burl"
require "./task_list"

module Burl
  module UI
    # A search result as a **document**, in rows: what the results pane
    # draws, in the order it draws it.
    #
    # Note 81 section 2's third structural fact, and the one it says
    # people miss. The reference is not a hit list -- it is a header
    # stating query and scope, per-note sections, real line numbers,
    # matches boxed inline, and surrounding context lines. A `grep -C`
    # view you can scroll.
    #
    # ## Why this is a module and not just `app_results.cr`
    #
    # `task_list.cr` and `find.cr`'s precedent, and their reason:
    # `checks.burl-ui-spec` runs with no raylib, no GPU and no display,
    # so **which rows exist, in what order, and what the gutter says**
    # are covered by ordinary specs rather than by a photograph. That
    # split matters more here than it did for either of them, because
    # the thing most likely to go quietly wrong in a numbered document
    # is an off-by-one nobody can see in a picture: a golden of a
    # results pane and a golden of the same pane with every line
    # number one too small are the same photograph to anybody who is
    # not counting.
    #
    # `app_results.cr` turns these into `StyledLine`s -- colour,
    # dimming, boxes, clipping and the scroll grid. Nothing here knows
    # a pixel.
    #
    # ## The hit/context distinction is carried three ways, on purpose
    #
    # A consumer must be able to tell a hit row from a context row
    # **without re-running the match**; the moment it re-checks the
    # text to decide how to draw a row, the document has degraded into
    # a hit list with extra fields. So the distinction is in `#kind`,
    # in `#spans` being empty for context, and visibly in `#gutter` --
    # section 2's own `12:` for a hit against a bare `14` for context.
    # Three carriers of one fact is not redundancy here: the first is
    # for the renderer, the second for the boxes, and the third is the
    # only one a *person* can check against the screen.
    #
    # ## Three states that are one picture
    #
    # A pattern the engine refused, a search that ran and found
    # nothing, and a reference that has nothing to draw are three
    # different situations and one blank pane. They produce three
    # different **row lists**, which is the only place the difference
    # can be checked:
    #
    # * refused -- a lone `Notice` carrying the reason, and no
    #   `Header`, because a query that never ran cannot say how much
    #   of the notebook it looked at;
    # * no hits -- `Header`, `Notice`, and up to three `Widening` rows
    #   each carrying what it would find;
    # * nothing asked -- no rows at all.
    #
    # **An empty list and a one-row list are the same blank pane and
    # are not the same thing.** Anybody debugging a blank results pane
    # should start by printing `.rows.size`, because the screen cannot
    # tell them which of the three they are looking at and this can.
    module SearchResults
      # What a row is. The renderer switches on this and nothing else.
      enum Kind
        # The header sentence: query, scope, how much was searched.
        Header
        # What the search could not look at -- a deleted scope
        # (section 11 item 7).
        Skipped
        # Hits that went away with their notes since this document was
        # last run. Section 11 item 7's "a hit in a deleted note drops
        # with a header line", which needs a *before* and is therefore
        # never produced by the engine -- see `.vanished`.
        Dropped
        # A note's title, heading its run of lines. Carries spans when
        # the title itself matched.
        Section
        # A line something matched on.
        Hit
        # A line next to one, dimmed. Section 14 Q3's plus/minus.
        Context
        # A blank spacer between sections.
        Blank
        # "no hits", or the reason a pattern was refused.
        Notice
        # One of the three nearest widenings, offered as a row
        # somebody can click.
        Widening
        # The heading over the archived matches (#538). A band above a
        # run of `Section` rows, not a result and not a note's title:
        # Paul's ruling is that search excludes archived notes from the
        # live results and returns them as a distinct labelled section
        # below, so nothing becomes unreachable by search and live
        # results still lead.
        #
        # **It counts NOTES, not hit lines**, because it heads a run of
        # `Section` rows and a person can see those: a number that
        # disagrees with the sections underneath it is the defect the
        # number exists to prevent. A note with nine hits therefore
        # counts once, which is the accepted cost. "How many lines are
        # down there" is a second number with a different name if
        # anybody ever wants it, not this one widened.
        ArchivedBand
      end

      NO_SPANS = [] of Burl::Search::Span

      # The empty projection, for a caller that has none -- a document
      # rendered outside a reference, which is every spec that does not
      # care about the tag gesture.
      NO_TASKS = [] of Burl::Tasks::Task

      # A `+project` or `@context` on a task line, and **where it is in
      # the row's text** (#364).
      #
      # The character range is the point. The renderer splits its runs
      # at these boundaries so the token is a span somebody can click,
      # and without it the only spans on a results row are the *match*
      # spans -- which made the tag gesture reach exactly the tokens
      # the query happened to highlight. `+burl` filtered and `@desk,`
      # on the same line did not, and the difference was the query
      # rather than the line. burl-ca found it; the leak is the one
      # `.line_row` below already argues about from the other side.
      #
      # **Which tokens count is `TaskList.tag_of_token`'s decision, not
      # this module's.** The line is split on whitespace and every
      # token is offered to it; it consults the parsed `TodoLine` and
      # answers nil for anything that is not really vocabulary. That
      # is `app_todotxt.cr:430`'s rule -- *membership rather than
      # shape* -- and it is why `+foo` inside a URL is not a project
      # here either.
      #
      # `label` is the token as written, sigil included, which is what
      # a click has to hand back. kv pairs and priorities are #364's
      # to add and are deliberately absent: `tag_of_token` does not
      # answer for them, and inventing a second vocabulary here is the
      # thing that rule exists to prevent.
      record Token, span : Burl::Search::Span, label : String

      NO_TOKENS = [] of Token

      # Every tag token on `text`, by character range.
      #
      # Whitespace-delimited, tracking the offset as it goes, because
      # a search for `"+home"` in the line would find it inside
      # `+homework` and at whichever of two occurrences came first.
      def self.tokens_of(text : String, todo : Todotxt::TodoLine?) : Array(Token)
        return NO_TOKENS unless todo
        found = [] of Token
        offset = 0
        text.split(' ') do |piece|
          unless piece.empty?
            trimmed = piece.strip
            if !trimmed.empty? && TaskList.tag_of_token(todo, trimmed)
              lead = piece.index(trimmed) || 0
              found << Token.new(
                span: Burl::Search::Span.new(start: offset + lead, size: trimmed.size),
                label: trimmed)
            end
          end
          offset += piece.size + 1
        end
        found
      end

      # One drawable row.
      #
      # `address` is `Burl::LineAddress` rather than a record of
      # this module's own, and that is the same call the re-resolution
      # rule made: the triple is `{note_id, line, text}`, it is exactly
      # what `Search.reresolve` takes, and a second identical record
      # here would reintroduce the split #498 spent a commit removing.
      # Its own doc says what it is -- "what a view read" -- which is
      # precisely what a result row holds.
      #
      # `gutter` is the empty string on every row that is not a line of
      # a note, so a renderer can reserve the column unconditionally
      # and never ask which rows have one.
      # `task_index` is **the same contract `@virtual_rows` already
      # has** (#364, burl-ca): which task, by index into the
      # reference's own `VirtualNote#tasks`, is on this drawn row --
      # nil for a row that is not one. That sameness is the whole
      # point of the field rather than a coincidence: it lets the tag
      # gesture read one index from either producer and stop caring
      # which document it is looking at, so #17's "a tag inside a row
      # wins over the row itself" needs no exception for this one.
      record Row,
        kind : Kind,
        text : String,
        gutter : String = "",
        spans : Array(Burl::Search::Span) = NO_SPANS,
        address : Burl::LineAddress? = nil,
        widening : Burl::Search::Widening? = nil,
        task_index : Int32? = nil,
        tokens : Array(Token) = NO_TOKENS do
        # Can clicking this row take somebody somewhere?
        def jumpable? : Bool
          !address.nil?
        end

        # Is there a task on this row for a tag gesture to consult?
        def task? : Bool
          !task_index.nil?
        end
      end

      # How many hits vanished with their notes, and from how many
      # notes. Section 11 item 7's header line, as data.
      record Dropped, hits : Int32, notes : Int32

      # The whole document, in drawing order.
      #
      # `dropped` is passed in rather than computed, because it is the
      # one fact here that needs a *before*: the engine re-runs and
      # produces a new document, which cannot know what the previous
      # one held. `.vanished` below is the pure half of working it
      # out; the impure half -- asking whether those notes are gone or
      # merely no longer matching -- needs a `Burl::Notes` and belongs
      # to whoever holds the reference.
      # `tasks` is the reference's own task projection, and passing it
      # in is what makes `Row#task_index` an **index into the array it
      # names** rather than a re-derivation of how that array was
      # built. The correspondence is established here, once, against
      # the very projection the index refers to -- not rebuilt at
      # click time from two structures that happen to agree.
      # `search_results_spec.cr` asserts it against a real
      # `VirtualNote::SearchSource`, so "every task line the document
      # draws has an entry" is checked rather than relied on.
      def self.rows(document : Burl::Search::Document,
                    dropped : Dropped? = nil,
                    tasks : Array(Burl::Tasks::Task) = NO_TASKS) : Array(Row)
        by_line = {} of {Int64, Int32} => {Int32, Burl::Tasks::Task}
        tasks.each_with_index do |task, i|
          by_line[{task.note_id, task.line}] ||= {i, task}
        end
        rows = [] of Row
        if header = document.header
          rows << Row.new(kind: Kind::Header, text: header)
        end
        if skipped = document.skipped_text
          rows << Row.new(kind: Kind::Skipped, text: skipped)
        end
        if drop = dropped
          rows << Row.new(kind: Kind::Dropped, text: dropped_text(drop))
        end
        if notice = document.empty_text
          rows << Row.new(kind: Kind::Notice, text: notice)
          document.widenings.each do |widening|
            rows << Row.new(kind: Kind::Widening, text: widening_text(widening),
              widening: widening)
          end
          return rows
        end
        # Live sections, then the archived ones under a band (#538).
        #
        # **The band is drawn iff the DOCUMENT says it is grouped**, not
        # because an archived section exists. Those two come apart the
        # moment #540's `archived:` clause lands: a person who asks to
        # see archived notes gets them *in* the live answer, every row
        # still carrying `archived: true` -- because the flag is a fact
        # about the note, not a statement about where it sits in this
        # answer -- and the band must be **absent**, not present-and-
        # empty. An arm that asserted "band appears because a section is
        # archived" would pass today and be wrong then.
        if grouped_archived?(document)
          live, archived = split_archived(document)
          append_sections(rows, live, by_line)
          # **The engine will not have emitted a notice here.**
          # `Document#empty_text` says "no hits" only when `sections` is
          # empty, and archived sections are sections -- so when nothing
          # live matched, the document is not empty and the early return
          # above did not fire. The notice is this method's to add.
          #
          # It leads, per the ruling: live results lead, and when there
          # are none, *saying so is the lead*. The person asked about
          # their working set and "nothing in your live notes" is the
          # answer to the question they asked. It also disambiguates a
          # frame that is otherwise unreadable -- a band with nothing
          # above it could equally mean the live group failed to render.
          rows << Row.new(kind: Kind::Notice, text: LIVE_EMPTY_NOTICE) if live.empty?
          rows << Row.new(kind: Kind::Blank, text: "") unless rows.empty?
          rows << Row.new(kind: Kind::ArchivedBand,
            text: archived_band_text(archived.size))
          append_sections(rows, archived, by_line)
        else
          append_sections(rows, document.sections, by_line)
        end
        rows
      end

      # Whether this answer groups its archived matches under a band.
      #
      # **SEAM, and it becomes `document.archived_band?` the moment that
      # field lands** -- a one-line delegation, already agreed: the
      # document decides, and this pane draws what it is told. A shared
      # *rule* kept in step across two lanes is how a seam rots; a shared
      # *fact* on a document both hold cannot drift.
      #
      # Computed locally only because the field is not in the tree yet,
      # and the local value is **provably the same today**: `archived_band?`
      # is "grouped AND at least one section archived", and nothing can
      # un-group an answer until the `archived:` clause exists. So this
      # is not a second opinion about the same question -- it is the same
      # question with one term that is currently a constant.
      #
      # It is also why the arm that matters most cannot be written yet:
      # "archived sections present, band correctly absent" needs a
      # document that says `false` while carrying archived rows, and
      # nothing can produce one here. That arm is owed, and it is the one
      # that proves this gate is not keyed on the flag.
      private def self.grouped_archived?(document : Burl::Search::Document) : Bool
        document.sections.any?(&.archived)
      end

      # What the notice says when nothing live matched but archived notes
      # did (#538).
      #
      # **The same words `Search::Document#empty_text` uses**, and
      # duplicated on purpose rather than reached for: that method
      # returns `nil` in exactly this case, because `sections` is not
      # empty. So the string cannot be borrowed from it at runtime, and
      # the two spellings are pinned together by a spec instead -- see
      # `search_results_spec.cr`, which builds a genuinely empty document
      # and asserts its notice matches this constant. Duplicated with a
      # check beats duplicated silently.
      LIVE_EMPTY_NOTICE = "no hits"

      # The sections to show below the band, and the ones to show above
      # it (#538).
      #
      # `partition` keeps each group in the engine's order, which is
      # already live-first -- so this re-groups rather than re-sorts, and
      # a document that arrived correctly ordered is unchanged by it.
      private def self.split_archived(document : Burl::Search::Document)
        live, archived = document.sections.partition { |section| !section.archived }
        {live, archived}
      end

      # Appends one GROUP of sections, blank-separated.
      #
      # `index > 0`, not `unless rows.empty?`, and the difference is a
      # spec: *"separates notes with one blank row, and never leads with
      # one"*. A header sentence usually precedes, so an emptiness test
      # puts a blank between the header and the first note. The rule is
      # per-group -- the band already separates the two groups, and it
      # brings its own blank.
      private def self.append_sections(rows : Array(Row),
                                       sections : Array(Burl::Search::Section),
                                       by_line) : Nil
        sections.each_with_index do |section, index|
          rows << Row.new(kind: Kind::Blank, text: "") if index > 0
          rows << section_row(section)
          section.lines.each { |line| rows << line_row(section, line, by_line) }
        end
      end

      # The note title, heading its lines, boxed where the title
      # itself matched.
      #
      # No count beside it, unlike `Find`'s `TITLES (2)`: the totals
      # are in the header sentence, and a per-note count in a document
      # whose rows are *numbered* invites reading it as a line number.
      private def self.section_row(section : Burl::Search::Section) : Row
        Row.new(kind: Kind::Section, text: section.title,
          spans: section.title_hit ? section.title_spans : NO_SPANS,
          address: Burl::LineAddress.new(
            note_id: section.note_id, line: 0, text: ""))
      end

      # One line of a note.
      #
      # The gutter is section 2's own notation, and it is the carrier a
      # person can check: `12:` is a hit, bare `14` is context. It is
      # one-based, from `Line#display_number` -- **the only place in
      # this module that adds one**, and the reason `Line#number` is
      # what goes into the address, which is the zero-based
      # `{note_id, line}` every task tool in this codebase uses.
      # `task_index` is keyed on the **line**, never on `line.reasons`,
      # and that is Paul's ruling on #364 rather than a shortcut. His
      # words are about where the click happens -- "clicking in a
      # search is a filter" -- not about why the engine returned the
      # row. Two identical-looking lines both showing `+burl`, one
      # matched by the `tasks` kind and one by `body`, would otherwise
      # filter on one and do nothing on the other with nothing on
      # screen to explain it: an implementation detail leaking into a
      # gesture.
      #
      # For the same reason it is set on a **context** row too. A
      # context line is a line of the note the person can see and
      # point at; that it did not match is even less visible to them
      # than which kind did.
      #
      # It is nil for a markdown task line, because the projection is
      # todotxt-only (`SearchSource.task_hits`, on `TaskSource`'s
      # terms) -- so the gesture reaches exactly the lines whose
      # vocabulary `TaskList.tag_of_token` can actually consult.
      private def self.line_row(section : Burl::Search::Section,
                                line : Burl::Search::Line,
                                by_line : Hash({Int64, Int32}, {Int32, Burl::Tasks::Task})) : Row
        found = by_line[{section.note_id, line.number}]?
        Row.new(
          kind: line.hit? ? Kind::Hit : Kind::Context,
          text: line.text,
          gutter: line.hit? ? "#{line.display_number}:" : line.display_number.to_s,
          spans: line.spans,
          address: Burl::LineAddress.new(
            note_id: section.note_id, line: line.number, text: line.text),
          task_index: found.try(&.[0]),
          tokens: tokens_of(line.text, found.try(&.[1]).try { |t| t.adopted? ? t.sentinel_todo : nil }))
      end

      # `search the whole notebook (12)` -- the offer and what it would
      # find.
      #
      # The count is on the row because the engine measured it by
      # actually running the widened query, and a widening offered
      # without one would be asking somebody to click and find out.
      def self.widening_text(widening : Burl::Search::Widening) : String
        "#{widening.label} (#{widening.hit_count})"
      end

      # `Archived (3)` -- the band over the archived matches (#538).
      #
      # **The count is NOTES**, and the parameter is named for it so a
      # caller cannot pass a hit count by accident. The band heads a run
      # of `Section` rows and a person can see those, so a number
      # disagreeing with the sections underneath it is the defect the
      # number exists to prevent.
      #
      # `label (count)` is `.widening_text`'s shape one method up, and
      # it is also how the **tree** spells the Archive section's own
      # count (`app_draw.cr`'s `section_count`). One feature spelling
      # its count two ways in two panes is the kind of difference a
      # person notices and cannot explain.
      #
      # ASCII, on `.dropped_text`'s constraint directly below: the font
      # atlas is raylib's default 95 glyphs, so anything cleverer than
      # parentheses draws as the fallback box.
      def self.archived_band_text(notes : Int32) : String
        "Archived (#{notes})"
      end

      # `3 hits dropped - 2 notes are gone`.
      #
      # ASCII, on `footer.cr`'s constraint: the font atlas is raylib's
      # default 95 glyphs, so an en dash would draw as the fallback
      # box.
      def self.dropped_text(dropped : Dropped) : String
        hits = dropped.hits == 1 ? "1 hit" : "#{dropped.hits} hits"
        notes = dropped.notes == 1 ? "1 note is gone" : "#{dropped.notes} notes are gone"
        "#{hits} dropped - #{notes}"
      end

      # Every distinct gutter string in the document, for a renderer
      # working out how wide to reserve the column.
      #
      # **Strings, not a character count**, and that is deliberate
      # rather than lazy. A count would only be a width if the digits
      # were tabular, and burl draws DejaVuSans through
      # `#measure_text` precisely because nothing here may assume a
      # glyph's advance. So the pure half says which strings exist and
      # the renderer measures them; a `gutter_width` returning `3`
      # would have been an assumption dressed as arithmetic.
      #
      # What *is* checkable here is the trap underneath it: a hit's
      # gutter is `10:` and a context line's at the same number is
      # `10`, so the widest gutter is not the widest number. A column
      # sized on `display_number.to_s` would be one glyph short and
      # every hit row would sit right of every context row -- a
      # picture nobody looks at twice. `results_spec.cr` pins the
      # contents; the renderer measures the widest.
      #
      # Empty for a document with no numbered rows, so the renderer
      # reserves nothing rather than an empty column.
      def self.gutters(rows : Array(Row)) : Array(String)
        rows.map(&.gutter).reject(&.empty?).uniq!
      end

      # The notes that had hits in `previous` and have none in
      # `current`.
      #
      # **Candidates, not an answer.** A note leaves this document for
      # two different reasons -- it was deleted, or its text no longer
      # matches -- and only the first is section 11 item 7's "dropped
      # with a header line". Distinguishing them needs a `Burl::Notes`,
      # so the caller filters this by existence and builds a `Dropped`
      # from what survives. Splitting it here is what keeps the
      # arithmetic specced without a database and the lookup honest.
      def self.vanished(previous : Burl::Search::Document,
                        current : Burl::Search::Document) : Array(Burl::Search::Section)
        held = current.sections.map(&.note_id).to_set
        previous.sections.reject { |section| held.includes?(section.note_id) }
      end

      # The row a note's line is on, or nil -- what a jump needs after
      # `Search.reresolve` has said which line to go to.
      def self.row_of(rows : Array(Row), note_id : Int64, line : Int32) : Int32?
        rows.index do |row|
          address = row.address
          next false unless address
          next false unless row.kind.hit? || row.kind.context?
          address.note_id == note_id && address.line == line
        end
      end
    end
  end
end
