# The read tools: everything that answers a question about the served
# `.burl` without changing it.
#
# Nothing here opens a write transaction. `burl_search`'s hit lines and
# `burl_tree`'s shape live here, and answer in the same envelope the
# write tools use for their `merge` reports -- one contract for a caller
# to learn rather than one per tool. `burl_note_read` and its page
# cursor are `note_read.cr` since PAGESTITCH.
#
# ## Where this came from
#
# Carved out of `mcp/tools.cr` by #518, so `git log` on this file
# starts shallow and says nothing about the code in it. These were
# lines 436-1140 of that file, in the commit the split was
# made from:
#
#     split=$(git log --diff-filter=A --format=%H \
#              -- backend/src/burl/mcp/tools/reads.cr | tail -1)
#     git log -L 436,1140:backend/src/burl/mcp/tools.cr "$split^"
#
# **The commit is derived rather than written down.** A sha in a
# comment is a fact about the world, and a rebase expires it
# silently with nothing red: this branch cited one, was rebased
# once before it landed, and the sha it quoted stopped being on
# any branch. Deriving it from the file's own creation commit
# cannot go stale that way.
#
# Per line, `git blame -C -C` on this file reaches those commits
# directly. Plain `blame` credits the split, and `git log --follow`
# is the wrong instrument here -- a split is not a rename, and it
# was already losing 7 of tools.cr's 60 commits before one was made.

