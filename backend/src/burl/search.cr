require "./blocks"
require "./notes"
require "./search_query"
require "./task_write"
require "./tasks"

# The search engine: a `Query` and a `Burl::Notes` in, a result
# *document* out.
#
# #491 put this in `ui/` on `find.cr`'s precedent -- raylib-free, so
# ordinary specs cover it rather than a photograph of a window -- and
# it is in `backend/` because that precedent turned out to be the
# wrong one (Paul via the coordinator, 2026-09-10). `find.cr` ranks
# notes for a UI panel; this answers a query over a database, and it
# touches `Notes`, `Tasks`, `Blocks` and `Regex` and nothing else.
#
# **The argument that settled it is a wall rather than a preference.**
# `burl_search` already exists in the MCP surface with modes
# `text`/`regexp`/`titles`, and the infix finding below says the
# FTS-backed answer to that question is silently lossy. If this engine
# is the better one, the MCP tool wants it -- and an engine in `ui/`
# cannot be reached from `backend/` at all. Moved while the only
# consumer was a spec, which was the last cheap day for it.
#
# What the specs are still for is unchanged, and is why none of this
# is a golden: the grouping into per-note sections, the context lines
# around a hit, and the three widenings a hitless search offers are
# the whole feature, and a picture can only ever show that some rows
# appeared.
#
# ## This does not use FTS, and that is a decision rather than an
# ## oversight
#
# Note 81 section 9 says "regex is a full scan, FTS is indexed, and the
# kind filter chooses between them", and #491 repeats it. Building
# against it does not work, and the reason is one line long:
#
#     query "qli" must find the note whose body says "sqlite"
#
# A substring search is an *infix* question and FTS5 indexes tokens, so
# `notes_fts` cannot answer it. FTS is therefore not a superset of the
# predicate this engine implements, and using it to shortlist
# candidates would silently drop hits -- the worst available failure,
# because a search that quietly misses looks exactly like a search that
# found everything. Measured, not reasoned: `search_spec.cr`'s "finds a
# hit FTS cannot see" pins it.
#
# The deeper reason the section-9 framing does not fit is that **a
# document view needs line-level truth and FTS answers at note level**.
# Even where FTS agrees about which notes match, it cannot say which
# *line* did, because its answer is over a tokenised index of the whole
# body; resolving lines means scanning the body anyway. Two matchers
# would then have to agree, and where they disagreed a note would
# appear with a header and no lines under it.
#
# So there is one predicate, it is Crystal's, and it decides both which
# notes are hits and which lines are. What section 9's cost note is
# still right about is that both modes are full scans; what it is wrong
# about is that one of them was not. `Notes#search`'s indexed, ranked,
# title-weighted FTS keeps its consumer -- `Find`, the title quick-jump
# section 14 Q6 deliberately keeps -- and the two surfaces divide by
# question rather than by engine: Find ranks notes, Search greps lines.
#
# ## The cost, measured rather than assumed
#
# `search_corpus.cr` builds notebooks at sizes `burl.burl` cannot
# reach (#491: "59 notes is not a size test") and `search_size_spec.cr`
# asserts correctness at every one of them against a brute-force
# reference. It deliberately **asserts no timings**: this box runs
# several `nix flake check`s at once by design, and a wall-clock
# assertion here would be a coin toss exactly when the machine is
# busiest. It prints what it measured instead.
module Burl
  # :ditto:
  #
  # The engine half, reopening the module `search_query.cr` opens.
  # One module and two files: what a query *is* has no dependencies
  # and travels into the merkle, and what running one *means* needs
  # `Notes`, `Tasks` and `Blocks`. Splitting the files is what keeps
  # the first of those provable (`search_query_spec.cr` reads the file
  # and fails on a `require`); putting them in one module is what
  # keeps a consumer writing one name.
  module Search
    # Where a match sits inside a line, in **characters** -- not
    # bytes, because what draws this measures text in glyphs.
    #
    # It is carried rather than recomputed on the drawing side, and
    # that is the point: note 81 section 2's third structural fact is
    # that results are a document, and a consumer must be able to
    # tell a hit row from a context row, and box the match inside it,
    # **without re-running the match**. A model that made it re-check
    # the text would have quietly become a hit list with extra
    # fields.
    record Span, start : Int32, size : Int32 do
      def finish : Int32
        start + size
      end

      def to_range : Range(Int32, Int32)
        start...finish
      end
    end

    # The one text predicate, for both `Match` modes.
    #
    # Both are a `Regex`, which is not a shortcut -- it is what makes
    # the two modes the *same* matcher with a different pattern, so a
    # span means the same thing in each and there is one place where
    # "what counts as a match" is decided.
    #
    # `Match::Text` escapes the query and matches caselessly;
    # `Match::Regexp` compiles it as written and is case-sensitive.
    # That asymmetry is inherited rather than invented: it is exactly
    # the split `find.cr` already ships (`search_titles_like` folds
    # case, `search_regexp` does not), and PCRE2's caseless matching
    # is what a person means by "case-insensitive" far better than
    # SQLite's LIKE, which folds ASCII only. **The consequence is
    # that a scoped and an unscoped search agree with each other**,
    # which is the property that would have been lost by mirroring
    # SQLite so that a SQL prefilter could be trusted.
    #
    # Whether the drawer should offer a `case` toggle at all is
    # undecided -- section 2's reference has one and section 3 did
    # not adopt it. Raised rather than guessed.
    struct Matcher
      getter regex : Regex

      def initialize(@regex : Regex)
      end

      # The matcher for a query, or nil when the query has no text
      # predicate at all (a chips-only search).
      #
      # Returns nil for an uncompilable pattern too, which callers
      # never see: `Search.run` refuses such a query outright, ahead
      # of this, because section 11 item 7 says nothing runs.
      def self.build(query : Query) : Matcher?
        return nil unless query.text?
        case query.match
        in Match::Text
          Matcher.new(Regex.new(Regex.escape(query.text), query.regex_options))
        in Match::Regexp
          pattern = query.pattern
          pattern ? Matcher.new(pattern) : nil
        end
      end

      # Every place this matches in `text`, left to right.
      #
      # **Zero-width matches are not hits.** A pattern like `a*` or
      # `^` matches at every position and boxes nothing, so a line
      # that only ever matched emptily is reported as no match at
      # all. That is a rule rather than an omission: a hit row exists
      # to show somebody where the thing they searched for is, and
      # there is nowhere to point.
      def spans(text : String) : Array(Span)
        found = [] of Span
        text.scan(@regex) do |match|
          b = match.begin(0)
          e = match.end(0)
          next unless b && e && e > b
          found << Span.new(start: b, size: e - b)
        end
        found
      end

      def matches?(text : String) : Bool
        !spans(text).empty?
      end
    end

    # One line of one section of the result document.
    #
    # `number` is the **zero-based** index into `Blocks.split(body)`,
    # which is the `{note_id, line}` address every task tool in this
    # codebase uses and the one the MCP schemas call "zero-based". A
    # document prints `#display_number`; nothing else should add one.
    #
    # `reasons` is which of the query's kinds produced this hit, and
    # it is empty for a context line -- so `#hit?` is derived from it
    # rather than stored beside it, and the two cannot disagree.
    # Carrying the kinds rather than a bare boolean costs nothing and
    # answers the question a lens actually asks: a `Tasks` hit
    # rendered through the calendar lens is a task, and a `Body` hit
    # on the same line is not.
    record Line,
      number : Int32,
      text : String,
      reasons : Array(Kind),
      spans : Array(Span) do
      def hit? : Bool
        !reasons.empty?
      end

      # What a document prints beside the line -- one-based, the way
      # section 2's reference writes `12:`.
      def display_number : Int32
        number + 1
      end
    end

    # One note's worth of the document: its identity, whether the
    # title itself matched, and the hit and context lines in body
    # order.
    #
    # `stable_id` rides along beside `note_id` because a consumer
    # that holds this across a drain needs the identity that travels
    # -- the same argument `Place` makes on the query side.
    #
    # A section exists because *something* in the note matched. A
    # title-only hit is a section with no lines, which is correct
    # rather than empty: the note is the hit.
    record Section,
      note_id : Int64,
      stable_id : String,
      title : String,
      title_hit : Bool,
      title_spans : Array(Span),
      # Whether the note this section is about is archived (#538).
      #
      # **A flag on the row rather than a second collection**, and that
      # is the decision rather than an implementation detail: archived
      # notes are *returned*, not filtered out, because Paul's framing
      # is that an archived note is data -- a compacted fact, settled
      # rather than hidden. What changes is how it is *presented*: live
      # results lead, archived ones follow as a distinct labelled
      # group, and both the app and the MCP section on this one field.
      #
      # A caller that ignores it gets everything, which is what the
      # `[[` picker and every traversal path want. A caller that reads
      # it can group. Neither has to consume two collections or learn a
      # second response shape the day a filter arrives.
      archived : Bool,
      lines : Array(Line) do
      def hit_lines : Array(Line)
        lines.select(&.hit?)
      end

      # These lines with the hit lines numbered in `dropped` left out,
      # and the context lines that were there only for them -- a context
      # line stays when a kept hit is within `reach` of it. With nothing
      # dropped it is `lines` itself, so a caller that drops nothing
      # gets the engine's rows exactly. burl-mcp's search answer uses it
      # to withhold the completed tasks its task lists withheld (plan
      # 284, from #539).
      def lines_without(dropped : Set(Int32)?, reach : Int32) : Array(Line)
        return lines unless dropped
        kept = hit_lines.reject { |line| dropped.includes?(line.number) }
        return lines if kept.size == hit_lines.size
        lines.select do |line|
          line.hit? ? kept.includes?(line) : kept.any? { |hit| (hit.number - line.number).abs <= reach }
        end
      end

      # Hits in this note: the title, if it matched, plus one per hit
      # *line*.
      #
      # Lines, not matches -- a line holding the word twice is one
      # row in the document, and a count that said two would disagree
      # with what is on the screen it labels. The spans are still
      # there for anybody who wants the other number.
      def hit_count : Int32
        (title_hit ? 1 : 0) + hit_lines.size
      end
    end

    # Why a scope entry contributed nothing. One member today; an
    # enum rather than a `String` so a consumer can branch on it and
    # so adding a second reason is a compile error at every reader.
    enum SkipReason
      # The stable id names no note in this database -- section 11
      # item 7's deleted subtree. Not an error: the search runs on
      # whatever is left and says what it could not look at.
      Missing
    end

    # A scope entry that could not be resolved, and which side of the
    # scope it was on.
    record Skip, stable_id : String, exclude : Bool, reason : SkipReason

    # Which filter a widening relaxes. An enum, not just the label,
    # so the drawer can bind an action to "apply this widening"
    # without parsing English back into a query.
    enum WideningKind
      DropScope
      AllKinds
      DropTags
      LiteralText
    end

    # One way out of a hitless search: a relaxed `Query`, the
    # sentence offering it, and **how many hits it would actually
    # find**.
    #
    # The count is measured by running the widened query, not
    # estimated, which is what makes this an offer rather than a
    # guess. It is also why only widenings that find something are
    # ever returned: "try searching everywhere (0)" is a worse answer
    # than saying nothing.
    record Widening, kind : WideningKind, label : String, query : Query, hit_count : Int32

    # Section 11 item 7: "no hits ... names the three nearest
    # widenings".
    MAX_WIDENINGS = 3

    # `Notes#subtree` takes a depth and this is "all of it". A third
    # copy of the sentinel `EditController` and `MCP::Tools` each
    # keep (the latter documents doing exactly this), rather than a
    # reach into either: `EditController` is the UI's write path and
    # `MCP::Tools` is in the backend shard, and depending on either
    # to say "unbounded" would be a dependency bought for a literal.
    UNBOUNDED_DEPTH = 1_000_000

    # Everything one search produced.
    #
    # `searched` and `total` are the two numbers section 2's header
    # sentence is made of ("Searching 3 files for..."), and they are
    # facts about the run rather than strings, so a consumer that
    # wants to say it differently can.
    record Document,
      query : Query,
      sections : Array(Section),
      skipped : Array(Skip),
      error : String?,
      widenings : Array(Widening),
      searched : Int32,
      total : Int32 do
      def hit_count : Int32
        sections.sum(&.hit_count)
      end

      def note_count : Int32
        sections.size
      end

      # Should a reader draw the archived band -- the labelled group
      # that separates archived matches from the live ones (#538)?
      #
      # **A fact about the answer rather than a rule two layers agree
      # to keep in step.** The app draws its band off this and the MCP
      # groups off the same predicate, so neither has to know what a
      # clause key is. A shared rule between two lanes rots the first
      # time either side moves; a shared fact on a document both
      # already hold cannot.
      #
      # Both halves are live now. Archived notes are excluded unless
      # the query opted in, so `sections.any?(&.archived)` alone would
      # be true only when the query asked -- but only *incidentally*,
      # and a reader cannot tell an incidental truth from a stated one.
      # The conjunct says which condition is doing the work, and it
      # stays correct if the engine ever returns an archived row for a
      # reason nobody has thought of yet.
      #
      # An earlier build wrote the second half alone, deliberately,
      # because nothing could then produce "opted in" and a conjunct
      # that is always true is a guard no example can witness. That is
      # no longer the case, and the arm that proves it is the one which
      # could not be written then: opted in, archived sections present,
      # and this `false` -- see `archive_search_spec.cr`.
      def archived_band? : Bool
        query.include_archived? && sections.any?(&.archived)
      end

      # Did the query run and find nothing? Distinct from `#failed?`
      # and from a query that was never runnable -- three states, the
      # same three `Find.empty_text` separates and for the same
      # reason.
      def empty? : Bool
        error.nil? && query.runnable? && sections.empty?
      end

      def failed? : Bool
        !error.nil?
      end

      # The document's own header line, or nil when there is nothing
      # to head -- a refused query or one nobody has finished typing.
      #
      # ASCII only. A constraint this shard does not have and its
      # consumer does: the UI's atlas bakes only `Fonts::CODEPOINTS`, and
      # `ui/src/burl_ui/footer.cr` says at length why burl's own strings
      # stay ASCII even where the atlas now carries the glyph (`·` and `“`
      # both draw since the charset widened; a codepoint outside it draws
      # as `?`). Honoured here rather than left to the drawer because it is
      # a property of the *string*, and a caller cannot fix one it was
      # handed. `search_spec.cr` asserts it.
      def header : String?
        return nil if failed? || !query.runnable?
        # The Conflicts view: its own count, or none above its empty state.
        return (sections.empty? ? nil : conflicts_header) if query.conflicts_only?
        noun = total == 1 ? "note" : "notes"
        where = query.scoped? ? "#{searched} of #{total} #{noun}" : "#{total} #{noun}"
        suffix = query.match.regexp? ? " (regex)" : ""
        "Searching #{where} for #{Document.subject(query)}#{suffix}"
      end

      private def conflicts_header : String
        # The Conflicts view's header (plan 2052 S7, REVIEW 2055 item 2):
        # how many lines owe an answer, in how many notes, and the order.
        # Inside the body, not above it: `crystal docs` fails to parse a
        # comment over a `private def` inside a `record` block
        # ("unexpected token: NEWLINE"), where the compiler takes it.
        lines = sections.sum { |section| section.hit_lines.size }
        notes = sections.size
        "#{lines} #{lines == 1 ? "line" : "lines"} in #{notes} #{notes == 1 ? "note" : "notes"} - newest first"
      end

      # What the header says the search is *for*: the quoted text,
      # the chips, or both.
      def self.subject(query : Query) : String
        parts = [] of String
        parts << query.text.inspect if query.text?
        # **Every chip, not only the tags** (#507). This comment has
        # said "the chips" since #491 and the line read `query.tags`,
        # which was the same set until `Term` became
        # `Tag | Pair | Priority`. A person filtering on `ike:sched`
        # then read a header claiming to search for their text alone.
        #
        # No existing scenario moves: for a tag-only query `#terms` and
        # `#tags` are the same values in the same order, because `tags`
        # is `terms.compact_map` over the identical groups.
        query.terms.each { |term| parts << (term.exclude ? "-#{term.label}" : term.label) }
        # The questions kind alone is a search with neither (plan 369),
        # and "Searching 6 notes for " with nothing after it says less
        # than the toggle did. It names the kind, as the toggle does.
        parts << "questions" if parts.empty? && query.kinds.includes?(Kind::Questions)
        parts << "conflicts" if parts.empty? && query.kinds.includes?(Kind::Conflicts)
        parts.join(" ")
      end

      # What the list says when it has nothing to list, and nil when
      # it should say nothing at all.
      #
      # Three outcomes, exactly as `Find.empty_text` argues: a query
      # nobody has finished is not an answer, a refused pattern is
      # the engine declining, and no hits is a result. Collapsing the
      # middle one would make a half-typed regex look like a correct
      # search for something that is not there.
      #
      # The refusal returns **the reason**, not "bad pattern": section
      # 11 item 7 puts it "where the scope hint sat" in a full-width
      # drawer, which has room for it -- unlike `find.cr`'s 158px
      # column, which is why that one is two words.
      # The Conflicts view with nothing owed (frame cl-2b-empty).
      CONFLICTS_EMPTY = "Nothing to answer. Every line in this file has one version; " \
                        "a line two writers change at once shows up here."

      def empty_text : String?
        if reason = error
          return reason
        end
        return nil unless query.runnable?
        return nil unless sections.empty?
        return CONFLICTS_EMPTY if query.conflicts_only?
        "no hits"
      end

      # What the search could not look at, or nil when it looked at
      # everything it was asked to. Section 11 item 7's "the header
      # says what was skipped".
      def skipped_text : String?
        return nil if skipped.empty?
        "#{skipped.size} scope#{skipped.size == 1 ? "" : "s"} skipped - not in this notebook"
      end
    end

    # Runs `query` against `notes` and builds the result document.
    #
    # The only entry point. A refused query returns a document with
    # `error` set and nothing else done -- section 11 item 7's
    # "nothing runs, no reference is created" -- and a hitless one
    # comes back carrying its widenings.
    def self.run(notes : Burl::Notes, query : Query) : Document
      if reason = query.pattern_error
        return Document.new(query: query, sections: [] of Section,
          skipped: [] of Skip, error: reason, widenings: [] of Widening,
          searched: 0, total: 0)
      end
      document = search(notes, query)
      # The Conflicts view offers no widening when nothing is owed:
      # nothing owed is the good answer, not a search that missed.
      return document unless document.empty?
      return document if query.conflicts_only?
      document.copy_with(widenings: widenings(notes, query))
    end

    # The search itself, with no widening pass -- which is what stops
    # `.widenings` below from recursing: it runs each candidate
    # through *this*, so a widened query that also finds nothing
    # cannot go looking for widenings of its own.
    private def self.search(notes : Burl::Notes, query : Query) : Document
      total = notes.count.to_i32
      return Document.new(query: query, sections: [] of Section,
        skipped: [] of Skip, error: nil, widenings: [] of Widening,
        searched: 0, total: total) unless query.runnable?

      candidates, skipped = in_scope(notes, query)
      matcher = Matcher.build(query)
      # Plan 2052 S5: the conflicted lines, read once, only when asked.
      conflicted = query.kinds.includes?(Kind::Conflicts) ? notes.write_conflict_lines : nil
      sections = [] of Section
      candidates.each do |note|
        if section = scan(note, query, matcher, conflicted.try(&.[note.id]?))
          sections << section
        end
      end
      # The Conflicts view lists the notes newest conflict first (plan 2052
      # S7); every other search keeps the tree's order. Archived notes stay
      # after the live ones, newest first among themselves, so the archived
      # band still follows the live results (CONFLICTLIST).
      if query.conflicts_only?
        newest = notes.write_conflict_newest
        sections.sort! do |a, b|
          by_band = (a.archived ? 1 : 0) <=> (b.archived ? 1 : 0)
          by_band.zero? ? (newest[b.note_id]? || "") <=> (newest[a.note_id]? || "") : by_band
        end
      end
      Document.new(query: query, sections: sections, skipped: skipped,
        error: nil, widenings: [] of Widening,
        searched: candidates.size, total: total)
    end

    # The notes this query is allowed to look at, and the scope
    # entries that named nothing.
    #
    # An empty include list means the whole notebook -- an
    # exclude-only scope is "everywhere but here", not "nowhere".
    #
    # Excludes are resolved to ids and subtracted rather than
    # filtered by ancestry per note, so an excluded subtree costs one
    # query and not one walk per candidate. Both sides tolerate an
    # unresolvable entry: it becomes a `Skip` and the search runs on
    # the rest, because section 11 item 7 makes a deleted scope a
    # state rather than a crash.
    private def self.in_scope(notes : Burl::Notes,
                              query : Query) : {Array(Burl::Note), Array(Skip)}
      skipped = [] of Skip

      included = nil.as(Array(Burl::Note)?)
      unless query.includes.empty?
        included = [] of Burl::Note
        seen = Set(Int64).new
        query.includes.each do |place|
          root = resolve(notes, place)
          unless root
            skipped << Skip.new(stable_id: place.stable_id, exclude: false,
              reason: SkipReason::Missing)
            next
          end
          ([root] + notes.subtree(root.id, UNBOUNDED_DEPTH)).each do |note|
            included << note if seen.add?(note.id)
          end
        end
      end

      excluded = Set(Int64).new
      query.excludes.each do |place|
        root = resolve(notes, place)
        unless root
          skipped << Skip.new(stable_id: place.stable_id, exclude: true,
            reason: SkipReason::Missing)
          next
        end
        excluded << root.id
        notes.subtree(root.id, UNBOUNDED_DEPTH).each { |note| excluded << note.id }
      end

      candidates = included || notes.all
      candidates = candidates.reject { |note| excluded.includes?(note.id) } unless excluded.empty?
      # **Archived notes are excluded unless the query opted in
      # (#538).** A search that says nothing about archiving is asking
      # about live notes, and an archived note is a settled fact rather
      # than a hidden one -- reachable by link, by traversal, by the
      # `[[` picker, and by this query the moment it asks.
      #
      # When it does ask, they come back **after** the live ones:
      # `Array#partition` is stable, so within each group the notebook
      # order `#all` produced is untouched and no existing ordering
      # assertion moves. That ordering is what lets the app draw one
      # band and the MCP emit one group off `Document#archived_band?`
      # rather than either re-deriving the split.
      #
      # Here rather than in `Notes#all`: `#all` feeds the tree, the
      # pickers and every selection surface, and an archived note is
      # still in the notebook. This is a statement about what a *query*
      # answers.
      # A deleted note is never a result, archived or not (ADR-0066).
      candidates = candidates.reject(&.deleted?)
      if query.include_archived?
        live, archived = candidates.partition { |note| !note.archived? }
        candidates = live + archived
      else
        candidates = candidates.reject(&.archived?)
      end
      {candidates, skipped}
    end

    private def self.resolve(notes : Burl::Notes, place : Place) : Burl::Note?
      id = notes.resolve_stable_id(place.stable_id)
      id ? notes.find(id) : nil
    end

    # One note, scanned against `query` exactly as `.run` scans each of
    # its candidates, for a caller that keeps its own answer per note: the
    # footer bell re-scans only the notes whose hash moved (plan 369 slice
    # 2), because the whole notebook took about 300 ms on burl.burl.
    # Choosing the notes -- places, the archived rule -- is the caller's.
    def self.scan_note(note : Burl::Note, query : Query) : Section?
      scan(note, query, Matcher.build(query))
    end

    # One note, scanned -- or nil when nothing in it matched.
    #
    # ## Chips restrict the search to task lines
    #
    # A tag chip is task-list vocabulary (`Burl::Tasks#all` takes
    # `project:` and `context:`), so a query carrying one is asking
    # about tasks and a title or a prose line cannot satisfy it. The
    # consequence is worth stating because it is visible: `"invoice"`
    # with a `+work` chip finds the tasks, not the note called
    # *Invoices*. A person who wanted the other thing removes the
    # chip, and the empty document offers exactly that as a widening.
    #
    # Note 81 does not decide this -- #364 says "compose a filter"
    # and section 11 item 10 lists `.chips` beside `.kinds` and
    # `.scope` without saying how they combine. Raised as an
    # interpretation rather than settled here.
    private def self.scan(note : Burl::Note, query : Query,
                          matcher : Matcher?, conflicted : Set(Int32)? = nil) : Section?
      lines = Burl::Blocks.split(note.body)
      chipped = !query.terms.empty?

      title_spans = [] of Span
      if !chipped && query.kinds.includes?(Kind::Titles) && matcher
        title_spans = matcher.spans(note.title)
      end

      hits = {} of Int32 => Array(Kind)
      spans = {} of Int32 => Array(Span)

      if !chipped && query.kinds.includes?(Kind::Body) && matcher
        lines.each_with_index do |text, index|
          found = matcher.spans(text)
          next if found.empty?
          record_hit(hits, spans, index, Kind::Body, found)
        end
      end

      asks = query.kinds.includes?(Kind::Questions)
      if (query.kinds.any?(&.task_line?) || asks) && Burl::Tasks.reads?(note.format)
        tasks = Burl::Tasks.of_body(note.id, note.title, note.body, note.format)
        scan_tasks(tasks, lines, query, matcher, hits, spans) if query.kinds.any?(&.task_line?)
        scan_questions(tasks, lines, query, matcher, hits, spans) if asks
      end
      scan_conflicts(conflicted, lines, matcher, hits, spans) if conflicted && !chipped

      return nil if title_spans.empty? && hits.empty?

      Section.new(note_id: note.id, stable_id: note.stable_id, title: note.title,
        title_hit: !title_spans.empty?, title_spans: title_spans,
        archived: note.archived?,
        lines: document_lines(lines, hits, spans, query.effective_context_lines))
    end

    # The task-line half: `Kind::Tasks` matches a task by its whole
    # line, `Kind::Tags` only by its `+project`/`@context` tokens.
    #
    # Both match against the **raw line as the document will draw
    # it**, not against `Task#text`, so a span lands where the glyph
    # is. The cost of that choice is honest and small: todo.txt
    # sigils are searchable, so `x ` finds every completed task. The
    # alternative -- matching the description and drawing the raw
    # line -- would put the boxes in the wrong place, which is the
    # one thing a document view must not do.
    #
    # A markdown task contributes vocabulary only once it is
    # *adopted* (#292, `Task#adopted?`): an untouched markdown note's
    # `+tokens` are words, and reading them as tags is exactly what
    # #273 refused. The same rule gates the chip filter, so a chip
    # can never match prose.
    private def self.scan_tasks(tasks : Array(Burl::Tasks::Task), lines : Array(String),
                                query : Query, matcher : Matcher?,
                                hits : Hash(Int32, Array(Kind)),
                                spans : Hash(Int32, Array(Span))) : Nil
      tasks.each do |task|
        vocabulary = task.adopted? ? task.sentinel_todo : nil
        next unless chips_pass?(query, vocabulary, nil)
        raw = lines[task.line]? || task.raw

        if query.kinds.includes?(Kind::Tasks) && matcher
          found = matcher.spans(raw)
          record_hit(hits, spans, task.line, Kind::Tasks, found) unless found.empty?
        end

        if (text_matcher = matcher) && query.kinds.includes?(Kind::Tags) && vocabulary
          found = [] of Span
          labels(vocabulary).each do |label|
            found.concat(occurrences(raw, label)) if text_matcher.matches?(label)
          end
          record_hit(hits, spans, task.line, Kind::Tags, found) unless found.empty?
        end

        # A chips-only query has no text predicate, so **passing the
        # chips is the match**. Without this the filter would narrow
        # a search nobody had typed and return nothing, which is
        # #119's "every task tagged +home" asked for and refused.
        #
        # It fires for an exclude-only chip row too ("every task not
        # tagged +work"), which is a legitimate search and one with
        # nothing to box -- so the hit carries no spans, and that is
        # the honest answer rather than a missing one.
        #
        # Only when there IS a chip (plan 369): the questions kind
        # makes a query with neither text nor chips runnable, and that
        # query lists questions, not every task in the notebook.
        if matcher.nil? && !query.terms.empty?
          # **Every chip, not only the tags** (#507), the third reader
          # of `query.tags` the `Term` union left behind. `#label` is
          # the literal text of all three members as a task line
          # writes them -- `+home`, `ike:sched`, `(B)` -- and
          # `#occurrences` is literal, so it locates each of them
          # without knowing which kind it is.
          found = query.terms.reject(&.exclude).flat_map { |term| occurrences(raw, term.label) }
          reason = query.kinds.includes?(Kind::Tags) ? Kind::Tags : Kind::Tasks
          record_hit(hits, spans, task.line, reason, found)
        end
      end
    end

    # The question half (plan 369, slice 1): a question's heading line,
    # under `Kind::Questions`.
    #
    # The questions are the ones `Burl::Tasks` already reads, because a
    # question is one task on its heading line (plan 308). Its state is
    # `.question_state` -- open, done or stale -- which is burl-md's reading
    # of the text as it stands, so a question answered in burl reads as
    # done the next time this runs, and one answered on another copy
    # reads as done once those lines arrive.
    #
    # Text matches the **title**, not the raw heading: `single` would
    # otherwise find every `{single}` question, and the result row
    # draws the title without its `##` and marker. The spans are
    # shifted to where the title sits in the raw line, which is what a
    # `Line`'s spans are measured against.
    #
    # With no text, every question that passes the chips is a hit with
    # nothing to box -- the questions kind alone is a search.
    # The state burl-md reads a question in, as the `?` chips name it.
    # Answered and invalid are both done (Paul, 2026-10-05, plan 308
    # Q5c); stale is its own state and never done (Paul, 2026-11-16,
    # plan 1303).
    def self.question_state(question : BurlMd::Question) : QuestionState
      case question.state
      in .unanswered?          then QuestionState::Open
      in .answered?, .invalid? then QuestionState::Done
      in .stale?               then QuestionState::Stale
      end
    end

    private def self.scan_questions(tasks : Array(Burl::Tasks::Task), lines : Array(String),
                                    query : Query, matcher : Matcher?,
                                    hits : Hash(Int32, Array(Kind)),
                                    spans : Hash(Int32, Array(Span))) : Nil
      tasks.each do |task|
        next unless asked = task.question
        # The heading's own +project and @context are its vocabulary
        # (`Task#sentinel_todo` parses the heading for a question), so
        # `?open +burl` finds the open questions that name +burl. With no
        # vocabulary a tag chip could never pass here, and beside ?open,
        # which narrows the whole result, it emptied every search (plan
        # 369 backlog Q2).
        next unless chips_pass?(query, task.sentinel_todo, question_state(asked.question))
        unless matcher
          record_hit(hits, spans, task.line, Kind::Questions, [] of Span)
          next
        end
        raw = lines[task.line]? || asked.raw
        title = asked.question.title
        at = raw.index(title) || next
        found = matcher.spans(title).map { |span| Span.new(start: span.start + at, size: span.size) }
        record_hit(hits, spans, task.line, Kind::Questions, found) unless found.empty?
      end
    end

    # The conflicts half (plan 2052 S5): each line of this note with an
    # unanswered write conflict, under `Kind::Conflicts`. With no text
    # every one is a hit with nothing to box, as with questions; with
    # text, only those whose line matches it. A line past the body's end
    # (a block the split did not produce) is skipped rather than raised.
    private def self.scan_conflicts(conflicted : Set(Int32), lines : Array(String), matcher : Matcher?,
                                    hits : Hash(Int32, Array(Kind)),
                                    spans : Hash(Int32, Array(Span))) : Nil
      conflicted.to_a.sort!.each do |index|
        text = lines[index]? || next
        unless matcher
          record_hit(hits, spans, index, Kind::Conflicts, [] of Span)
          next
        end
        found = matcher.spans(text)
        record_hit(hits, spans, index, Kind::Conflicts, found) unless found.empty?
      end
    end

    # Every `+project` and `@context` on a line, written the way it
    # appears in the text so `#occurrences` can find it there.
    private def self.labels(todo : Todotxt::TodoLine) : Array(String)
      todo.projects.map { |name| "+#{name}" } + todo.contexts.map { |name| "@#{name}" }
    end

    # Every place `needle` appears in `text`, as spans. Literal and
    # case-sensitive, unlike the query matcher, because the needle
    # here is a token this engine just read out of that very line --
    # it is locating something already known to be there, not
    # deciding whether it matches.
    private def self.occurrences(text : String, needle : String) : Array(Span)
      found = [] of Span
      return found if needle.empty?
      offset = 0
      while index = text.index(needle, offset)
        found << Span.new(start: index, size: needle.size)
        offset = index + needle.size
      end
      found
    end

    # Does this task satisfy the chip row?
    #
    # **AND across kinds, OR within a kind** (Paul, 2026-09-10).
    # Two `+project` chips widen each other; a `+project` and an
    # `@context` chip narrow each other. His reason is that it is
    # how todo.txt users already read the two sigils, and the
    # "refine-and-narrow" property survives where it matters:
    # reaching for a *different* sigil still narrows, while clicking
    # a second project reads as "also show me these", which is
    # #364's gesture.
    #
    # **The rule therefore depends on the sigil, not on the chip**,
    # and that asymmetry is the thing to leave alone. It looks like
    # an inconsistency and is not: `+home +garden` and `+home @phone`
    # are different questions, and a later reader who "fixes" this
    # into one combinator will silently change what half the chip
    # rows in the wild mean. Neither AND-everywhere nor OR-everywhere
    # was chosen; this was.
    #
    # **Exclusions do not OR, and cannot.** `-+home -+work` means
    # neither, so each exclusion rejects on its own. OR-ing them
    # would mean "reject only a task carrying both", which every
    # task with one tag would pass -- a filter that hides nothing is
    # not the gesture, and there is no reading of two crossed-out
    # chips that wants it.
    #
    # A task with no vocabulary -- an unadopted markdown line --
    # bears no tag, so it fails any include chip and passes every
    # exclude one, which is the answer `Burl::Tasks#all` gives for
    # the same input.
    #
    # `asked` is a question's state, one of three (`QuestionState`), and
    # nil on every line that is not being read as a question -- the same
    # shape as a task with no vocabulary: a `?open` chip fails it, so
    # `?open` narrows the whole result, task hits included (Paul,
    # 2026-10-11).
    # Whether one todo.txt line answers `query` as a task row does: its
    # chips pass, read off the line, and its text matches when the query
    # has any (RL8 unit 6: a recipe's `Tasks of ... matching`, so a step and
    # search agree on what a query keeps).
    def self.task_line_matches?(query : Query, raw : String) : Bool
      return false unless chips_pass?(query, Todotxt.parse_line(raw), nil)
      matcher = Matcher.build(query)
      matcher.nil? || matcher.matches?(raw)
    end

    private def self.chips_pass?(query : Query, vocabulary : Todotxt::TodoLine?, asked : QuestionState?) : Bool
      query.groups.all? { |group| group_passes?(group, vocabulary, asked) }
    end

    # One group: `any` of its terms, or `all` of them.
    #
    # An **empty group passes**, which matters because `#with_group`
    # appends one for the builder to fill: a row a person has not
    # filled in yet must not exclude every task in the file while
    # they are reaching for the completion.
    private def self.group_passes?(group : Group, vocabulary : Todotxt::TodoLine?, asked : QuestionState?) : Bool
      return true if group.terms.empty?
      case group.join
      in Join::Any then group.terms.any? { |term| satisfied?(term, vocabulary, asked) }
      in Join::All then group.terms.all? { |term| satisfied?(term, vocabulary, asked) }
      end
    end

    # Does this task answer this one term, exclusion included?
    private def self.satisfied?(term : Term, vocabulary : Todotxt::TodoLine?, asked : QuestionState?) : Bool
      held = bears?(vocabulary, asked, term)
      term.exclude ? !held : held
    end

    # Is this term on this task's line?
    #
    # Exact and case-sensitive throughout, on the reader's own terms
    # -- `Burl::Tasks#all` explains at length why it refuses to fold
    # case for its callers, and a file holding both `+Home` and
    # `+home` holds two tags. The same argument covers a pair key and
    # a pair value: `ike:sched` and `ike:Sched` are two pairs.
    #
    # A task with no vocabulary -- an unadopted markdown line -- bears
    # nothing, which is what makes an include fail and an exclude pass
    # for it, matching what `Burl::Tasks#all` answers for the same
    # input.
    #
    # **`PairKey` asks `has_key?` and not a comparison, and that is
    # the arm #519's model decision was made against.** The rejected
    # shape was a nilable `value` on `Pair`, which would have spelled
    # the wildcard as `todo.pairs[term.key]? == nil` -- true for every
    # task that does *not* carry the key, so a filter meaning "has an
    # `ike`" would have returned the tasks without one. Two records
    # make that unwritable rather than merely wrong.
    #
    # A `Question` chip is borne only by a line read as a question, and
    # asks its state, never its vocabulary.
    private def self.bears?(vocabulary : Todotxt::TodoLine?, asked : QuestionState?, term : Term) : Bool
      return term.state == asked if term.is_a?(Question)
      return false unless todo = vocabulary
      case term
      in Tag
        term.kind.project? ? todo.projects.includes?(term.name) : todo.contexts.includes?(term.name)
      in PairKey
        todo.pairs.has_key?(term.key)
      in Pair
        todo.pairs[term.key]? == term.value
      in Priority
        todo.priority == term.letter
      in Question
        false # answered above; the arm is here so the `case` stays exhaustive
      in DueBound
        due = Todotxt.parse_date(todo.due)
        bound = Todotxt.parse_date(term.day)
        !!(due && bound && (term.side.before? ? due < bound : due > bound))
      end
    end

    private def self.record_hit(hits : Hash(Int32, Array(Kind)),
                                spans : Hash(Int32, Array(Span)),
                                line : Int32, kind : Kind,
                                found : Array(Span)) : Nil
      reasons = hits[line] ||= [] of Kind
      reasons << kind unless reasons.includes?(kind)
      (spans[line] ||= [] of Span).concat(found)
    end

    # The hit lines and the context around them, in body order.
    #
    # Overlapping context windows merge rather than repeating a line,
    # and a line that is itself a hit is never demoted to context by
    # a neighbour's window. The `1 + 2N` rows per hit that section 11
    # item 3 budgets is therefore an upper bound, not a formula.
    private def self.document_lines(lines : Array(String),
                                    hits : Hash(Int32, Array(Kind)),
                                    spans : Hash(Int32, Array(Span)),
                                    context : Int32) : Array(Line)
      wanted = Set(Int32).new
      hits.each_key do |line|
        low = {line - context, 0}.max
        high = {line + context, lines.size - 1}.min
        (low..high).each { |n| wanted << n }
      end
      wanted.to_a.sort!.map do |number|
        reasons = hits[number]? || [] of Kind
        Line.new(number: number, text: lines[number]? || "",
          reasons: reasons, spans: merge(spans[number]? || [] of Span))
      end
    end

    # Overlapping spans on one line become one span.
    #
    # Two kinds can hit the same line -- `Tasks` on the whole line
    # and `Tags` on a token inside it -- and a consumer boxing both
    # would draw one rectangle over another. Merging here means the
    # spans a `Line` carries are always disjoint and ascending, which
    # is the contract that makes them drawable in one pass.
    private def self.merge(found : Array(Span)) : Array(Span)
      return found if found.size < 2
      sorted = found.sort_by(&.start)
      merged = [sorted.first]
      sorted.each_with_index do |span, index|
        next if index.zero?
        last = merged.last
        if span.start <= last.finish
          finish = {last.finish, span.finish}.max
          merged[-1] = Span.new(start: last.start, size: finish - last.start)
        else
          merged << span
        end
      end
      merged
    end

    # The three nearest ways out of a hitless search.
    #
    # "Nearest" is a fixed order over the filters rather than a
    # distance metric, and the order is the one a person would try:
    # look further (drop the scope), look at more things (all kinds),
    # stop narrowing (drop the chips), stop being clever (read the
    # pattern literally). Each is *run* before it is offered, so a
    # widening that would also find nothing is never suggested -- and
    # each is offered as a `Query`, so accepting one is re-running
    # this engine rather than a second implementation of the same
    # relaxation.
    #
    # Up to four extra scans on a path that has already found
    # nothing. That is the whole cost and it falls only where the
    # answer was going to be a shrug otherwise.
    private def self.widenings(notes : Burl::Notes, query : Query) : Array(Widening)
      candidates = [] of {WideningKind, String, Query}
      if query.scoped?
        candidates << {WideningKind::DropScope, "search the whole notebook",
                       query.copy_with(scope: [] of Place)}
      end
      # Adds the four default kinds to whatever is lit, and never takes
      # `Questions` away: a questions search that found nothing widens
      # to "and the rest", which is what the label says.
      missing = Query::DEFAULT_KINDS - query.kinds
      unless missing.empty?
        candidates << {WideningKind::AllKinds, "search titles, bodies, tasks and tags",
                       query.copy_with(kinds: query.kinds + missing)}
      end
      # **Every chip, not only the tags, and gated on every chip too**
      # (#507). This read `query.tags` on both halves, which was exact
      # when a chip could only be a tag and silently wrong the moment
      # `Term` became `Tag | Pair | Priority`. Two defects in one line,
      # pointing opposite ways: `copy_with(tags: [] of Tag)` dropped
      # pairs and priorities as well, doing more than "ignore the tag
      # filters" said, while `unless query.tags.empty?` withheld the
      # offer entirely from a query filtered on `ike:sched` or `(B)`
      # alone -- a hitless search with no way out of it, which is the
      # one state a widening exists for.
      #
      # **The label names what it will actually drop**, which is why it
      # is a condition rather than one wider word. "the chip filters"
      # everywhere would have been accurate and would have moved a
      # golden -- `tag-click-context-row` is the one scenario that
      # draws this offer, text `burl` with `@errands` and no hits -- to
      # say something less specific about a query whose chips really
      # are all tags. Naming the narrower set when it is the true one
      # is both the better sentence and the one that costs no
      # re-record; the wider sentence appears only for a query that
      # has earned it.
      unless query.terms.empty?
        all_tags = query.terms.all?(Tag)
        candidates << {WideningKind::DropTags,
                       all_tags ? "ignore the tag filters" : "ignore the chip filters",
                       query.copy_with(tags: [] of Term)}
      end
      if query.match.regexp?
        candidates << {WideningKind::LiteralText, "search for the text literally",
                       query.copy_with(match: Match::Text)}
      end

      found = [] of Widening
      candidates.each do |(kind, label, widened)|
        break if found.size == MAX_WIDENINGS
        next unless widened.runnable?
        count = search(notes, widened).hit_count
        next if count.zero?
        found << Widening.new(kind: kind, label: label, query: widened, hit_count: count)
      end
      found
    end

    # Where a hit's line is *now*, asked at click time.
    #
    # Section 11 item 7: "a hit whose line moved re-resolves by text
    # at click time and falls back to the note's top". The
    # `{note_id, line}` address goes stale the moment a line is
    # inserted above it -- silently, as the MCP instructions say --
    # and a result document held in the CONTEXT pane outlives plenty
    # of edits.
    #
    # Three answers: the line itself when the text is still there,
    # the line the text moved to, and 0 when it is gone or cannot be
    # told apart. `nil` is a fourth and different thing -- the *note*
    # is gone, so there is nowhere to jump at all.
    #
    # ## The rule is `TaskWrite.locate`'s, and is not a second copy of
    # ## it
    #
    # `task_write.cr` already promised this in prose -- "search's hits
    # re-resolve the same way (#491)" -- and until #498 that promise
    # was two implementations, which **disagreed**. This one took the
    # first line carrying the text; `#locate` refuses on the second,
    # because either guess would edit a line the person did not point
    # at. Note 81 section 11 item 7 is on `#locate`'s side: a moved
    # hit "falls back to the note's top", and the ambiguous case is a
    # moved hit whose new home cannot be named.
    #
    # What made it worth unifying rather than correcting in place is
    # what the disagreement did between them: a hit would jump the
    # person to the first of two identical lines, and `TaskWrite`
    # would then decline to tick that very line as `Status::Stale`. A
    # jump to a row the app will not edit -- and neither component's
    # own specs could see it, because each was self-consistent.
    #
    # The blank-text case needs no special handling now and used to
    # have its own guard here. It was always a special case of this
    # rule: a note with two blank lines cannot say which one a blank
    # hit meant, so ambiguity answers it. A note with exactly one
    # blank line can, and jumping there is right.
    def self.reresolve(notes : Burl::Notes, note_id : Int64,
                       line : Int32, text : String) : Int32?
      note = notes.find(note_id)
      return nil unless note
      lines = Burl::Blocks.split(note.body)
      address = Burl::LineAddress.new(note_id: note_id, line: line, text: text)
      Burl::TaskWrite.locate(lines, address) || 0
    end

    # :ditto:
    def self.reresolve(notes : Burl::Notes, section : Section, line : Line) : Int32?
      reresolve(notes, section.note_id, line.number, line.text)
    end
  end
end
