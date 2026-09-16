require "burl-backend/burl"
require "./search_drawer"

module Burl
  module UI
    # What the CONTEXT column's FILTERS section says about a saved
    # search's query, for the fields that have no other home (#560).
    #
    # Here rather than in `app_searches.cr` for `search_drawer.cr`'s
    # reason, which is the same reason: **drawing it is one job and
    # deciding it is another**, and only the second can be specced.
    # `App` cannot be constructed without raylib, so a rule that lives
    # in a method on `App` is a rule nothing can assert. This file
    # requires the backend and nothing else.
    #
    # ## The defect, which is not "three fields are missing"
    #
    # `Search::Query` carries eight fields. A reference could express
    # five: `text`, `scope`, `kinds`, `match` (the header's `.re`
    # glyph), and the terms as chips. `case_sensitive`, `context_lines`
    # and `include_archived` appeared nowhere.
    #
    # The three are not equal. The first two change **how** results are
    # matched and shown, and have been under-described since they
    # existed. `include_archived` changes **which notes are eligible**,
    # so two kept searches with identical query, kinds and scope can
    # return different notes with nothing on the panel distinguishing
    # them -- which makes a saved view *unreadable* rather than merely
    # under-described.
    #
    # But adding three rows would close today's complaint and leave the
    # defect: the panel enumerates fields by hand, and a `Query` that
    # grows a ninth gets no row and nothing says so. That is exactly how
    # these three arrived. `QUERY_FIELDS` below is the tripwire, and it
    # is the part of this file that matters.
    module FiltersPanel
      # Every field of `Search::Query`, mapped to how the FILTERS panel
      # expresses it. **The keys are checked against
      # `Query.instance_vars` by `filters_panel_spec.cr`**, which is
      # what makes a ninth field a failing check rather than a silent
      # omission -- `smart_view_spec.cr`'s tripwire for the serialiser,
      # pointed at the panel, because a field can be saved and re-run
      # and still be invisible to the person reading the thing that
      # saved it.
      #
      # The values are prose and are not read by anything. They are here
      # so that the answer to "where does this field show up" is in the
      # same table as the assertion that it shows up somewhere at all --
      # and so that `"nowhere, deliberately"` has to be *written* rather
      # than achieved by leaving a field out.
      QUERY_FIELDS = {
        "text"             => "the query row, and the reference row itself",
        "kinds"            => "the kinds row",
        "match"            => "the reference row's .re glyph (SearchSource#kind_glyph)",
        "scope"            => "the scope row, and the reference row's `in ...`",
        "groups"           => "one chip row per term",
        "case_sensitive"   => "this file, when it differs from what `match` implies",
        "context_lines"    => "this file, when it is not the default",
        "include_archived" => "this file, when archived notes are eligible",
      }

      # What FILTERS says about each of the three fields nothing else on
      # a reference carries -- or **nil**, meaning the field is at its
      # default and draws no row at all.
      #
      # Three methods returning `String?` rather than one returning a
      # list of `{id, text}` pairs, and the reason is
      # `region-promise-check.sh`. It recognises a region declaration by
      # five spellings, `filter_row("name", ...)` among them, and cannot
      # see an id sitting in a tuple literal -- so ids built here would
      # be promised names that nothing appears to emit. The script's own
      # note says not to widen the grep, and #493 and #507 both answered
      # this by moving the declaration rather than the reader. So the
      # ids stay at the `filter_row` call site in `app_searches.cr`,
      # where a checker and a person both find them, and what lives here
      # is the part that needs deciding and can be specced.
      #
      # **Nil at the default is the half of #560's acceptance criteria
      # that a row always present and always the same value would
      # fail.** A panel saying `archived excluded` on every saved search
      # has told nobody anything; one saying it on the single search
      # where it is false has.
      #
      # And the default is *computed* rather than written down, because
      # one of these three has no constant default: `Query#initialize`
      # welds `case_sensitive` to `@match.regexp?` when it is not given,
      # so the default is false for a text search and **true** for a
      # regexp one. A hardcoded `if q.case_sensitive` would draw the row
      # on every regexp search that had said nothing, and stay silent on
      # the regexp search that explicitly asked to ignore case -- wrong
      # in both directions at once. Comparing against a baseline built
      # with the same `match` is the only reading right for both.
      def self.baseline(query : Search::Query) : Search::Query
        Search::Query.new(match: query.match)
      end

      # `case sensitive`, or nil. **One direction, not two**, and the
      # single-direction form is a correction rather than a
      # simplification.
      #
      # This method first compared against a baseline built with the
      # same `match`, to account for `Query#initialize` welding
      # `case_sensitive` to `@match.regexp?` when it is not given. The
      # comment argued that a plain `if query.case_sensitive` would be
      # "wrong in both directions at once". Both halves of that argument
      # were wrong, and a render golden is what said so:
      #
      #     filters: expected ["titles, body, tasks, tags"],
      #                  got ["titles, body, tasks, tags", "case insensitive"]
      #
      # `searches-regex-glyph` toggles match to `Regexp` through the
      # drawer, and `#copy_with` carries `case_sensitive` across
      # **explicitly** -- so the welding never re-applies and the query
      # is regexp-and-insensitive. Against a fresh `Query.new(match:
      # Regexp)`, which is sensitive, that differs, and the panel
      # announced `case insensitive` on the ordinary path a person takes
      # to turn on regex. #560's criterion is that a query which **sets**
      # the field says so and one that does not, does not; that query set
      # `match` and nothing else.
      #
      # And the two failures the baseline was built to avoid are not
      # failures. A fresh regexp query really is case-sensitive, so
      # saying `case sensitive` about it is true and worth reading. And
      # a regexp query that asks to ignore case is insensitive, which is
      # what a panel saying nothing about case already means everywhere
      # else.
      #
      # So the rule is the plain one: **say it when case-sensitive
      # matching is in effect.** The panel describes how the search runs,
      # not how it was reached.
      #
      # The spec could not have caught this. Every example there builds a
      # `Query` directly; the failing shape only exists after a
      # `#copy_with`, which is how the UI makes every query it does not
      # construct from scratch. **The population the spec tested did not
      # include the one the app produces.**
      def self.case_text(query : Search::Query) : String?
        query.case_sensitive ? "case sensitive" : nil
      end

      # `SearchDrawer.lines_label` rather than a number formatted here,
      # so the panel and the drawer cannot disagree about one query --
      # including about the inert case, which that method spells
      # `lines -` because the value is still held and comes back when a
      # document kind is switched on.
      def self.lines_text(query : Search::Query) : String?
        return nil if query.context_lines == baseline(query).context_lines
        SearchDrawer.lines_label(query)
      end

      # The one that changes which notes are eligible, and so the one
      # #560 exists for: two kept searches with identical query, kinds
      # and scope can return different notes, and before this nothing on
      # the panel distinguished them.
      def self.archived_text(query : Search::Query) : String?
        return nil if query.include_archived? == baseline(query).include_archived?
        query.include_archived? ? "archived included" : "archived excluded"
      end
    end
  end
end