module Burl
  module MCP
    class Tools
      private def search(args : JSON::Any) : String
        query = arg_s(args, "query")
        limit = arg_i32?(args, "limit") || 20
        mode = arg_s?(args, "mode") || "text"
        include_archived = arg_b?(args, SmartView::ARCHIVED) || false
        # Text mode takes plain words, so "zero-length" and "AND" are
        # searched for rather than parsed (BUG SEARCHQUOTE, plan 409).
        # FTS5 syntax is `burl_search_query`'s.
        words = Notes.fts_words(query)
        rows =
          case mode
          when "text"
            # FTS5 through `Notes#search`, which is also what Ctrl+G's
            # `all` scope uses.
            @notes.search(words, limit, include_archived)
              .map { |hit| {hit.id, hit.title, hit.archived} }
          when "regexp"
            @notes.search_regexp(query, limit, include_archived)
          when "titles"
            @notes.search_titles_like(query, limit, include_archived)
          else
            raise ToolFailure.new(%(mode must be "text", "regexp" or "titles", got #{mode.inspect}))
          end

        totals =
          case mode
          when "text"   then @notes.search_totals(words, include_archived)
          when "regexp" then @notes.search_regexp_totals(query, include_archived)
          else               @notes.search_titles_like_totals(query, include_archived)
          end

        JSON.build do |json|
          json.object do
            json.field "mode", mode
            # **`count` is the full number matched, above a listing
            # that may be shorter (#559).** It used to be the size of
            # the page, which made this the one listing in the table
            # that could not say there was more -- for any query, not
            # only an archived one. Archiving supplied the loud
            # symptom: `ORDER BY archived` puts live rows first, so a
            # caller that opted in and had its limit filled by live
            # rows got nothing archived back and no way to tell.
            json.field "count", totals.total
            json.field "truncated", totals.total > rows.size
            # Per group, over the whole answer rather than the page --
            # the same contract `burl_search_query` already keeps, so
            # the two tools stop disagreeing about one request.
            #
            # A caller that did not opt in sees `archived_count: 0`
            # because the query excluded them, which is what the clause
            # means; it is not a claim that the notebook has none.
            json.field "live_count", totals.live
            json.field "archived_count", totals.archived
            json.field "results" do
              json.array do
                rows.each do |(id, title, flag)|
                  json.object do
                    json.field "id", id
                    json.field "title", title
                    # **Labelled, not hidden (#538).** An archived note
                    # is a compacted fact -- settled, historyless, still
                    # data -- so where one appears it says so rather
                    # than looking like an ordinary note a caller may
                    # write to. It is also the cheapest way for an
                    # assistant to learn a write would be refused
                    # before it tries one.
                    json.field "archived", flag
                  end
                end
              end
            end
          end
        end
      end

      # The vocabulary listing is capped like every other listing here,
      # and its own number rather than the task default: this counts
      # *words*, and a notebook has far fewer distinct tags than tasks.
      DEFAULT_VOCABULARY_LIMIT = 200

      # The words this file's filters can be made of, counted (#540).
      #
      # `Search::Vocabulary.of` is the whole of the work, and it is the
      # same call the drawer's `+ filter` completion makes -- so what a
      # model may filter on and what a person is offered are one list
      # rather than two that drift. The population is every task in the
      # file, done or not, in either grammar; filtering the population
      # is `burl_search_query`'s job, after a term has been chosen.
      #
      # **`filter` is the field to read, not `label`**, and since #519
      # every one of the five families answers it. It used to be null
      # for `pair_key`, on the reasoning that `due:` is half a
      # `Search::Pair`; Paul's design made the bare key a filter in
      # its own right -- *any task carrying a `due` key* -- and added
      # `pair_value`, so `due:2026-09-12` is enumerated and countable
      # here too.
      #
      # The field stays nilable rather than becoming a `String`,
      # because `Entry#term` still refuses a malformed `pair_value`
      # (a name with no colon in it), and a schema that promised a
      # filter for every entry would be a promise this tool cannot
      # keep for an entry it did not build.
      private def search_vocabulary(args : JSON::Any) : String
        limit = change_limit(args, DEFAULT_VOCABULARY_LIMIT)
        entries = Search::Vocabulary.of(@tasks)
        if word = arg_s?(args, "family")
          wanted = vocabulary_family(word)
          entries = entries.select { |entry| entry.family == wanted }
        end

        JSON.build do |json|
          json.object do
            # The same pair every capped listing in this table reports,
            # and for the same reason: `count` is the full number
            # matched, above a listing that may be shorter than it.
            json.field "count", entries.size
            json.field "truncated", entries.size > limit
            json.field "terms" do
              json.array do
                entries.first(limit).each do |entry|
                  json.object do
                    json.field "family", vocabulary_family_word(entry.family)
                    json.field "name", entry.name
                    json.field "label", entry.label
                    json.field "count", entry.count
                    json.field "filter", entry.term ? entry.label : nil
                  end
                end
              end
            end
          end
        end
      end

      # A structured search: the engine the drawer runs, executed and
      # never stored (#540).
      #
      # ## It answers in two lists because a query asks two questions
      #
      # `notes` lists the notes that matched, as `{id, title}` --
      # `burl_search`'s shape, so the two search tools answer in one
      # vocabulary. `tasks` lists the *task lines* that matched, in
      # `burl_task_list`'s row shape, so a row this returns is
      # addressed by the same `{note_id, line}` pair `burl_task_complete`
      # and `burl_task_edit` take.
      #
      # **Both lists are a page at a time** -- `limit` (default
      # `DEFAULT_TASK_LIMIT`) and `offset`, with `count` the full total --
      # and that is what keeps a default query on a real-sized notebook
      # under a client's cap (#540): `search_query_size_spec.cr` pins it
      # on a notebook shaped on burl.burl.
      #
      # A note whose task matched is in **both** lists, which is the
      # honest answer rather than a tidy one: `notes` says which notes
      # the query found and `tasks` says which of their lines did, and
      # a rule that hid one behind the other would be a rule nobody
      # could guess from the output.
      #
      # ## Executed, never stored
      #
      # Nothing here writes. A slice a model wants for the length of
      # one answer is this call; a slice a *person* asked to keep is a
      # saved view, and saving one is a different tool with a reason
      # attached to it.
      private def search_query(args : JSON::Any) : String
        refuse_done_filter(args)
        limit = change_limit(args, DEFAULT_TASK_LIMIT)
        offset = task_offset(args)
        include_done = arg_b?(args, "include_done") || false
        include_lines = arg_b?(args, "include_lines") || false
        query = build_query(args)

        # A query with no text and no terms is not a refusal in the
        # drawer -- it is an open panel nobody has typed into yet, and
        # `Search.run` correctly answers it with an empty document. A
        # tool call has no such state, and that empty document would
        # reach a model as "your filters matched nothing" when what
        # happened is that it asked no question. Refused here for
        # exactly the reason `#task_list` refuses to go through
        # `Tasks#of`: a zero a model will believe is worse than an
        # error it can act on.
        unless query.runnable?
          raise ToolFailure.new(
            "A query needs something to look for: pass find, or at least one " \
            "tag, pair, prio or group term. Filters alone (kind, in, case, " \
            "match, lines) narrow a search and are not one.")
        end

        document = Search.run(@notes, query)
        # `Match::Regexp` with a pattern that does not compile. The
        # engine reports it rather than raising because a drawer keeps
        # drawing while somebody types half a pattern; a tool call is
        # one shot with no half-typed state to preserve, so it becomes
        # the failure the caller can act on.
        if reason = document.error
          raise ToolFailure.new("find is not a valid regular expression: #{reason}")
        end

        JSON.build do |json|
          json.object do
            write_search_result(json, document, search_query_tasks(document),
              offset, limit, include_done, include_lines)
          end
        end
      end

      # One search document as JSON, and it is a method rather than the
      # tail of `#search_query` so that a **second** caller answers in
      # the same shape: #540's saved-view runner is the same document
      # from a different source, and a client that has learned to read
      # one answer should not have to learn a second.
      #
      # It writes fields into an object somebody else opened, so that
      # caller can add its own beside these -- the view runner's report
      # of the lines it could not read has no place in a search's
      # answer and every place in a view's.
      #
      # ## It answers in `burl_task_list`'s envelope since #539
      #
      # Both tools shipped in v1.47.0 with a flat `task_count` /
      # `tasks_truncated` / `tasks` trio and a tri-state `done` filter,
      # and #539's own decision is that "the same count / pagination /
      # done-on-request contract is the one the search epic's query tool
      # returns, so a caller learns one shape". Landing #539 without
      # moving these two would have made that sentence false in the same
      # tree it was written into, so they move in one commit.
      #
      # **`notes` is the query's answer and is deliberately NOT narrowed
      # by `include_done`.** A note whose only task hits are completed
      # lines still appears there, with no rows of its own in `open` —
      # and `done.count` beside it is what explains that rather than
      # leaving it to be discovered. Dropping such a note instead would
      # make this tool's answer disagree with the drawer running the
      # same query, which is a worse contradiction than the one it
      # fixes: `include_done` is a listing option, not a clause.
      # The matched lines themselves, which the engine already has and
      # this tool used to throw away (#511).
      #
      # `Search.run` builds `Section#lines` through `document_lines` --
      # every hit, plus `effective_context_lines` either side, with
      # overlapping spans already merged. Before this, `notes` reported
      # `{id, title}` and all of it was discarded, so a caller that
      # wanted to know *where* in a note its answer was had to read the
      # whole note back. That is the case #511 is about, answered
      # without a new address: a line is `{note_id, line}`, which every
      # task tool already takes.
      #
      # ## Flat rather than nested under each note
      #
      # Nesting looks more structured and was refused. It means
      # **pagination inside pagination** -- a per-note list with its own
      # count, offset and truncated -- which no other list in this
      # server has and which asks a caller to hold two offsets at once.
      # A row names its note, which is the same thing the nesting would
      # have said, in a shape that pages like everything else here.
      #
      # ## The count is always reported; the rows are not
      #
      # #539's `done` rule, for the same reason and deliberately the
      # same shape: counts are cheap and rows are not. A caller learns
      # that eleven lines matched, and what they say only if it asks.
      # Emitting them by default would grow a shipped answer on exactly
      # the large notes option C just shrank, which is the mistake the
      # v1.47.0 pair made; omitting the count would make the feature
      # discoverable only by reading a schema, which is the objection
      # that argued for emitting them.
      #
      # ## `heading` is cmark's or nothing
      #
      # Only the parser knows which `#` is a heading -- a `#` inside a
      # fence is a comment, and a setext heading has no `#` at all. So
      # the label comes from `MarkdownHeadings`, and it is `null` for a
      # line before the first heading and for a note that is not
      # markdown. **Null rather than an omitted key**: a caller that
      # branches on presence would read "this note has no headings" and
      # "this build cannot label them" as one observation.
      #
      # The body is fetched once per note and only when rows are asked
      # for, so the default path does no read at all -- a count is
      # `section.lines.size` and needs nothing.
      #
      # ## A completed task the task lists withheld is withheld here too
      #
      # Without `include_done`, `done` carries a count and no rows, and
      # these lines used to carry the completed task's line anyway: one
      # answer listing a row it had just declined to list (#539's
      # follow-up, plan 284). So `hidden` -- the done tasks, unless asked
      # for -- leaves out those hit lines, and the context lines that
      # were there only for them (`Search::Section#lines_without`), and
      # `done_count` says how many hit lines went, the way `done.count`
      # does beside its empty list.
      private def write_hit_lines(json : JSON::Builder, document : Search::Document,
                                  offset : Int32, limit : Int32, requested : Bool,
                                  hidden : Hash(Int64, Set(Int32))) : Nil
        reach = document.query.effective_context_lines
        rows = document.sections.flat_map { |s| s.lines_without(hidden[s.note_id]?, reach).map { |line| {s, line} } }
        withheld = document.sections.sum { |s| s.hit_lines.count { |line| hidden[s.note_id]?.try(&.includes?(line.number)) } }
        page = requested ? (rows[offset, limit]? || [] of {Search::Section, Search::Line}) : rows[0, 0]

        headings = {} of Int64 => Array(MarkdownHeadings::Heading)
        if requested
          page.each do |(section, _)|
            next if headings.has_key?(section.note_id)
            note = @notes.find(section.note_id)
            headings[section.note_id] =
              if note && note.format == Tasks::MARKDOWN_FORMAT
                MarkdownHeadings.scan(note.body)
              else
                [] of MarkdownHeadings::Heading
              end
          end
        end

        json.field "lines" do
          json.object do
            json.field "count", rows.size
            json.field "offset", offset
            json.field "truncated", offset + page.size < rows.size
            json.field "requested", requested
            json.field "done_count", withheld
            json.field "lines" do
              json.array do
                page.each do |(section, line)|
                  heading = MarkdownHeadings.enclosing(headings[section.note_id]? ||
                                                       [] of MarkdownHeadings::Heading, line.number)
                  json.object do
                    json.field "note_id", section.note_id
                    json.field "note_title", section.title
                    # The same `line` every task tool takes: an index
                    # into `Blocks.split(body)`, blank lines counted.
                    json.field "line", line.number
                    json.field "text", line.text
                    # Empty for a context line, which is what says this
                    # row is here for its neighbour rather than for
                    # itself.
                    json.field "reasons" do
                      json.array { line.reasons.each { |kind| json.string(kind.to_s.underscore) } }
                    end
                    json.field "heading", heading.try(&.text)
                    json.field "heading_level", heading.try(&.level)
                  end
                end
              end
            end
          end
        end
      end

      private def write_search_result(json : JSON::Builder,
                                      document : Search::Document,
                                      tasks : Array(Tasks::Task),
                                      offset : Int32,
                                      limit : Int32,
                                      include_done : Bool,
                                      include_lines : Bool) : Nil
        # What the query actually was, as the clause lines a saved view
        # carries. Serialised out of the `Query` rather than echoed back
        # from the arguments, so it says what the engine was given --
        # normalisation, defaults and grouping included.
        json.field "query" do
          json.array { SmartView.serialize(document.query).each { |line| json.string(line) } }
        end
        sections = document.sections
        page = sections[offset, limit]? || [] of Search::Section
        json.field "notes" do
          json.object do
            # The same four fields the task lists carry, for the same
            # reason and with the same arithmetic: `count` is the whole
            # match, `truncated` is "is there a page after this one".
            # The inner key repeats the outer one because both are named
            # for what they hold, which is this file's habit everywhere
            # else.
            json.field "count", sections.size
            json.field "offset", offset
            json.field "truncated", offset + page.size < sections.size
            # The segmented half, as counts over the WHOLE answer
            # rather than the page: a client paginating should not
            # have to reach the last page to learn whether the query
            # found anything archived. `archived_band` is the engine's
            # own answer to "draw the separator", which the app reads
            # too -- one fact, not two rules.
            json.field "archived_count", sections.count(&.archived)
            json.field "archived_band", document.archived_band?
            json.field "notes" do
              json.array do
                page.each do |section|
                  json.object do
                    json.field "id", section.note_id
                    json.field "title", section.title
                    # Same label as `burl_search`'s rows and the same
                    # reason (#538): where an archived note appears it
                    # is marked rather than dropped.
                    json.field "archived", section.archived
                  end
                end
              end
            end
          end
        end
        write_task_lists(json, tasks, offset, limit, include_done)
        # The same guard as `burl_task_list`'s, for the same hazard:
        # these rows are paged by position too, and the note behind any
        # of them can move between two calls.
        json.field "fingerprint", task_fingerprint(tasks)
        # Facts about the run rather than about the hits: how many notes
        # the scope let this look at, out of how many the file holds. A
        # `searched` far below `total` with a scope nobody meant to set
        # is the one thing that explains an answer that looks too small.
        hidden = include_done ? {} of Int64 => Set(Int32) : tasks.select(&.done).group_by(&.note_id).transform_values(&.map(&.line).to_set)
        write_hit_lines(json, document, offset, limit, include_lines, hidden)
        json.field "searched", document.searched
        json.field "total", document.total
        # A scope entry that named no note -- a subtree deleted since
        # the view was written, typically. Reported rather than raised:
        # the search ran on what was left, and saying so is what stops
        # that being silent.
        json.field "skipped" do
          json.array do
            document.skipped.each do |skip|
              json.object do
                json.field "stable_id", skip.stable_id
                json.field "exclude", skip.exclude
                json.field "reason", skip.reason.to_s.underscore
              end
            end
          end
        end
        # Only ever present on a hitless search, and every one of them
        # has been run: `hit_count` is measured rather than estimated,
        # which is what makes this an offer and not a guess.
        json.field "widenings" do
          json.array do
            document.widenings.each do |widening|
              json.object do
                json.field "kind", widening.kind.to_s.underscore
                json.field "label", widening.label
                json.field "hit_count", widening.hit_count
              end
            end
          end
        end
      end

      # A saved view, run (#540).
      #
      # A view is a note whose body is one filter clause per line, so
      # this is `SmartView.parse` and then the same `Search.run` the ad
      # hoc tool makes -- answering in the same shape, through
      # `#write_search_result`, so a client learns one response and not
      # two. What it adds is the half a query built from arguments
      # cannot have: **the lines this build could not read**.
      #
      # ## The report is the point, not a courtesy
      #
      # ADR-0039's rule is refuse-do-not-guess at *line* level: a clause
      # that does not parse is kept in the body and reported, never
      # dropped and never repaired, so a view written by a build with
      # one more clause kind than this one still opens here and loses
      # nothing on the way back. #530 is the data loss that followed
      # from having nowhere to say it.
      #
      # `unsupported` is that report. Until this tool, `Parsed#gaps` and
      # `Element#gap?` were **reachable from specs alone** -- the
      # profile `checks.burl-unreachable` lists and #518's phase 0
      # deletes on -- and `Element#gap?`'s own comment says not to
      # delete them on that evidence, because Paul's margin mark cannot
      # be built until something can be asked. This is the something.
      #
      # ## An unrunnable view is reported, not refused
      #
      # `#search_query` refuses a query with no text and no terms,
      # because the caller wrote those arguments and can fix them. Here
      # the input is somebody's note, and the useful answer to "run this
      # view" when the view asks nothing is to say so **beside its own
      # lines**, which is what `runnable` and `unsupported` do together.
      # Raising would throw away the only explanation.
      #
      # A view never finds itself, and that is `Notes#all`'s doing
      # rather than a filter here: the engine scans the notes a person
      # can select, and `NOT_A_VIEW` is in that query.
      private def view_run(args : JSON::Any) : String
        note = fetch(arg_i64(args, "id"))
        unless note.format == Burl::Note::VIEW_FORMAT
          # Says **why** the obvious next move is closed, not only which
          # tool to use instead. A caller told "use the other tool" and
          # nothing else reaches for `burl_note_set_format` next, and
          # that door is shut by a mechanism rather than a convention:
          # `FORMAT_ENUM` is `Note::FORMATS`, `VIEW_FORMAT` is
          # deliberately outside it, and `formats_spec.cr` asserts the
          # published enum *equals* that list. So the refusal names the
          # rule `note.cr:40` states -- a view is made by keeping a
          # search -- rather than leaving it to be discovered as a
          # second refusal.
          raise ToolFailure.new(
            "Note #{note.id} is a #{note.format} note, not a saved view. A view is made " \
            "by keeping a search in burl, never by switching a note's format: " \
            "burl_note_set_format does not offer #{Burl::Note::VIEW_FORMAT.inspect} and " \
            "will refuse it, so no tool here can turn this note into one. To run a query " \
            "against this database without a view, use burl_search_query.")
        end
        refuse_done_filter(args)
        limit = change_limit(args, DEFAULT_TASK_LIMIT)
        offset = task_offset(args)
        include_done = arg_b?(args, "include_done") || false
        include_lines = arg_b?(args, "include_lines") || false

        parsed = SmartView.parse(note.body)
        document = Search.run(@notes, parsed.query)
        if reason = document.error
          raise ToolFailure.new(
            "This view's find clause is not a valid regular expression: #{reason}")
        end

        JSON.build do |json|
          json.object do
            json.field "note_id", note.id
            json.field "title", note.title
            # Before the counts, deliberately: a view with no find text
            # and no terms answers zero of everything, and a reader that
            # met `notes.count: 0` first would have read it as "nothing
            # matches" rather than "this view asks nothing".
            json.field "runnable", parsed.query.runnable?
            write_search_result(json, document, search_query_tasks(document),
              offset, limit, include_done, include_lines)
            json.field "unsupported" do
              json.array do
                parsed.gaps.each do |element|
                  json.object do
                    # The line's position in the body, which is what a
                    # person is being pointed at. `Element` stores it
                    # rather than taking it from the array for exactly
                    # this reason: `#gaps` is filtered, so position and
                    # index agree in the sequence and nowhere else.
                    json.field "line", element.index
                    json.field "source", element.source
                    json.field "reason", element.kind.to_s.underscore
                  end
                end
              end
            end
          end
        end
      end

      # The task rows behind a document's task-line hits.
      #
      # A `Search::Line` is a line of a body that carries *why* it hit;
      # a `Tasks::Task` is the addressed, parsed thing every task tool
      # in this table takes. This is the join between the two, and it
      # is a join rather than a second search: the hit lines whose
      # `reasons` include a `#task_line?` kind are exactly the task
      # lines the engine matched, and `Tasks.of_body` turns those line
      # numbers into rows.
      #
      # ## The second read is the dangerous part, and it re-resolves
      #
      # A `Search::Section` holds an id and a title by design -- a
      # result document is a result, not a second copy of the database
      # -- so the note is fetched again here. That is **two reads of one
      # note**, and burl is explicitly meant to be running on this file
      # at the same time: between them a line can be inserted above a
      # hit, which moves every number below it and leaves an address
      # that still names a task, just the wrong one. Silently.
      # `#task_list` avoids this by reading once; here reading once is
      # not available, so the numbers are re-resolved instead.
      #
      # `TaskWrite.locate` is that rule, and reaching for it rather than
      # comparing the text here is the point: `search.cr`'s own
      # `.reresolve` says this promise "was two implementations, which
      # **disagreed**" until #498 unified them, and a third would be the
      # same bug again. It answers the line when the text is still
      # there, the line the text moved to, and nil when it is gone or
      # when two identical lines make the new home unnameable. `nil`
      # drops the row: the note is still in `notes`, so the answer says
      # "this note matched, the line moved" rather than handing out an
      # address that would edit somebody else's text.
      #
      # `.reresolve` itself is not the call because it fetches the note
      # per line and maps a miss to 0 -- the note's top, which is right
      # for a cursor to jump to and wrong for a task address.
      #
      # This returns **every** matched task line, done ones included,
      # and the split into two lists happens above it (#539). It used to
      # take a `done` filter and apply it through `of_body`; a filter
      # here and a split there would be two opinions about one word, and
      # the split is the one a caller can read a count off.
      #
      # Done is not a `Search` concept at all, which is why it was never
      # a clause and must not become one here. **The asymmetry is forced
      # rather than chosen**, and it is worth saying so because the next
      # reader will meet it as an oversight: a `done` *clause* on the
      # query would be a filter no saved view could ever round-trip.
      # `SmartView` has no key to spell it, so a query holding one would
      # serialise to a body that parses back without it -- the same
      # query saved and reloaded answering a different question. The
      # place to fix that is the grammar, the way #540's `archived`
      # member does it, not this tool.
      private def search_query_tasks(document : Search::Document) : Array(Tasks::Task)
        rows = [] of Tasks::Task
        document.sections.each do |section|
          matched = section.hit_lines.select(&.reasons.any?(&.task_line?))
          next if matched.empty?
          note = @notes.find(section.note_id)
          next unless note && Tasks.reads?(note.format)
          fresh = Blocks.split(note.body)
          wanted = matched.compact_map do |line|
            TaskWrite.locate(fresh,
              LineAddress.new(note_id: section.note_id, line: line.number, text: line.text))
          end.to_set
          next if wanted.empty?
          Tasks.of_body(note.id, note.title, note.body, note.format)
            .each { |task| rows << task if wanted.includes?(task.line) }
        end
        rows
      end

      # The word a vocabulary family is written as, and the family a
      # word names. An exhaustive `case` rather than `#to_s.underscore`
      # so that a fifth family is a compile error at both ends instead
      # of a word that silently appears in one and is unmatchable in
      # the other.
      # A class method rather than an instance one so that
      # `FAMILY_ENUM` below is built from it: the published schema and
      # the value this emits are then the same table, which is #170's
      # rule and the reason `FORMAT_ENUM` exists.
      def self.vocabulary_family_word(family : Search::Vocabulary::Family) : String
        case family
        in .project?    then "project"
        in .context?    then "context"
        in .pair_key?   then "pair_key"
        in .pair_value? then "pair_value"
        in .priority?   then "priority"
        in .question?   then "question"
        end
      end

      private def vocabulary_family_word(family : Search::Vocabulary::Family) : String
        Tools.vocabulary_family_word(family)
      end

      private def vocabulary_family(word : String) : Search::Vocabulary::Family
        Search::Vocabulary::Family.each do |family|
          return family if vocabulary_family_word(family) == word
        end
        raise ToolFailure.new(
          "family must be one of #{Search::Vocabulary::Family.values.map { |f| vocabulary_family_word(f) }.join(", ")}, " \
          "got #{word.inspect}")
      end

      # #525. The cascade that governs a note — **or the reason it
      # cannot be handed over, and then nothing.**
      #
      # Separate from `burl_note_read` because guidance is not part of a
      # note's text and fetching it is a decision: a read stays small
      # (#511) and carries only the hash and whether this machine
      # accepted it, so a model refetches here **only when that hash
      # moves**.
      #
      # **Fails closed in three ways and each is deliberate.** An
      # unaccepted ancestor inside the span returns `blocked` and **no
      # text at all** — not the readable levels, because handing over
      # "deploy freely" with "never write to production" stripped off is
      # not less guidance, it is different guidance, and the outer
      # levels are where the prohibitions live. A missing or
      # other-machine acceptance row is **not** accepted. And a note
      # carrying no guidance at any level returns an empty cascade
      # rather than an error, which a model can act on.
      private def guidance_read(args : JSON::Any) : String
        note = fetch(arg_i64(args, "id"))
        result = Guidance.new(@db.db).cascade(note.id)
        JSON.build do |json|
          json.object do
            json.field "note_id", note.id
            # **On every response, not only the ones carrying text.**
            # A client must be able to tell "this server is not to be
            # believed" from a response that happens to be empty, and
            # it must not have to have read a different response to
            # know how to treat this one.
            #
            # `trusted: false` does NOT withhold the text. That is the
            # useful state for reading somebody else's notebook: you
            # can see what it wanted to tell your agent while the
            # response says plainly that it is not an instruction.
            # Withholding instead would make an untrusted notebook
            # indistinguishable from an empty one -- the same reason
            # `enable` off reports present-but-disabled rather than
            # absent.
            json.field "trusted", Guidance::Operator.trusted?
            json.field "complete", result.complete?
            json.field "stopped_at", result.stopped_at
            if blocked = result.blocked
              json.field "blocked" do
                json.object do
                  json.field "note_stable_id", blocked.note_stable_id
                  json.field "note_title", blocked.note_title
                  json.field "guidance_hash", blocked.guidance_hash
                  json.field "reason", blocked.reason
                  json.field "kind", blocked.kind.to_s.downcase
                end
              end
            else
              json.field "text", result.text
              json.field "levels" do
                json.array do
                  result.segments.each do |segment|
                    json.object do
                      json.field "note_stable_id", segment.note_stable_id
                      json.field "note_title", segment.note_title
                    end
                  end
                end
              end
            end
          end
        end
      end

      # #525. Replace a note's guidance.
      #
      # **Writing guidance is allowed; accepting it is not.** An agent
      # may propose instructions and cannot agree to them on the
      # person's behalf — `Guidance#accept!` is reached from the CLI
      # only. A write that changes the text re-arms acceptance for free,
      # because the content hash moves and the stored one stops matching.
      # A write of the text already there writes nothing and moves no
      # hash, so acceptance stands (`Guidance#set`).
      private def guidance_write(args : JSON::Any) : String
        note = fetch(arg_i64(args, "id"))
        lines = args["lines"]?.try(&.as_a?).try(&.map(&.as_s)) ||
                raise ToolFailure.new("guidance_write needs `lines`, an array of strings")
        guidance = Guidance.new(@db.db)
        guidance.set(note.id, lines)
        object = guidance.object_for(note.id)
        JSON.build do |json|
          json.object do
            json.field "note_id", note.id
            json.field "line_count", lines.size
            json.field "hash", object.try(&.hash)
            # Read, not assumed: false after any write that changed the
            # text, and true only when the text was already there and
            # this machine had accepted it.
            json.field "accepted", object.try { |o| guidance.accepted?(note.stable_id, o.hash) } || false
          end
        end
      end

      private def tree(args : JSON::Any) : String
        depth = arg_i32?(args, "depth") || UNBOUNDED_DEPTH
        root_id = arg_i64?(args, "id")

        # Bodies are deliberately left out of every row here. A tree
        # listing is for orientation, and a whole knowledge base's prose
        # arriving as one tool result is both enormous and the wrong
        # granularity — `burl_note_read` is one call away for any row
        # this turns up.
        notes =
          if root_id
            root = fetch(root_id)
            [root] + @notes.subtree(root_id, depth)
          else
            @notes.all
          end

        JSON.build do |json|
          json.object do
            json.field "count", notes.size
            json.field "notes" do
              json.array do
                notes.each { |note| write_note(json, note, body: false) }
              end
            end
          end
        end
      end

      private def backlinks(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        note_list(@notes.backlinks(id))
      end

      private def links_out(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        note_list(@notes.links_out(id))
      end

      private def ancestors(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        note_list(@notes.ancestors(id))
      end

      # One traversal instead of four (ADR-0030, ticket #274): before
      # this, an assistant working out where a note sits had to stitch
      # `burl_tree` + `burl_links_out` + `burl_backlinks` +
      # `burl_ancestors` together — and still could not see a link whose
      # target has no note yet, because those tools only report resolved
      # edges. `Burl::LinksGraph` owns the semantics (the three kinds,
      # derivation, determinism); this is the argument-shaped wrapper the
      # class comment above promises every tool is.
      #
      # `depth` follows `burl_tree`'s convention exactly: omitted means
      # unbounded, through the same sentinel. `limit` follows the
      # reintegration tools': counts are always the full totals,
      # `truncated` says whether the *edge* listing was cut. Nodes are
      # never cut — they are the legend the edges are read by, there is
      # one per distinct endpoint, and a node without its edges is
      # orientation while an edge without its nodes is two opaque
      # strings.
      private def links_graph(args : JSON::Any) : String
        depth = arg_i32?(args, "depth") || UNBOUNDED_DEPTH
        limit = change_limit(args)
        root_id = arg_i64?(args, "id")

        graph =
          if root_id
            fetch(root_id)
            LinksGraph.around(@notes, root_id, depth)
          else
            LinksGraph.build(@notes)
          end

        JSON.build do |json|
          json.object do
            json.field "node_count", graph.nodes.size
            json.field "edge_count", graph.edges.size
            json.field "truncated", graph.edges.size > limit
            json.field "nodes" do
              json.array do
                graph.nodes.each do |node|
                  json.object do
                    # Null for a virtual node, which is the honest value:
                    # there is no row, so there is no rowid, and the
                    # stable_id is the only name it has. Real nodes carry
                    # both, so an agent can hand `id` straight to
                    # `burl_note_read` without a lookup call per node.
                    json.field "id", node.id
                    json.field "parent_id", node.parent_id
                    json.field "stable_id", node.stable_id
                    json.field "title", node.title
                    json.field "virtual", node.virtual
                  end
                end
              end
            end
            json.field "edges" do
              json.array do
                graph.edges.first(limit).each do |edge|
                  json.object do
                    json.field "kind", edge.kind
                    json.field "src", edge.src
                    json.field "dst", edge.dst
                    # Only on tree edges, where `kind` already announces
                    # it — a null ordinal on every link and shadow edge
                    # would be noise pretending to be a field.
                    if ordinal = edge.ordinal
                      json.field "ordinal", ordinal
                    end
                  end
                end
              end
            end
          end
        end
      end

      # --- burl_note_grep (plan 409 slice 3) -------------------------------
      #
      # Paul's ruling, 2026-10-14: an agent adding to a long note should not
      # have to page through all of it to find the line to insert after. Grep
      # shows the spot with the lines around it and their ids, so the agent
      # can confirm it and then insert.

      # How many lines either side of a match a grep may ask for. A
      # context wider than this is a read, and `burl_note_read` pages one.
      MAX_GREP_CONTEXT = 50

      # The lines of the note that match, each with `context` lines either
      # side, in hunks: matches whose context touches or overlaps share
      # one, as grep's do. Every line carries its id and its 0-based line
      # number, so the next call can name it.
      #
      # **Plain text unless `regex` is true.** The AC's own example is
      # `+burl`, a todo.txt project, and as a regex that is a quantifier
      # with nothing to repeat -- a refusal for the commonest thing an
      # agent will search for. A regex that does not compile is refused
      # with the compiler's reason, never matched as text.
      #
      # Paged by `burl_note_read`'s byte budget, and resumed with `after` (a
      # line id) exactly as a read is: the next page matches and takes
      # context only from the line after it, so no line is sent twice. A
      # page can end inside a hunk, just before one of its matches
      # (`LineGrep.page`), and the hunk carries on at the top of the next.
      # `hash` is the version these ids belong to, so a following write
      # can pass it as `base`.
      private def note_grep(args : JSON::Any) : String
        note = fetch(arg_i64(args, "id"))
        matcher = grep_matcher(args)
        context = arg_i32?(args, "context") || 2
        unless 0 <= context <= MAX_GREP_CONTEXT
          raise ToolFailure.new("context must be 0-#{MAX_GREP_CONTEXT} lines either side of a match; got #{context}. " \
                                "For more than that, read the lines with burl_note_read.")
        end
        note, hash, _ = note_snapshot(note)
        blocks = @notes.blocks.of(note.id)
        start = grep_start(note.id, blocks, args)
        matches = begin
          LineGrep.matching(blocks, start, matcher)
        rescue ex : LineGrep::TooExpensive
          raise ToolFailure.new("pattern too expensive, so nothing was returned: #{ex.message}. Nested repeats " \
                                "such as (a+)+ backtrack on long lines; simplify the regex, or search plain text.")
        end
        hunks, next_id = LineGrep.page(blocks, start, matches, context, MAX_PAGE_CHARS)
        grep_result(note, hash, blocks, matches.size, hunks, next_id)
      end

      # Plain text by default; `regex: true` compiles the pattern, and a
      # pattern that does not compile is refused by name. `case` is
      # `burl_search`'s, with its default: insensitive for text, sensitive
      # for a regex (burl-fb: one convention across the tools).
      private def grep_matcher(args : JSON::Any) : String -> Bool
        pattern = arg_s(args, "pattern")
        raise ToolFailure.new("pattern is empty, so it would match every line. Send the text to look for.") if pattern.empty?
        regex = arg_b?(args, "regex") || false
        exact_case = query_case(args)
        LineGrep.matcher(pattern, regex, exact_case.nil? ? regex : exact_case)
      rescue ex : ArgumentError
        raise ToolFailure.new("pattern is not a valid regex, so nothing was searched: #{ex.message}. " \
                              "Omit regex (or pass false) to search for the text as written.")
      end

      # Where this page starts matching: the line after `after`, or the
      # top. A cursor whose line is gone is refused, as a read's is.
      private def grep_start(note_id : Int64, blocks : Array(Blocks::Block), args : JSON::Any) : Int32
        after = arg_s?(args, "after") || return 0
        index = blocks.index { |block| block.stable_id == after }
        return index + 1 if index
        raise ToolFailure.new(
          "after names no line of note #{note_id}: #{after.inspect}. It is the line the last " \
          "page ended on, and that line is gone, so there is no place to resume from -- grep " \
          "the note again from the start.")
      end

      private def grep_result(note : Note, hash : String?, blocks : Array(Blocks::Block), match_count : Int32,
                              hunks : Array({Int32, Int32}), next_id : String?) : String
        JSON.build do |json|
          json.object do
            json.field "id", note.id
            json.field "title", note.title
            json.field "format", note.format
            # #558: an agent about to insert after a match learns here,
            # not from the refusal, that an archived note is read-only.
            json.field "archived", note.archived?
            json.field "hash", hash
            # The read's field, here too: a grep hands out the same hash a
            # write takes as its base (plan 280, lane-unreadname).
            write_unreadable_field(json, note, hash)
            json.field "line_count", blocks.size
            # Every match from the cursor on, not only this page's: says
            # how much paging is left without walking it.
            json.field "match_count", match_count
            json.field "hunks" do
              json.array do
                hunks.each { |(from, to)| write_grep_hunk(json, blocks, from, to) }
              end
            end
            json.field "next", next_id
          end
        end
      end

      private def write_grep_hunk(json : JSON::Builder, blocks : Array(Blocks::Block), from : Int32, to : Int32) : Nil
        json.array do
          (from..to).each do |i|
            json.object do
              json.field "line", i
              json.field "stable_id", blocks[i].stable_id
              json.field "text", blocks[i].text
            end
          end
        end
      end
    end
  end
end
