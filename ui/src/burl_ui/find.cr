require "burl-backend/burl"

module Burl
  module UI
    # Find-as-you-type: what a query *means*, as a function of the query
    # string, the scope chip, and a `Burl::Notes`. Drawing it is
    # `app_find.cr`'s job (`App#draw_find_panel`); deciding it is here.
    #
    # Its own raylib-free module, like `footer.cr`/`settings.cr`/
    # `rich_text.cr` before it, and for the same concrete reason:
    # `checks.burl-ui-spec` runs `crystal spec` with no raylib-cr
    # vendored, no GPU and no display, so everything below is covered by
    # ordinary specs against a real `.burl` rather than only by a
    # photograph of a window. That matters more here than it did for the
    # footer -- the grouping rules and the "a half-typed query is not an
    # error" behaviour below are the whole feature, and neither is
    # visible in a golden beyond "some rows appeared".
    #
    # ## ASCII only, deliberately
    #
    # Same constraint `footer.cr` documents at length: the atlas bakes
    # only `Fonts::CODEPOINTS`, and the mockup's `🔍` is not in it, so it
    # would draw as `?`. `·` is in it now, and still becomes ` - ` here
    # exactly as it does there, for that file's reason. The magnifier is
    # dropped rather than transliterated -- there is no ASCII glyph that
    # reads as one, and the field is already the only box in the pane
    # with a caret in it.
    module Find
      # `·` in the mockup. Defined here rather than reached for in
      # `Footer` on purpose: these are two surfaces that happen to make
      # the same substitution, not one string shared between them, and
      # `Footer`'s constants are about what the *footer bar* says.
      SEPARATOR = " - "

      # Which search the query runs. Three, not the mockup's four: its
      # `files` chip searches attachments, and there is no attachment
      # API in `Burl` at all yet (the plan's D5), so the chip is omitted
      # rather than shipped inert -- the same call Item G's settings
      # panel made for the rows it had no backing for.
      enum Scope
        # `Notes#search` -- FTS5, ranked, title weighted above body.
        All
        # `Notes#search_regexp` -- a real regex, case-sensitive, via the
        # `REGEXP` function crystal-sqlite3 registers (backed by
        # Crystal's own `Regex`, which is why `.title_match?` below can
        # re-run the identical pattern client-side and get the identical
        # answer).
        Regexp
        # `Notes#search_titles_like` -- substring, titles only. "Search
        # the outline, not the prose."
        Titles
      end

      # The chip labels, in chip order, exactly as the mockup writes
      # them.
      def self.chip_label(scope : Scope) : String
        case scope
        in Scope::All    then "all"
        in Scope::Regexp then ".re"
        in Scope::Titles then "tree"
        end
      end

      def self.scopes : Array(Scope)
        [Scope::All, Scope::Regexp, Scope::Titles]
      end

      # Cycles to the next chip, wrapping -- the shape every other
      # stepping action in this app has (`wrap-at-next`,
      # `font-increase`), because the action table is zero-argument and
      # "set the scope to regexp" would need a second dispatch mechanism
      # for exactly one caller.
      def self.next_scope(scope : Scope) : Scope
        all = scopes
        all[(all.index(scope) || 0) + 1]? || all.first
      end

      # One hit, plus the one thing the query itself cannot say: *where*
      # it matched. `in_title` is what puts a row under TITLES rather
      # than BODY. `line` is set on the one hit a `:n` query makes (frame
      # F11): the line Enter puts the caret on.
      record Hit, id : Int64, title : String, in_title : Bool, line : Int32? = nil

      # One drawable line of the results list. A section header has no
      # `note_id` and no `hit_index`; a result has both. Flattening the
      # two into one array rather than handing the drawing a
      # `{section => hits}` map is what keeps the row grid, the scroll
      # offset and the click hit-test written once instead of once per
      # section.
      record Row, text : String, note_id : Int64?, hit_index : Int32?

      # Everything one query produced: the hits, the rows in drawing
      # order, and -- for a query that is not valid yet -- what was
      # wrong with it.
      #
      # `hits` is in *display* order, not in the order the query
      # returned them, and that is load-bearing rather than tidy: the
      # selection is an index into this array and Down has to walk the
      # list the way it looks on screen. Grouping that reordered the
      # rows but not the selection would make the arrow keys jump
      # between sections.
      #
      # `missing` is the number a `#n` query named when no note has that id
      # (frame F7'): the panel says so above "no results". `notice` is what
      # a `:n` query says instead of a line (frames F11c, F11d), alone.
      record Results,
        hits : Array(Hit),
        rows : Array(Row),
        error : String?,
        missing : String? = nil,
        notice : String? = nil do
        def empty? : Bool
          hits.empty?
        end
      end

      EMPTY = Results.new(hits: [] of Hit, rows: [] of Row, error: nil)

      # Section headers. Uppercase, unlike the mockup's `Titles (2)`, so
      # a header cannot be mistaken for a note whose title happens to be
      # "Titles" -- every result row beside them is a real note title in
      # whatever case its author used.
      TITLES_SECTION = "TITLES"
      BODY_SECTION   = "BODY"

      # The note a whole-number query names (plan 410 slice 3, frame F6):
      # `NOTE 4`, the number rather than a count, because it heads exactly
      # one row and says why that row is there.
      NOTE_SECTION = "NOTE"

      # The line a `:n` query names (frame F11): `LINE 3 OF A NESTED NOTE`.
      LINE_SECTION = "LINE"

      # `RESULTS - 6`, the column header the mockup puts where OUTLINE
      # normally is.
      def self.header(results : Results) : String
        "RESULTS#{SEPARATOR}#{results.hits.size}"
      end

      # What the query box says before anything has been typed into it.
      PLACEHOLDER = "type to search"

      # What the *list* says when it has nothing to list -- and `nil`
      # when it should say nothing at all.
      #
      # Three outcomes rather than one "no results", because they are
      # three different situations and collapsing them would hide two:
      # a blank query has not asked anything yet (so the list stays
      # empty and the box's own `PLACEHOLDER` is the only prompt --
      # printing it twice in one column said nothing twice), a broken
      # pattern is a query the engine *refused*, and an empty result
      # set is an answer. The middle one is the reason this is not just
      # "no results": a half-typed regex that silently reported no
      # matches would look exactly like a correct search for something
      # that is not there.
      def self.empty_text(query : String, results : Results) : String?
        return nil if query.blank? || results.notice
        return "bad pattern" if results.error
        "no results"
      end

      # The line above `#empty_text` when a `#n` query names a note id that
      # does not exist (frame F7'), or a `:n` query's notice (F11c, F11d).
      def self.missing_text(results : Results) : String?
        results.notice || results.missing.try { |n| "no note #{n}" }
      end

      # A selector prefix and a whole number (Paul, 2026-10-14: *"#28 is page
      # 28"* and *":28 is line 28"*): the digits after `prefix`, stripped,
      # or nil. Anything else -- bare digits, a sign, a space inside, the
      # prefix alone -- is ordinary text and searches like any query.
      def self.selector(query : String, prefix : Char) : String?
        q = query.strip
        return nil unless q.starts_with?(prefix) && q.size > 1
        digits = q[1..]
        digits if digits.each_char.all?(&.ascii_number?)
      end

      def self.note_number(query : String) : String?
        selector(query, '#')
      end

      def self.line_number(query : String) : String?
        selector(query, ':')
      end

      # The note a `:n` query reads its lines from: whatever is open.
      record OpenNote, id : Int64, title : String, body : String

      # Runs `query` under `scope` and groups what comes back.
      #
      # **Every failure mode here is an ordinary keystroke, not an
      # exception worth propagating**, and that is the whole reason this
      # method rescues at all. Find-as-you-type means the engine sees
      # every prefix of what the user is typing, and plenty of prefixes
      # are not valid queries: FTS5 rejects an empty string outright
      # (`fts5: syntax error near ""`) and an unclosed quote
      # (`unterminated string`), and `Regex.new("[")` raises
      # `ArgumentError` before SQLite is ever reached. All three were
      # confirmed by running them, not predicted. A find box that threw
      # up a stack trace halfway through the word you were typing would
      # be unusable, so the half-typed state resolves to "no results
      # yet, here is why" instead.
      #
      # Rescued by type rather than by a bare `rescue`: those two are
      # the query being malformed, and anything else -- a closed
      # database, a missing table -- is a real bug that should still
      # crash loudly.
      #
      # A `#n` or `:n` query searches no text: it names one note or one line
      # (frames F6', F7', F11).
      def self.run(notes : Burl::Notes, query : String, scope : Scope,
                   limit : Int32 = DEFAULT_LIMIT, open_note : OpenNote? = nil) : Results
        return EMPTY if query.blank?
        if number = note_number(query)
          # An id too long for Int64 names no note either.
          if (id = number.to_i64?) && (note = notes.find(id))
            return build([] of Hit, Hit.new(id: note.id, title: note.title, in_title: true))
          end
          return EMPTY.copy_with(missing: number)
        end
        if digits = line_number(query)
          return line(digits, open_note)
        end
        hits = case scope
               in Scope::All    then fts_hits(notes, query, limit)
               in Scope::Regexp then regexp_hits(notes, query, limit)
               in Scope::Titles then title_hits(notes, query, limit)
               end
        build(hits)
      rescue ex : SQLite3::Exception | ArgumentError
        Results.new(hits: [] of Hit, rows: [] of Row, error: ex.message || "invalid query")
      end

      # The mockup's own cap on the list ("RESULTS · 6" over a scrolling
      # column). 50 rather than `Notes#search`'s own default of 20
      # because this list *is* scrollable and 20 is visibly short of one
      # screenful at the tree pane's height.
      DEFAULT_LIMIT = 50

      # FTS5's title/body split, asked of FTS5 rather than guessed.
      #
      # `{title} : (…)` is FTS5's column-filter syntax applied to the
      # whole user query, so the second search below is the *same* query
      # restricted to the title column -- the engine's own tokenisation,
      # its own prefix (`foo*`) and operator (`AND`/`OR`/`NEAR`)
      # handling, not a substring test standing in for them. A
      # re-implementation here would get "postgres OR notes" wrong in
      # exactly the way that matters (`or` appears inside "Another"),
      # and the point of the TITLES/BODY split is that it is honest.
      #
      # Two queries per keystroke, which at this scale is two indexed
      # FTS lookups through crystal-db's prepared-statement cache --
      # the same "ask rather than cache and invalidate" call `#update`
      # already makes for the footer's note count.
      private def self.fts_hits(notes : Burl::Notes, query : String, limit : Int32) : Array(Hit)
        title_ids = notes.search("{title} : (#{query})", limit).map(&.id).to_set
        notes.search(query, limit).map do |hit|
          Hit.new(id: hit.id, title: hit.title, in_title: title_ids.includes?(hit.id))
        end
      end

      # The regex scope's split, from the identical pattern SQLite just
      # matched with: crystal-sqlite3 registers `REGEXP` on top of
      # Crystal's own `Regex` (verified against the driver), so
      # compiling it again here is not an approximation of what the
      # query did, it is the same matcher. Case-sensitive for the same
      # reason -- confirmed by running `NE.TED` against a body holding
      # "nested" and getting nothing back.
      #
      # Compiled once for the whole result set rather than per row, and
      # *before* the query, so a half-typed pattern raises its
      # `ArgumentError` here and is caught by `.run` above exactly like
      # the FTS syntax errors are.
      private def self.regexp_hits(notes : Burl::Notes, query : String, limit : Int32) : Array(Hit)
        pattern = Regex.new(query)
        notes.search_regexp(query, limit).map do |(id, title)|
          Hit.new(id: id, title: title, in_title: !!pattern.match(title))
        end
      end

      # The `tree` scope searches titles and only titles, so every hit
      # is a title hit by construction and the BODY section is
      # legitimately absent -- not empty-and-hidden, simply not a thing
      # this scope can produce.
      private def self.title_hits(notes : Burl::Notes, query : String, limit : Int32) : Array(Hit)
        notes.search_titles_like(query, limit).map do |(id, title)|
          Hit.new(id: id, title: title, in_title: true)
        end
      end

      # Hits, grouped into the mockup's two sections, in drawing order.
      #
      # Order *within* a section is the order the query returned (bm25
      # rank for `all`, title for the other two) -- the grouping
      # reorders the list only as far as pulling the title matches
      # above the body ones, which is the same weighting `Notes#search`
      # already applies inside each group via bm25's title argument.
      #
      # An empty section contributes no header. A `BODY (0)` line is not
      # information, and the mockup only ever draws sections it has rows
      # for. That also means `tree` scope never draws a BODY header at
      # all, which is exactly right: it cannot match a body.
      #
      # `numbered` is the note a whole-number query names (F6): listed first,
      # under `NOTE n`, and so selected; it is not listed again under TITLES
      # or BODY when its text also matches.
      # `:n` (frame F11): line n of the open note, counted from 1 over the
      # source, blank lines included; or a notice that there is no such
      # line, or no note open to have one (F11c, F11d).
      def self.line(digits : String, open_note : OpenNote?) : Results
        return EMPTY.copy_with(notice: "no note is open") unless open_note
        lines = open_note.body.split('\n')
        n = digits.to_i?
        unless n && n >= 1 && n <= lines.size
          return EMPTY.copy_with(notice: "no line #{digits}: #{open_note.title} has #{lines.size}")
        end
        hit = Hit.new(id: open_note.id, title: lines[n - 1], in_title: false, line: n)
        rows = [Row.new(text: "#{LINE_SECTION} #{n} OF #{open_note.title.upcase}", note_id: nil, hit_index: nil),
                Row.new(text: hit.title, note_id: hit.id, hit_index: 0)]
        Results.new(hits: [hit], rows: rows, error: nil)
      end

      def self.build(hits : Array(Hit), numbered : Hit? = nil) : Results
        hits = hits.reject { |h| h.id == numbered.id } if numbered
        titles = hits.select(&.in_title)
        bodies = hits.reject(&.in_title)
        rows = [] of Row
        index = 0
        if numbered
          rows << Row.new(text: "#{NOTE_SECTION} #{numbered.id}", note_id: nil, hit_index: nil)
          rows << Row.new(text: numbered.title, note_id: numbered.id, hit_index: index)
          index += 1
        end
        { {TITLES_SECTION, titles}, {BODY_SECTION, bodies} }.each do |(label, section)|
          next if section.empty?
          rows << Row.new(text: "#{label} (#{section.size})", note_id: nil, hit_index: nil)
          section.each do |hit|
            rows << Row.new(text: hit.title, note_id: hit.id, hit_index: index)
            index += 1
          end
        end
        Results.new(hits: (numbered ? [numbered] : [] of Hit) + titles + bodies, rows: rows, error: nil)
      end
    end
  end
end
