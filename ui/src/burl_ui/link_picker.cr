require "burl-backend/burl"

module Burl
  module UI
    # Wikilink autocomplete (ticket #41): what an *open* `[[` at the caret
    # means, and what the dropdown should offer for it. Drawing it and
    # wiring it to the keyboard is `app_link_picker.cr`'s job; deciding it
    # is here.
    #
    # Its own raylib-free module, on exactly the precedent `find.cr`,
    # `footer.cr` and `rich_text.cr` set and for the same concrete reason:
    # `checks.burl-ui-spec` runs `crystal spec` with no raylib-cr
    # vendored, no GPU and no display, so everything below is covered by
    # ordinary specs against a real `.burl` rather than only by a
    # photograph of a window. That matters more here than for any of
    # those three, because the interesting half of this feature is a
    # *parser* -- "is the caret inside an unclosed `[[`, and what has been
    # typed since it" -- and a golden can only ever show that some rows
    # appeared.
    #
    # ## Why this is not `WikiLinks`
    #
    # `WikiLinks.extract` is deliberately blind to exactly the state this
    # module exists for. It requires a closing `]]` on the same line and
    # steps *past* an unclosed opener (`i += 2; next`), and `.at`/`.on`
    # are both built on it -- so all three see complete links only. That
    # is right for the extractor (its own class comment says why: a
    # scanner that let an unclosed `[[` run to the next `]]` anywhere
    # below would swallow paragraphs into one enormous "target" while the
    # user was still typing the brackets) and it is precisely why the open
    # case needs its own reader.
    #
    # What *is* shared is the skipping rule: `.opening` below walks a line
    # with the identical left-to-right scan `extract` uses, so the two
    # cannot disagree about which `[[` a caret is inside. A picker that
    # thought the caret was in a link the extractor would never produce is
    # a picker that writes text nothing else can read back.
    #
    # ## Why the whole question is line-local
    #
    # Because a link never spans a newline (`WikiLinks`' own rule), "which
    # opener is the caret inside" can be answered from the caret's own
    # line and its column, with no document offsets at all. That is not a
    # shortcut: an opener with a `]]` on some *later* line is genuinely
    # unclosed as far as burl's grammar is concerned, and a scan that
    # looked past the newline to find that `]]` would report the link
    # closed and silently refuse to offer the dropdown for it.
    #
    # ## ASCII only, deliberately
    #
    # Same constraint `footer.cr` and `find.cr` both document at length:
    # the atlas bakes only `Fonts::CODEPOINTS`. A `…` or a `›` is in it
    # now, and the row labels stay ASCII for `footer.cr`'s reason, so the
    # path separator below is ` / `.
    module LinkPicker
      # How much may be typed after `[[` before this stops looking like a
      # link target being written.
      #
      # Not a safety valve -- the scan is bounded by one line either way
      # -- but a behaviour: a paragraph that happens to contain a literal
      # `[[` early on would otherwise leave the dropdown open, and
      # re-querying, for every remaining keystroke on that line. 64
      # characters is far past any real note title, and prose escapes it
      # within a few words.
      MAX_QUERY = 64

      # Rows offered at once. Small on purpose: this list floats over the
      # text being written, so it is a suggestion strip rather than the
      # find panel's full-column result list, and every row it draws is a
      # row of the user's own paragraph it is covering up.
      DEFAULT_LIMIT = 8

      # How many rows `search_titles_like` is asked for per row shown --
      # see `.rank`, which re-orders them, and which is why more are
      # fetched than are displayed.
      OVERFETCH = 4

      # ` / ` between a candidate's ancestors. See the ASCII note above
      # for why this is not `›`.
      PATH_SEPARATOR = " / "

      # How far a path is followed before giving up. The tree cannot
      # cycle (`Notes#would_cycle?` enforces that before a move), so this
      # is less a cycle guard than a refusal to hang on a `.burl` that has
      # been corrupted into one by hand.
      MAX_PATH_DEPTH = 32

      # An unclosed `[[` the caret is sitting inside: where its first `[`
      # is, as a **column in that line**, and everything typed between the
      # opener and the caret.
      #
      # Columns, not document offsets, because that is what
      # `TextEditor::Pos` already speaks and what the insertion has to
      # delete backwards over. See the class comment on why the question
      # is line-local at all.
      record Opening, start : Int32, query : String do
        # Characters between the opener's first `[` and the caret --
        # exactly what has to be removed to replace the half-typed link
        # with a whole one.
        def size : Int32
          WikiLinks::OPEN.size + query.size
        end
      end

      # The unclosed `[[` at column `col` of `line`, or nil.
      #
      # The scan is `WikiLinks.extract`'s: a complete `[[...]]` is
      # stepped over whole (so its own opener can never be reported, and
      # a caret *inside* a finished link is not "an open `[[`" -- that
      # link is already written, and re-offering the dropdown for it
      # would fight the person editing its text), and an unclosed opener
      # steps forward by two exactly as `extract` does.
      #
      # The two do not always agree about where a link *starts* -- since
      # ticket #61 `extract` pairs a `]]` with the last unclosed opener
      # before it, so it reads `[[a [[b]]` as a link at the second
      # opener while this scan steps from the first straight past the
      # `]]`. That costs nothing, because the property this module needs
      # is narrower than agreement: an opener is only offered when there
      # is *no* `]]` after it on the line, and with no closer `extract`
      # cannot make a link there under either rule. So a `[[` the
      # dropdown completes is never one `extract` considers spoken for.
      #
      # The *last* unclosed opener at or before the caret wins, which is
      # what makes two openers on one line behave: in
      # `[[Done]] and [[hal`, the first is complete and skipped and the
      # second is the one being typed; in `[[a [[b`, neither is complete
      # and the caret is inside the second.
      def self.opening(line : String, col : Int32) : Opening?
        chars = line.chars
        col = col.clamp(0, chars.size)
        return nil unless start = last_unclosed_opener(chars, col)
        query = chars[(start + WikiLinks::OPEN.size)...col].join
        return nil if query.size > MAX_QUERY
        # A `|` means the target half is finished and a *label* is being
        # written (`WikiLinks.parse` splits on the first one). There is
        # nothing left for the dropdown to complete, and it must not
        # replace a label the user has started with a target.
        return nil if query.includes?('|')
        Opening.new(start, query)
      end

      # The column of the last `[[` on this line that is unclosed and
      # begins at or before `col - 2`, or nil.
      private def self.last_unclosed_opener(chars : Array(Char), col : Int32) : Int32?
        found = nil.as(Int32?)
        i = 0
        while i < chars.size - 1
          unless chars[i] == '[' && chars[i + 1] == '['
            i += 1
            next
          end
          if close = closing_index(chars, i + WikiLinks::OPEN.size)
            # A complete link: stepped over exactly as `extract` steps
            # over it, brackets included.
            i = close + WikiLinks::CLOSE.size
            next
          end
          # An unclosed opener. Only a caret at or past its second `[` is
          # *inside* it -- a caret between the two brackets has not typed
          # an opener yet, it has typed one square bracket.
          found = i if i + WikiLinks::OPEN.size <= col
          i += WikiLinks::OPEN.size
        end
        found
      end

      # Where the `]]` closing an opener is, or nil for none on this
      # line. No newline check, unlike `WikiLinks.extract`'s inner loop:
      # `line` is one line by construction, which is the whole reason
      # this module takes one.
      private def self.closing_index(chars : Array(Char), from : Int32) : Int32?
        j = from
        while j < chars.size - 1
          return j if chars[j] == ']' && chars[j + 1] == ']'
          j += 1
        end
        nil
      end

      # One note the dropdown can insert. `stable_id` is what actually
      # gets written (ADR-0016 part 2: the id is authoritative, the text
      # is presentation), `path` is the ancestor trail that tells two
      # same-titled notes apart, and `id` is here so a caller can tell
      # one candidate from another without comparing titles.
      record Candidate,
        id : Int64,
        title : String,
        stable_id : String,
        path : String,
        # Whether the note this candidate names is archived (#538).
        #
        # The picker **always** shows archived notes and offers no way to
        # turn them off, which is why the label is load-bearing here and
        # optional in search: a person composing a link cannot opt out of
        # being offered settled notes, so they have to be able to see
        # which ones they are.
        #
        # `LinkPicker.rank` already received this flag and deliberately
        # does **not** reorder on it -- an archived note is one you can
        # still mean, and burying it is the isolation the ruling is
        # against. Ranking and labelling are separate decisions and this
        # is the second one; the flag reached `rank` and was dropped
        # before it reached a row.
        archived : Bool

      # One drawable row. `candidate_index` is nil for the create-on-miss
      # row, which is the same flattening `Find::Row` does for its section
      # headers: one array, one row grid, one hit test and one selection
      # index, rather than a list plus a special last row that every one
      # of those would have to remember about.
      record Row, text : String, detail : String, candidate_index : Int32?,
        archived : Bool

      # Everything one query produced. `create_title` is the title the
      # create row would make, and is nil exactly when a note already
      # carries that title.
      record Results,
        candidates : Array(Candidate),
        rows : Array(Row),
        create_title : String? do
        def empty? : Bool
          rows.empty?
        end

        # The candidate at drawable row `index`, or nil when that row is
        # the create row (or does not exist).
        def candidate_at(index : Int32) : Candidate?
          return nil unless row = rows[index]?
          return nil unless ci = row.candidate_index
          candidates[ci]?
        end
      end

      EMPTY = Results.new(candidates: [] of Candidate, rows: [] of Row, create_title: nil)

      # What the create row says. A verb, because it is the one row here
      # that *does* something to the database rather than naming
      # something already in it.
      def self.create_label(title : String) : String
        "Create note \"#{title}\""
      end

      # Candidates for `query`, ranked, plus the create row when nothing
      # already carries that exact title.
      #
      # `all` is every note, which the app is already holding
      # (`TreeView#items`, refreshed from `Notes#all` on every structural
      # change and by `App#detect_external_change!`). It is passed in
      # rather than queried for because a second full read per keystroke
      # would be the most expensive thing in this method by an order of
      # magnitude, and it would be a *staler* read than the tree the same
      # frame is drawing from. It supplies the two things
      # `Notes#search_titles_like` cannot: the `stable_id` that gets
      # written into the link, and the ancestor path that disambiguates
      # duplicate titles.
      #
      # **Two queries per keystroke, and they are different questions.**
      # `search_titles_like` is "what could this become"; `resolve_title`
      # is "does this already exist", and the second cannot be read off
      # the first -- the substring search is `LIMIT`ed and ordered by
      # title, so an exact match can legitimately fall outside the rows
      # that came back, and offering to create a note that already exists
      # is the one wrong answer that row can give. `resolve_title` is
      # also `= :title COLLATE NOCASE`, which is what
      # `notes_title_nocase_idx` (added for this ticket) turns from a scan
      # of every note in the file into an index lookup.
      def self.run(notes : Burl::Notes, all : Array(Burl::Note), query : String,
                   limit : Int32 = DEFAULT_LIMIT) : Results
        # Folded as `Notes#create` will store it (plan 285, BUG NULTITLE),
        # before it is searched for, resolved or offered: "Foo<BEL>" finds
        # the "Foo" that exists rather than offering to create a second
        # one, and a query of control characters alone is empty, so it has
        # no create row to offer a title that would be refused.
        text = Burl::Notes.fold_title(query.strip)
        return EMPTY if text.empty?
        by_id = {} of Int64 => Burl::Note
        all.each { |note| by_id[note.id] = note }
        # **`include_archived: true`, and it is the one caller of this
        # method that asks (#538).** Search excludes archived notes
        # unless a query opts in; this is not search. The drawer
        # answers *"where is this word"* and a picker answers *"which
        # note do I mean"* -- and an archived note is still one you can
        # mean. Paul ruled that linking and traversing to archived
        # notes keeps working, and a completion list that cannot offer
        # one is the first place that would quietly stop being true.
        #
        # Explicit rather than achieved by leaving a default alone, so
        # the exception is greppable: this method's other callers are
        # `burl_search`'s titles mode and the app's Find, and both of
        # those are search.
        #
        # **And because it asks, it must also label**: the picker is the
        # one surface that shows archived notes with no way to turn them
        # off, so a person composing a link has to be able to see which
        # rows are settled. Those two facts are one decision and live
        # one line apart on purpose.
        candidates = rank(notes.search_titles_like(text, limit * OVERFETCH,
          include_archived: true), text)
          # The third element is the archived flag `rank` already carries
          # (#538). Taken from the tuple rather than re-read off
          # `by_id[id].archived?`, which would be a second source for one
          # fact: the title search is what carries it, and two readings
          # of one column are two things that can disagree.
          .compact_map do |(id, title, archived)|
            # A hit with no row in `all` is a note created since the tree
            # was last refreshed. Skipped rather than shown without an
            # id: there would be nothing to bind the link to, and an
            # unbound link is the state this whole feature exists to stop
            # producing.
            next unless note = by_id[id]?
            Candidate.new(id: id, title: title, stable_id: note.stable_id,
              path: path_of(note, by_id), archived: archived)
          end.first(limit)
        create = notes.resolve_title(text) ? nil : text
        Results.new(candidates: candidates, rows: build_rows(candidates, create),
          create_title: create)
      end

      private def self.build_rows(candidates : Array(Candidate), create : String?) : Array(Row)
        rows = [] of Row
        candidates.each_with_index do |candidate, i|
          rows << Row.new(text: candidate.title, detail: candidate.path,
            candidate_index: i, archived: candidate.archived)
        end
        # Last, never first: the common case is picking a note that
        # exists, and a create row above the matches would be the row
        # Enter lands on by default -- which would make the *fast* path
        # "type three letters, press Enter, get a new empty note called
        # `not`".
        # The create row is an offer rather than a match, so it names no
        # note and cannot be archived -- `false` here is that fact, not a
        # placeholder.
        rows << Row.new(text: create_label(create), detail: "",
          candidate_index: nil, archived: false) if create
        rows
      end

      # Exact title first, then titles starting with the query, then the
      # rest, each group in the order SQLite returned them (`ORDER BY
      # title`).
      #
      # A heuristic applied *after* a `LIMIT`, which
      # `Notes#search_titles_like`'s own comment rightly warns about -- so
      # it is handed four times as many rows as it will show, and the
      # honest statement of what that buys is: for a query matching more
      # than `limit * OVERFETCH` titles, a prefix match alphabetically
      # past the last of them is not seen. That is a ranking miss on a
      # very common substring, not a wrong answer, and the fix if it ever
      # matters is a ranked query in the backend rather than more
      # over-fetching here.
      #
      # `sort_by` rather than a three-pass partition because Crystal's
      # sort is stable, so equal keys keep the query's own ordering --
      # which is where the alphabetical half of this ranking comes from.
      # The 3-tuple since #538: a title search now carries whether the
      # note is archived, and this reorders rows without reading it.
      # The picker deliberately ranks archived notes exactly like live
      # ones -- an archived note is a note you can still mean, and
      # burying it in a completion list is the isolation Paul ruled
      # against.
      #
      # **Two folds, on purpose, and named apart (#393).** "Exact" is the
      # question resolution answers -- would a `[[link]]` with this text
      # reach this note -- so it is `LinkIdentity.same_target?`, the
      # ASCII-only fold, and the exact row cannot disagree with the create
      # row below it. "Starts with" is a search question (what could this
      # become), and a Unicode lowercase reads better there.
      #
      # Measured 2026-10-05: through `#run` the two never disagree on the
      # exact row, because `search_titles_like` is SQLite `LIKE`, itself
      # ASCII-only -- `'École' LIKE '%école%'` is 0, so `École` is never a
      # candidate for `école`. The shared rule is here anyway: it is what
      # the row claims, and it keeps holding if that prefilter changes.
      private def self.rank(hits : Array({Int64, String, Bool}),
                            query : String) : Array({Int64, String, Bool})
        search_fold = query.downcase
        hits.sort_by do |(_, title)|
          if Burl::LinkIdentity.same_target?(title, query)
            0
          elsif title.downcase.starts_with?(search_fold)
            1
          else
            2
          end
        end
      end

      # What marks a path that has had elements dropped off its front.
      # `...`, not `…`, for the reason the ASCII note in the class comment
      # gives.
      ELLIPSIS = "..."

      # What an archived candidate is labelled with (#538).
      #
      # A word rather than a glyph: the atlas bakes only
      # `Fonts::CODEPOINTS`, so most symbols draw as `?` -- the same
      # constraint `SearchResults.dropped_text` states. And a word needs no
      # key: a person meeting this popup for the first time is told what
      # the row is, not shown a mark to decode.
      #
      # Lower case, unlike the search band's `Archived (3)`, because that
      # is a heading over a group and this is an adjective on one row.
      ARCHIVED_MARKER = "archived"

      # `Welcome / Examples` shortened from the **left** until it fits
      # `max_px`, keeping the elements nearest the note and marking the
      # dropped ones.
      #
      # From the left because the useful half of a path is its tail: two
      # same-titled notes are told apart by their immediate parents far
      # more often than by the root they share, and truncating from the
      # right would drop exactly the element that distinguishes them
      # while keeping the one they have in common. `Footer.truncate` cuts
      # the other way for the same reason inverted -- a file path is
      # identified by its end, a *breadcrumb* by how far down it goes.
      #
      # Takes a measuring block rather than a character budget, exactly as
      # `Footer.truncate` does and for the same reason: the font is
      # proportional and its size is a setting, so no character count is
      # right for two font sizes.
      #
      # Returns `""` when not even the last element fits -- at which point
      # the caller should draw nothing, because one element of a path with
      # no marker saying it is one is worse than no path at all.
      def self.fit_path(path : String, max_px : Int32, & : String -> Int32) : String
        return "" if path.empty?
        return path if yield(path) <= max_px
        parts = path.split(PATH_SEPARATOR)
        (1...parts.size).each do |dropped|
          shortened = "#{ELLIPSIS}#{PATH_SEPARATOR}#{parts[dropped..].join(PATH_SEPARATOR)}"
          return shortened if yield(shortened) <= max_px
        end
        ""
      end

      # A note's ancestors, root first, joined -- "Projects / burl" for a
      # note two levels down, and empty for a root note.
      #
      # The note's own title is deliberately absent: it is already the
      # row's main text, and repeating it as the last path element would
      # make every row say its title twice.
      private def self.path_of(note : Burl::Note, by_id : Hash(Int64, Burl::Note)) : String
        parts = [] of String
        current = note
        depth = 0
        while (parent_id = current.parent_id) && depth < MAX_PATH_DEPTH
          break unless parent = by_id[parent_id]?
          parts.unshift(parent.title)
          current = parent
          depth += 1
        end
        parts.join(PATH_SEPARATOR)
      end

      # The bound link a chosen candidate becomes: `[[Text::<32 hex>]]`,
      # per the grammar in `WikiLinks` (ticket #43).
      #
      # Bound at the moment of authoring, which is the entire point of
      # having a picker at all -- nobody types a 32-character identifier,
      # so this is the only thing in burl that can produce a correct one
      # while a person is writing. It also retires
      # `Notes#resync_referrers!`'s workflow for links made this way: the
      # id is known *now*, so the link is never dangling and there is
      # nothing to re-resolve later.
      #
      # The text half is sanitised, and only the text half. `|`, `[` and
      # `]` are the three characters that would end the link somewhere
      # other than where it ends -- a title containing `]]` would truncate
      # the link *before* its own id and produce exactly the unbound,
      # half-written link this feature exists to prevent. ADR-0016 part 2
      # is what makes dropping them from the text safe rather than lossy:
      # the id is authoritative and the text is presentation, so the link
      # still resolves to precisely this note, and a rename was never
      # going to keep the text in step anyway.
      def self.insertion(candidate : Candidate) : String
        "#{WikiLinks::OPEN}#{link_text(candidate.title)}" \
        "#{WikiLinks::ID_SEPARATOR}#{candidate.stable_id}#{WikiLinks::CLOSE}"
      end

      # Public for `NoteRef.embed` (plan 188 slice 4), which writes the
      # same text half for a line embed and must not grow a second
      # opinion about which characters end a link.
      def self.link_text(title : String) : String
        cleaned = title.gsub(/[\[\]|]/, "").strip
        # A title made entirely of those characters would leave nothing at
        # all, and `[[::<id>]]` is deliberately *not* a link (`WikiLinks`'
        # class comment: the text half is required, and degrading to
        # literal prose beats a link only burl can read). A placeholder
        # keeps it a link; there is no rendering of such a title that is
        # both faithful and legal.
        cleaned.empty? ? "note" : cleaned
      end
    end
  end
end
