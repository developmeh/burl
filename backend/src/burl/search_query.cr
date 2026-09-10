# The search filter set: what a person has asked for, as data.
#
# **This file requires nothing.** Not `json`, not `db`, not another
# file in this shard -- and that is the design constraint #491 states,
# rather than an accident of what happened to be needed. #500 will
# commit exactly this object into the merkle, and a value type that
# reached into a database or a serialiser would have to be reshaped to
# get there. `backend/spec/search_query_spec.cr` asserts the absence
# by reading this file, on `serve_require_spec.cr`'s precedent: a
# property established by construction stops being one the day
# somebody adds a line, and only a spec notices.
#
# There is deliberately **no `#to_json`, no version field and no
# persistence hook** (coordinator, 2026-09-10). Designing for #500's
# convenience is the one step past "serialisable" that would make this
# less so: what a persistence layer needs is a type whose whole content
# is plain values with structural equality, and adding an encoding
# would be picking one on its behalf.
#
# ## Everything here is a value, and equality is structural
#
# `Query` is a `struct`, so Crystal's own `Struct#==` and `Struct#hash`
# compare every field with no help from here. That is what makes "is
# this the smart view I already saved" answerable, and it is why the
# constructor **normalises**: two filter sets that mean the same search
# must *be* equal, or #500 hashes the same view two ways and drains
# them as a conflict.

