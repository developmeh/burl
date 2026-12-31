require "burl-backend/burl"

module Burl
  module UI
    # What the search drawer *says* and how its controls move the query
    # (tickets #496 and #499): the labels on the toggles, the scope
    # chips, and the typed `in:` escape hatch's grammar. Drawing it is
    # `app_search.cr`'s job (`App#draw_search_drawer`); deciding it is
    # here.
    #
    # Its own raylib-free module, on `find.cr`/`task_list.cr`'s
    # precedent and for their reason: `checks.burl-ui-spec` runs with no
    # display, so the grammar of `in:` and the rule that a kind cannot
    # be toggled off when it is the last one are ordinary specs rather
    # than a photograph.
    #
    # ## The query is `Burl::Search::Query`, and this file never keeps a
    # ## second one
    #
    # Every control here is a function from a `Query` to a `Query`. The
    # drawer holds one query and the controls rewrite it, so what the
    # engine runs and what the drawer shows cannot be two things -- the
    # rule `app_tasks.cr` keeps for its filter, one level down. The
    # match modes are exactly `Search::Match`'s members and nothing is
    # added for the reference's toggle trio (note 81 §3 adopted four
    # kinds and a match mode, not case or whole-word); a toggle the
    # engine has no word for would be a second vocabulary.
    #
    # ## Scope is held by stable id
    #
    # A chip is a `Search::Place`, and a `Place` is a `stable_id`. That
    # is #491's model and it is why a rename cannot break a scope and a
    # delete is a `(gone)` chip rather than a failure: the chip names the
    # note, not its title, and the title is looked up when it is drawn.
    # `in:` is the typed escape hatch (#499): comma-separated names,
    # resolved exactly as `[[links]]` are, a leading `-` for exclude.
    # Exclusion is otherwise a chip's right-click and nothing else --
    # Paul, 2026-09-07 -- so there is no verb for it here beyond
    # `.toggle_exclude`.
    module SearchDrawer
      # **The `enter  esc` hint is gone (#507 AC 3, W11-B).** Row 0's
      # right end carries `Save as view...` and the transient `x` now,
      # and the strip cannot spend that width twice. The constant went
      # with it rather than lingering as an unread string: nothing drew
      # it, and a label nothing draws is a promise about the screen that
      # the screen is not keeping. No expectations file asserted it --
      # checked, not assumed.

      FIND_LABEL = "Find"
      IN_LABEL   = "in:"
      # The filters row (#507): the only way in, the one act that
      # promotes a search, and the discard. ASCII throughout, for
      # `task_list.cr`'s reason.
      FILTER_LABEL  = "+ filter"
      SAVE_LABEL    = "Save as view..."
      DISCARD_LABEL = "x"
      # The case and regex toggles (#507 AC 4, note 99 §14): Paul's own
      # icons, `Aa` for case and `(.*)` for regex. ASCII, for
      # `task_list.cr`'s reason.
      #
      # **These are what the chips draw; what the manifest says is
      # still `.match_label`.** Keeping the two apart is deliberate: the
      # manifest is ground truth about the query and a glyph is a
      # picture of it, so welding them would make every expectations
      # file asserting `search_match text` a hostage to whichever icon
      # somebody draws next.
      CASE_LABEL  = "Aa"
      REGEX_LABEL = "(.*)"
      # The archived opt-in's chip (#538).
      #
      # **`archived`, the same word the band and the picker's marker
      # use.** Three spellings for one concept inside one feature is the
      # thing to avoid, and a person who has seen `Archived (3)` over a
      # group and `archived` beside a completion row should meet the same
      # word on the control that produces them.
      #
      # A word rather than a glyph, unlike `Aa` and `(.*)` above: those
      # two are notation a person already reads, and there is no
      # conventional mark for "include settled notes".
      ARCHIVED_LABEL = "archived"
      # What a term chip's own remove reads as, after its label.
      CHIP_REMOVE = "x"
      # What an unresolved scope chip says. The place is still held --
      # a note that comes back through a drain is in scope again -- and
      # the chip says why nothing is being searched there.
      GONE_LABEL = "(gone)"

      # The kinds the drawer has a toggle for: every kind but conflicts
      # (plan 2052 S5), which a saved view and burl-mcp can ask for but
      # no frame has drawn in the drawer. The Conflicts view (S7) is how
      # a person reaches it.
      TOGGLE_KINDS = Search::Query::ALL_KINDS - [Search::Kind::Conflicts]

      # The kind toggles, in `Query::ALL_KINDS`' order, and their words.
      # `SmartView.kind_word` is a second copy, the word a saved view stores: a
      # new word on screen must not change what a saved view reads as.
      # `search_drawer_spec.cr` holds the two equal.
      def self.kind_label(kind : Search::Kind) : String
        case kind
        in .titles?    then "titles"
        in .body?      then "body"
        in .tasks?     then "tasks"
        in .tags?      then "tags"
        in .questions? then "questions"
        in .conflicts? then "conflicts"
        end
      end

      def self.match_label(match : Search::Match) : String
        case match
        in .text?   then "text"
        in .regexp? then "regex"
        end
      end

      # `lines 1`, or `lines -` where the control does not apply (kinds
      # = tasks alone, §14 Q3): the number is still held and comes back
      # when a document kind is switched on, so the label says the
      # control is inert rather than that the value is zero.
      def self.lines_label(query : Search::Query) : String
        query.context_lines_apply? ? "lines #{query.context_lines}" : "lines -"
      end

      # Flip one kind. **Refuses to empty the set**: a query with no
      # kinds runs over nothing and the drawer would show four dark
      # toggles with no way to read which one to press, so the last lit
      # kind stays lit and the click is a no-op.
      def self.toggle_kind(query : Search::Query, kind : Search::Kind) : Search::Query
        kinds = query.kinds.dup
        if kinds.includes?(kind)
          return query if kinds.size == 1
          kinds.delete(kind)
        else
          kinds << kind
        end
        # `#with_kinds`, so turning questions off takes `?open` and
        # `?done` with it (Paul, 2026-11-05).
        query.with_kinds(kinds)
      end

      def self.step_match(query : Search::Query) : Search::Query
        query.copy_with(match: query.match.text? ? Search::Match::Regexp : Search::Match::Text)
      end

      # Flip case sensitivity, leaving the match mode alone -- the other
      # half of the pair, and the reason AC 4 is worth more than two
      # icons.
      #
      # **The toggles are independent, and the independence is the
      # feature** (note 99 §14). One cycling chip could only ever reach
      # case-insensitive substring and case-sensitive regex; the other
      # two combinations are things the engine has always been able to
      # do and that nothing in the app could ask for.
      #
      # `#step_match` leaves case alone for the mirror reason, and it
      # does so by construction rather than by care: `Query#copy_with`
      # always hands the constructor a non-nil `case_sensitive`, so the
      # `match.regexp?` welding fires only when a `Query` is built from
      # nothing. That is what keeps a `match:regex` clause already
      # written to a `.burl`, which carries no case line, reading back
      # case-sensitive -- a constraint from disk rather than a
      # preference, and one these toggles must not quietly break.
      def self.toggle_case(query : Search::Query) : Search::Query
        query.copy_with(case_sensitive: !query.case_sensitive)
      end

      # The archived opt-in (#538), as a verb beside `#toggle_case`.
      #
      # Search excludes archived notes unless the query asks; this is the
      # gesture that asks. `Document#archived_band?` reads the flag this
      # sets, so it is also what makes the results pane draw its band --
      # the whole path from a person's click to a grouped answer runs
      # through this one field.
      #
      # `copy_with` rather than `Query.new`, on every other verb here's
      # reasoning: a query rebuilt from named parts silently drops
      # whatever the caller did not name, which is the field-growth trap
      # `copy_with`'s own comment records being caught by a tripwire.
      def self.toggle_archived(query : Search::Query) : Search::Query
        query.copy_with(include_archived: !query.include_archived?)
      end

      # Cycle the context-line count through 0..2, wrapping -- the shape
      # every stepping action in this app has. A no-op while the control
      # is greyed, so a scripted `search-lines-next` cannot move a value
      # the person cannot see.
      def self.step_lines(query : Search::Query, delta : Int32 = 1) : Search::Query
        return query unless query.context_lines_apply?
        span = Search::MAX_CONTEXT_LINES - Search::MIN_CONTEXT_LINES + 1
        next_lines = Search::MIN_CONTEXT_LINES +
                     (query.context_lines - Search::MIN_CONTEXT_LINES + delta) % span
        query.copy_with(context_lines: next_lines)
      end

      # What the typed `in:` field parsed to: the places that resolved,
      # and the names that did not, for the drawer to say so.
      record Parsed, places : Array(Search::Place), unknown : Array(String)

      # The `in:` grammar. Comma-separated, whitespace trimmed, empty
      # entries dropped, a leading `-` excludes. Each name goes to the
      # block, which answers a `stable_id` or nil -- `Notes#resolve_title`
      # through the caller, so a name resolves exactly as a `[[link]]`
      # does and this file holds no second opinion about titles.
      def self.parse_scope(text : String, & : String -> String?) : Parsed
        places = [] of Search::Place
        unknown = [] of String
        text.split(',').each do |entry|
          name = entry.strip
          next if name.empty?
          exclude = name.starts_with?('-')
          name = name[1..].strip if exclude
          next if name.empty?
          if id = yield name
            places << Search::Place.new(stable_id: id, exclude: exclude)
          else
            unknown << name
          end
        end
        Parsed.new(places, unknown)
      end

      # The chip's text: the title, `-` in front when excluded, or
      # `(gone)` when the id resolves to nothing any more.
      def self.chip_label(title : String?, exclude : Bool) : String
        (exclude ? "-" : "") + (title || GONE_LABEL)
      end

      # Add a place, keeping an existing exclusion on the same id -- the
      # query's own normalisation says exclude wins when both are given,
      # so `Search in X...` on a note already excluded leaves it
      # excluded rather than silently flipping it.
      def self.with_place(query : Search::Query, stable_id : String) : Search::Query
        query.copy_with(scope: query.scope + [Search::Place.new(stable_id: stable_id)])
      end

      def self.with_places(query : Search::Query, places : Array(Search::Place)) : Search::Query
        query.copy_with(scope: query.scope + places)
      end

      # The chip's right-click (#499): include becomes exclude and back.
      def self.toggle_exclude(query : Search::Query, stable_id : String) : Search::Query
        scope = query.scope.map do |place|
          place.stable_id == stable_id ? Search::Place.new(stable_id: place.stable_id, exclude: !place.exclude) : place
        end
        query.copy_with(scope: scope)
      end

      # --- #364's tag chips ---------------------------------------------
      #
      # `Query#tags` has been a complete engine feature since #491 --
      # include, exclude, occurrence highlighting, the AND-across-kinds
      # and OR-within-a-kind rule `Search.chips_pass?` implements -- with
      # **no way to reach it from the app**. Nothing in `ui/src`
      # constructed a `Search::Tag` before #364. These two are the way in.
      #
      # Beside the place mutators above rather than in a file of their
      # own, because they are the same shape over the query's other chip
      # list, and a second home would be a second set of conventions for
      # `copy_with` on one struct.

      # Add a tag chip. Idempotent by construction: `Query` normalises
      # `tags` deduped by `{kind, name}`, so clicking the same token
      # twice is the same query and costs nothing -- which is why the
      # gesture needs no "already filtered?" test at the call site.
      # **Still `copy_with(tags:)`, and after AC 3 that is wrong for one
      # caller.** `app_tasks.cr`'s tag click composes a query for the
      # task list, and this re-derives the default grouping -- so
      # clicking a tag on a saved view somebody grouped by hand flattens
      # their groups, silently.
      #
      # Left as it is deliberately, because the fix is a decision rather
      # than a migration. `#with_term(tag)` is **not** it: it is
      # `copy_with(groups: default_grouping(terms + [term]))` and
      # re-defaults exactly the same way. `#with_term(group, tag)` needs
      # a group index, and a tag clicked in the aggregate is not inside
      # any group row, so there is no index to name. What a tag click
      # from outside the builder should do to an explicitly grouped
      # query is an open question and is filed rather than guessed.
      #
      # Its sibling `.without_tag` had no caller at all and is gone:
      # dead code whose name invites a future caller into the same
      # defect.
      def self.with_tag(query : Search::Query, tag : Search::Tag) : Search::Query
        query.copy_with(tags: query.tags + [tag])
      end

      def self.without_place(query : Search::Query, stable_id : String) : Search::Query
        query.copy_with(scope: query.scope.reject { |place| place.stable_id == stable_id })
      end

      # Backspace in an empty `in:` field takes the last chip, the way
      # a tag editor does. "Last" is the query's normalised order, which
      # is by id -- stable across a redraw, which is what matters for a
      # key that can repeat.
      def self.without_last_place(query : Search::Query) : Search::Query
        return query if query.scope.empty?
        without_place(query, query.scope.last.stable_id)
      end

      # --- #507's filters row ------------------------------------------
      #
      # The term chips (`Query#tags`, in the query's normalised order),
      # the `x` each one carries, and the `+ filter` button that is the
      # only way to add one. These are the same mutators #364 wrote, used
      # from the drawer now that it has a row for them.

      # What a term chip says: the term's own label, `-` in front when
      # it is an exclusion, the way a scope chip does.
      def self.tag_chip_label(tag : Search::Term) : String
        (tag.exclude ? "-" : "") + tag.label
      end

      # A term chip's right-click: include becomes exclude and back.
      #
      # **The overload is the whole decision, and it is drawer policy
      # rather than engine behaviour**, which is why it is a function
      # here and not a third overload on `Query`. On an ungrouped strip
      # the no-group form re-derives the default grouping, and #491's
      # rule moves the newly excluded term into the single trailing
      # `All` group -- the movement that stops `-+home -+work` widening
      # from "neither of these" to "lacks home or lacks work". Once the
      # person has grouped, the flip must happen in the row they are
      # pointing at, or every right-click collapses their groups.
      #
      # A function rather than four lines at the call site because the
      # call site is `handle_search_right_click`, which no spec can
      # reach -- `app_*.cr` is not in the spec binary's require graph --
      # and a right-click is a literal pixel a scenario aims at (#464).
      # Put the decision where a spec can ask it.
      def self.exclude(query : Search::Query, group : Int32,
                       term : Search::Term) : Search::Query
        flipped = !term.exclude
        if query.grouped_by_hand?
          query.with_exclusion(group, term, flipped)
        else
          query.with_exclusion(term, flipped)
        end
      end

      # --- #507 AC 3's group rows ---------------------------------------
      #
      # W11-B: one row per group, each with its own `any`/`all`, and the
      # groups AND'd with each other. One level of nesting, no
      # parentheses, no precedence to teach -- Paul chose it over the
      # implicit kind rule that shipped and over inline operator pills,
      # *knowing it cannot express an OR of ANDs*.
      #
      # **The left column is what makes the AND readable.** The first
      # group says `filters`, every row after it says `and`. That is the
      # whole of AC 3's "read off the screen that the groups are AND'd":
      # there is no operator to click, and none to teach.

      FILTERS_LABEL = "filters"
      AND_LABEL     = "and"
      # Appended to the status line when the query has moved on from the
      # answer the line describes. It states the state and deliberately
      # names no remedy: "press Enter to run" would presume the answer
      # to the re-run question, which is Paul's to give and is not
      # settled.
      STALE_TEXT = "query changed since this ran"
      # The only way to make a group, the way `+ filter` is the only way
      # to make a term (note 99 §9: Paul asked for an explicit button
      # after a bare field failed to read as one).
      GROUP_LABEL = "+ group"

      # What a group's join reads as. `any` and `all` are Paul's own
      # words (note 99 §13) and are what `Join`'s members were named for.
      #
      # `SmartView.join_word` is a second copy, the word a saved view stores, as
      # `kind_word` is for `.kind_label`.
      #
      # Spelt with the member paths rather than the `.any?` / `.all?`
      # predicates, and `#toggle_join` below asks `.all?` rather than
      # `.any?` for the same reason: ameba's
      # `Performance/AnyInsteadOfEmpty` matches the *name* `any?`, so an
      # enum member called `Any` collides with `Enumerable#any?` and is
      # reported as a collection idiom. Nothing here is a collection.
      # Fixed at the call rather than excluded in config, which is the
      # precedent the two findings before these set.
      def self.join_label(join : Search::Join) : String
        case join
        in Search::Join::Any then "any"
        in Search::Join::All then "all"
        end
      end

      # Flip one group between `any` and `all`.
      #
      # **A click-toggle, and the caret W11-B draws is deliberately
      # absent.** Three reasons, and the third is the one that settles
      # it. There are two values and no third planned. The same strip
      # already teaches a click-toggle for `Aa` and `(.*)`, so one
      # gesture covers the whole drawer. And a scripted click cannot
      # pick a `PopupMenu` entry -- a menu reads its click off
      # `Raylib::MouseButton::Left.pressed?`, which `BURL_UI_SCRIPT`
      # cannot simulate -- so a dropdown would be untestable by the
      # render harness except through an action-name back door for the
      # very gesture under test.
      #
      # Paul drew the caret and has been asked. If he wants the menu it
      # is a change to one control rather than to the row model.
      def self.toggle_join(query : Search::Query, group : Int32) : Search::Query
        held = query.groups[group]?
        return query unless held
        query.with_join(group, held.join.all? ? Search::Join::Any : Search::Join::All)
      end

      # Where each chip of a row goes when the row is allowed to wrap
      # (#507 AC 10, W9): `{row, x}` per chip, for chips of the given
      # widths laid out from `start_x`, never past `right`, `gap` apart.
      # A chip that does not fit starts the next row at `start_x`; a chip
      # wider than the whole row still gets a row to itself, because a
      # chip that is never placed is a filter nobody can remove. Pure
      # arithmetic, so a spec can say that seven chips at 800px are two
      # rows and at 1440px are one, without a photograph.
      def self.wrap(widths : Array(Int32), start_x : Int32, right : Int32,
                    gap : Int32) : Array({Int32, Int32})
        placed = [] of {Int32, Int32}
        row = 0
        x = start_x
        widths.each do |w|
          if x > start_x && x + w > right
            row += 1
            x = start_x
          end
          placed << {row, x}
          x += w + gap
        end
        placed
      end

      # How many rows `.wrap` used: one for no chips, so an empty row
      # still has the height the `+ filter` button needs.
      def self.wrapped_rows(placed : Array({Int32, Int32})) : Int32
        placed.empty? ? 1 : placed.last[0] + 1
      end

      # One row's two halves, laid out **against each other** rather
      # than each against the window (#517).
      #
      # A strip row has a flexible element that starts at `left_x` --
      # the `Find` field, the `in:` field -- and a right-anchored one
      # `right_w` wide hanging off `window_w` less `margin`, with `gap`
      # between them and `min_w` the flexible element's floor. Returns
      # `{flex_w, right_x, wrapped}`.
      #
      # While both fit, the right-anchored element keeps the edge and
      # the flexible one takes what is left. When they do not, the
      # right-anchored element **moves to its own row** -- still at the
      # edge, one row down -- and the flexible one takes the width it
      # was competing for.
      #
      # **The clamp this replaces is the whole of #517.** Flooring the
      # flexible element at `min_w` while the other stayed anchored to
      # the window let the two occupy the same pixels: measured at
      # 500x300, `Save as view...` was `[353, 462)` and the `Find`
      # field's floored rectangle was `[376, 416)` -- entirely inside
      # it -- and since row 0 hit-tests the acts before the field, a
      # press aimed at the text field ran `search-keep`. The status
      # line did the same to the `in:` field one row down, drawn from
      # x=7 at a 10px margin.
      #
      # A floor and an anchor computed independently can always be
      # driven into each other, and a third thing added to the row
      # reproduces it a third time. One decision over both cannot: the
      # comparison *is* the layout.
      #
      # **`wrapped` does not promise the right-anchored element fits on
      # its own row either.** Below `margin * 2 + right_w` it hangs off
      # the left instead, and nothing here can fix that -- there is no
      # third row to give it. So that case is asserted from the frame
      # rather than assumed: `drawer_margin_clear` fails on any ink
      # left of the margin, which is what the overflow looks like and
      # what a future control wide enough to cause it would draw.
      def self.row_split(left_x : Int32, right_w : Int32, window_w : Int32,
                         margin : Int32, gap : Int32,
                         min_w : Int32) : {Int32, Int32, Bool}
        right_x = window_w - margin - right_w
        flex_w = right_x - gap - left_x
        return {flex_w, right_x, false} if flex_w >= min_w
        # The floor is kept on the wrapped row too. A window narrow
        # enough to need it is narrower than `ui.cr`'s own minimum, and
        # a field below its floor is not a field.
        { {window_w - margin - left_x, min_w}.max, right_x, true }
      end

      ELLIPSIS = "..."

      # `text` shortened from the **left** until `measure` says it is
      # at most `width`, with a leading ellipsis marking what went.
      #
      # From the left because the tail is the part that changes: #529
      # appends `query changed since this ran`, and a right-truncation
      # would drop exactly that and leave a line reading as though it
      # described the current query -- the defect #529 exists to make
      # impossible, reintroduced by a layout decision.
      #
      # The measurement is a block so this stays pure: the app hands it
      # raylib's, a spec hands it whatever it likes.
      def self.elide_left(text : String, width : Int32, & : String -> Int32) : String
        return text if yield(text) <= width
        # Nothing fits: the ellipsis alone is the honest answer, and it
        # is still narrower than the string it stands for.
        return ELLIPSIS if yield(ELLIPSIS) > width
        chars = text.chars
        dropped = 0
        while dropped < chars.size
          dropped += 1
          candidate = ELLIPSIS + chars[dropped..].join
          return candidate if yield(candidate) <= width
        end
        ELLIPSIS
      end

      # The drawer's one line of status: what the last run said, or
      # what stops the next one. Empty before anything has run.
      #
      # **`stale` is not a detail of the wording, it is the whole
      # claim.** Every other part of this string describes `document`
      # -- an answer some query produced at some past moment -- while
      # the strip above it draws the query as it is *now*. Nothing runs
      # a query but `#submit_search!`, so a toggle, a chip removal or a
      # group edit leaves the two describing different questions, with
      # this line still reading as though it answered the visible one.
      #
      # Whether a toggle *should* re-run is a product decision and is
      # deliberately not made here. That this line must stop claiming
      # to describe the current query is true under either answer.
      def self.status(document : Search::Document?, unknown : Array(String), stale : Bool) : String
        unless unknown.empty?
          # Unresolved `in:` names are a fact about what is typed now
          # rather than about a past run, so staleness cannot apply and
          # is not appended.
          return "no note named #{unknown.map(&.inspect).join(", ")}"
        end
        return "" unless document
        parts = [] of String
        if reason = document.error
          # A regex that would not compile still describes the query
          # that failed to compile, so it goes stale like any other
          # answer. This was a bare `return reason` before the marker
          # existed, and with `stale` false the join reproduces it
          # exactly.
          parts << reason
          parts << STALE_TEXT if stale
          return parts.join(" - ")
        end
        if header = document.header
          parts << header
        end
        if text = document.empty_text
          parts << text
        elsif document.hit_count > 0
          n = document.hit_count
          parts << "#{n} hit#{n == 1 ? "" : "s"} in #{document.note_count} note#{document.note_count == 1 ? "" : "s"}"
        end
        if skipped = document.skipped_text
          parts << skipped
        end
        parts << STALE_TEXT if stale
        parts.join(" - ")
      end
    end
  end
end