module Burl
  # The query model for search (note 81 section 13 step 2).
  #
  # **`Burl::Search` in `backend/`, not `Burl::UI::Search`** (Paul,
  # 2026-09-10). A filter set that gets committed into the `.burl` is
  # *document data*, and document data is this shard's job --
  # ADR-0040's argument for a pinned setting being a field of the root
  # rather than a UI concern, applied one layer out. It moved while
  # its only consumer was a spec, which was the cheapest moment it
  # will ever have; `search.cr` followed it the same day, for the
  # separate reason argued there.
  #
  # **Two files, one module, and the split is load-bearing.** This one
  # is the filter set and requires nothing; `search.cr` is the engine
  # and needs `Notes`, `Tasks` and `Blocks`. Keeping them apart is
  # what makes "requires nothing" a property a spec can read off the
  # file; keeping them in one module is what stops a consumer holding
  # two names for one feature. The dependency runs one way and only
  # one way: the engine knows what a query is, and a query knows about
  # nothing at all.
  module Search
    # What a query is allowed to look at. Note 81 section 3's four,
    # all in v1.
    #
    # **A set, not a choice**, which is the difference between this
    # and the UI's `Find::Scope` single-select enum. Section 14 Q3 says the
    # context-lines control "greys out when kinds = tasks alone", and
    # that sentence is only a *predicate over the filter set* if a
    # query can hold several kinds at once. `Query#task_only?` below
    # is that predicate; with a single-choice enum it would have had
    # to be a special case in whatever draws the control.
    #
    # Declaration order is display order and sort order -- `Query`
    # normalises `kinds` by `value`, so the tuple is stable however
    # the toggles were clicked.
    enum Kind
      # The note's own title. Produces a section with no body line
      # under it unless something else in the note matched too.
      Titles
      # Every line of the body.
      Body
      # Only the lines that are tasks, in either grammar
      # (`Burl::Tasks.reads?`). A subset of `Body`'s lines, restricted
      # by what the line *is* rather than by what it says.
      Tasks
      # Only the `+project` and `@context` tokens on a task line --
      # note 81 section 3's "tags/projects/contexts as first-class
      # chips". `Tasks` matches a task line by its whole text; this
      # matches it only by its vocabulary, so `home` finds `+home`
      # and does not find "buy home insurance".
      Tags

      # Does this kind only ever produce hits on task lines?
      #
      # `Tasks` and `Tags` both do. What it is for is `#task_only?`
      # and, through it, section 14 Q3's greying rule -- see there for
      # why this is two members rather than the one the sentence
      # names.
      def task_line? : Bool
        tasks? || tags?
      end
    end

    # How the query text is compared against a line.
    #
    # Two, matching the `.re` glyph note 81 section 11 item 6 puts on
    # the reference row. No `case` or `whole word` toggle: the
    # Sublime reference in section 2 has both and section 3 decided
    # neither, and a control nobody asked for is the thing
    # `find.cr` declined to ship for its `files` chip.
    enum Match
      # Case-insensitive substring. See the engine's `Matcher` for
      # why the folding is Crystal's and not SQLite's.
      Text
      # A real `Regex`, case-sensitive -- Crystal's own, which is also
      # the one `Notes#search_regexp` matches with.
      Regexp
    end

    # Which sigil a tag chip is written with.
    #
    # Its own enum rather than a reach into the UI's `TaskList::Kind`,
    # which holds the identical pair. Since the 2026-09-10 move this
    # is settled by the shard boundary -- `burl-backend` cannot see
    # `ui/` and should not -- but the reason it was right *before* the
    # move is the one worth keeping: **this type is going into the
    # merkle** (#500) and `TaskList` is a list renderer, so a
    # persisted filter set that named its enum would make a renderer's
    # declaration order part of the file format.
    enum TagKind
      Project
      Context
    end

    # One tag chip: a `+project` or `@context`, by exact name, and
    # whether it includes or excludes.
    #
    # The name is **bare, no sigil** -- what `TodoLine#projects` holds
    # and what `Burl::Tasks#all(project:)` takes, so it round-trips
    # through the reader with nothing to add or strip. `#label` is the
    # only place the sigil comes back, and it is for people.
    #
    # Matching is exact and case-sensitive, for the reason
    # `TaskList::Tag` gives at length: a file containing both `+Home`
    # and `+home` contains two tags, and a filter that merged them
    # would answer a question about the file with a claim about
    # itself.
    record Tag, kind : TagKind, name : String, exclude : Bool = false do
      def label : String
        "#{kind.project? ? '+' : '@'}#{name}"
      end
    end

    # One scope entry: a note **by stable id**, and whether the
    # subtree rooted there is included or excluded.
    #
    # A `stable_id`, never a rowid, and this is the field #491 leans
    # on hardest. Note 81 section 11 item 5: "a scope is held by
    # stable id, so a rename cannot break it". #500 adds the reason
    # that settles it -- a rowid is local to one database
    # (`Note#stable_id`'s own comment says two devices offline both
    # create a note and both get 42), so a filter set that travels in
    # the merkle and names rowids names different notes on the other
    # side of a drain.
    #
    # Resolution to an `Int64` happens at run time, in the engine,
    # and an entry that resolves to nothing is a reported skip rather
    # than a crash (section 11 item 7).
    #
    # "Rooted there" is the whole subtree, not the one note: the
    # gesture that mints one of these is the tree's `Search in X...`
    # (section 11 item 5), and pointing at a folder means the folder.
    record Place, stable_id : String, exclude : Bool = false

    # The context-lines range, note 81 section 14 Q3: plus/minus 1 by
    # default, 0 to 2 selectable.
    MIN_CONTEXT_LINES     = 0
    MAX_CONTEXT_LINES     = 2
    DEFAULT_CONTEXT_LINES = 1

    # Everything one search is, and nothing about how it ran.
    #
    # ## Normalised on construction
    #
    # `kinds`, `scope` and `tags` are all sets that arrive as arrays,
    # and the constructor sorts, dedupes and resolves them. Three
    # reasons, in increasing order of how expensive getting it wrong
    # would be:
    #
    # 1. Structural equality then means what it says. `Struct#==`
    #    compares fields, so `{Body, Titles}` and `{Titles, Body}`
    #    would be two different queries and "have I saved this view
    #    already" would answer no.
    # 2. The chips draw in a stable order across a save and a reload,
    #    rather than in the order somebody happened to click months
    #    ago.
    # 3. **#500 hashes this into the merkle.** An unnormalised filter
    #    set serialises two ways, so the same smart view saved on two
    #    devices is a conflict a person has to resolve about nothing.
    #    That one is the reason this is done here, in the value type,
    #    rather than by whoever persists it.
    #
    # `text` is **not** normalised -- not stripped, not folded. A
    # trailing space is a legitimate substring to search for, and
    # `Match::Regexp` makes every character load-bearing.
    struct Query
      # The text to look for; empty when the query is only chips.
      getter text : String
      # Which `Kind`s to look at, deduped and in declaration order.
      getter kinds : Array(Kind)
      getter match : Match
      # Scope entries, deduped by `stable_id` and sorted by it.
      getter scope : Array(Place)
      # Tag chips, deduped by `{kind, name}` and sorted.
      getter tags : Array(Tag)
      # 0 to 2, clamped. What `#effective_context_lines` does with it
      # is section 14 Q3's other half.
      getter context_lines : Int32

      # All four, which is what a fresh drawer asks for.
      ALL_KINDS = [Kind::Titles, Kind::Body, Kind::Tasks, Kind::Tags]

      def initialize(@text : String = "",
                     kinds : Enumerable(Kind) = ALL_KINDS,
                     @match : Match = Match::Text,
                     scope : Enumerable(Place) = [] of Place,
                     tags : Enumerable(Tag) = [] of Tag,
                     context_lines : Int32 = DEFAULT_CONTEXT_LINES)
        @kinds = kinds.to_a.uniq.sort_by!(&.value)
        @scope = Query.normalise_scope(scope)
        @tags = Query.normalise_tags(tags)
        @context_lines = context_lines.clamp(MIN_CONTEXT_LINES, MAX_CONTEXT_LINES)
      end

      # One entry per `stable_id`, sorted by it, **and exclusion
      # wins**.
      #
      # A filter set holding the same subtree both included and
      # excluded is a contradiction that only a UI bug or a hand-
      # edited saved view can produce, so it needs a rule rather than
      # a raise. Exclusion wins because the two answers are not
      # symmetric in cost: showing a subtree somebody asked to hide
      # puts text on screen they excluded on purpose, and hiding one
      # they asked to see loses nothing but a widening away
      # (the engine offers "drop the scope" for exactly this).
      def self.normalise_scope(scope : Enumerable(Place)) : Array(Place)
        by_id = {} of String => Bool
        scope.each do |place|
          by_id[place.stable_id] = true if place.exclude
          by_id[place.stable_id] ||= false
        end
        by_id.keys.sort!.map { |id| Place.new(stable_id: id, exclude: by_id[id]) }
      end

      # The same rule for chips, keyed on `{kind, name}` -- `+home`
      # and `@home` are two tags, as `TaskList::Tag` says.
      def self.normalise_tags(tags : Enumerable(Tag)) : Array(Tag)
        by_key = {} of {TagKind, String} => Bool
        tags.each do |tag|
          key = {tag.kind, tag.name}
          by_key[key] = true if tag.exclude
          by_key[key] ||= false
        end
        by_key.keys.sort_by! { |(kind, name)| {kind.value, name} }
          .map { |(kind, name)| Tag.new(kind: kind, name: name, exclude: by_key[{kind, name}]) }
      end

      # A copy with some fields replaced. `nil` means "unchanged",
      # which is unambiguous here because no field is nilable.
      #
      # It exists for the engine's widenings, which are defined as
      # *transformations of the filter set* -- "the same search
      # without its scope" -- rather than as flags threaded through
      # the engine. That is what lets a widening be handed back to the
      # UI as a `Query` somebody can click and re-run.
      def copy_with(text : String? = nil,
                    kinds : Enumerable(Kind)? = nil,
                    match : Match? = nil,
                    scope : Enumerable(Place)? = nil,
                    tags : Enumerable(Tag)? = nil,
                    context_lines : Int32? = nil) : Query
        Query.new(
          text: text || @text,
          kinds: kinds || @kinds,
          match: match || @match,
          scope: scope || @scope,
          tags: tags || @tags,
          context_lines: context_lines || @context_lines)
      end

      # Is there anything here to run?
      #
      # **Chips alone are a search**, which is why this is not just
      # `!text.blank?`. "Every task tagged `+home`, across the tree"
      # is #119's cross-tree aggregation and #364's composed filter,
      # both of which note 81 section 7 says this absorbs, and neither
      # of them types anything into the query box.
      #
      # An empty `kinds` is deliberately still runnable: turning every
      # kind off is a state the toggles can reach, and it resolves to
      # "no hits, and here is the widening that fixes it" rather than
      # to a refusal. That is the same call `Find.empty_text` makes
      # about a half-typed regex -- three outcomes, not one.
      def runnable? : Bool
        !@text.blank? || !@tags.empty?
      end

      # Is there a text predicate at all, or is this chips-only?
      def text? : Bool
        !@text.blank?
      end

      # Does every kind in this query produce task lines and nothing
      # else?
      #
      # Section 14 Q3's greying rule, as a predicate over the filter
      # set. **It says "kinds = tasks alone" and this reads it as
      # "every kind is a task-line kind"**, which also covers
      # `{Tasks, Tags}`. A deliberate generalisation of one word, and
      # the argument for it is that the rule's *reason* is that a
      # task is a row rather than a place in a document -- which is
      # exactly as true of a `Tags` hit as of a `Tasks` one. Flagged
      # to the coordinator as an interpretation rather than buried
      # here.
      #
      # False for an empty `kinds`: nothing is not "tasks alone", and
      # a query with no kinds has no document to grey a control over.
      def task_only? : Bool
        !@kinds.empty? && @kinds.all?(&.task_line?)
      end

      # May the context-lines control be touched at all? Section 14
      # Q3's "document view only".
      def context_lines_apply? : Bool
        !task_only?
      end

      # How many context lines the engine will actually emit -- the
      # stored value, or 0 when the control is greyed.
      #
      # The stored value is kept rather than zeroed, so turning
      # `Body` back on restores the ±1 the person chose instead of
      # silently resetting it to the default.
      def effective_context_lines : Int32
        context_lines_apply? ? @context_lines : 0
      end

      def scoped? : Bool
        !@scope.empty?
      end

      # The subtrees to look in. Empty means "the whole notebook",
      # not "nothing" -- an exclude-only scope still searches
      # everywhere else.
      def includes : Array(Place)
        @scope.reject(&.exclude)
      end

      def excludes : Array(Place)
        @scope.select(&.exclude)
      end

      # The compiled pattern for a `Match::Regexp` query, or nil for
      # a text one **and for one whose pattern does not compile** --
      # ask `#pattern_error` which.
      #
      # Compiled here rather than in the engine because "is this a
      # valid query" is a property of the filter set: section 11
      # item 7 says a bad regex runs nothing and creates no
      # reference, and that decision is made before a `Burl::Notes`
      # is involved.
      def pattern : Regex?
        return nil unless @match.regexp?
        Regex.new(@text)
      rescue ArgumentError
        nil
      end

      # Why the pattern does not compile, or nil when it does (or
      # when there is no pattern to compile).
      #
      # `ArgumentError` only, never a bare rescue: that is what
      # `Regex.new` raises for a malformed pattern, and anything else
      # coming out of it is a bug that should still crash. Same call
      # `Find.run` makes and for the same reason.
      def pattern_error : String?
        return nil unless @match.regexp?
        Regex.new(@text)
        nil
      rescue ex : ArgumentError
        ex.message || "invalid pattern"
      end
    end
  end
end
