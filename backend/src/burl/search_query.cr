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
      # A question's heading line (plan 369, slice 1): a heading marked
      # `{single}` or `{multi}` over a checkbox list, as burl-md reads
      # it. Not in `DEFAULT_KINDS`: a fresh drawer asks for the four it
      # always has, and a person switches this one on.
      #
      # It says *where* to look and nothing about state; `?open` and
      # `?done` (`Question`) say which state (Paul, 2026-10-11: *"a
      # toggle kind with a filter to constrain to ?open and ?done"*).
      Questions
      # A line with an unanswered write conflict (plan 2052 S5, REVIEW 2055
      # item 2): one hit per conflicted line, with its context lines. Not
      # in `DEFAULT_KINDS`, and runnable alone as `Questions` is: the
      # conflicts are a population small enough to list. With text, only
      # the conflicted lines that match it. Chips restrict a search to
      # task lines and say nothing about conflicts, so a chipped query
      # lists none.
      Conflicts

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

    # One `key:value` pair on a task line, as a filter term (#364,
    # #507 entry 13).
    #
    # Both halves are exact and case-sensitive, on `Tag`'s reason one
    # paragraph up: a file holding `ike:sched` and `ike:Sched` holds
    # two pairs, and a filter that merged them would answer a question
    # about the file with a claim about itself.
    #
    # `Todotxt::TodoLine#pairs` is a `Hash(String, String)`, so a line
    # carries one value per key, and `key` alone is a different
    # question -- "has a due date at all". **That question is
    # `PairKey`, one record down, and it used to be unaskable.**
    #
    # This comment said the bare key was "deliberately not expressible
    # rather than half-built", on the evidence that every kv chip in
    # the wireframes was a whole pair. The wireframes were a record of
    # what had been drawn, not a decision about what could be asked,
    # and Paul asked for the bare key in #519.
    record Pair, key : String, value : String, exclude : Bool = false do
      def label : String
        "#{key}:#{value}"
      end
    end

    # A pair **key** on its own, as a filter term: *any task carrying
    # an `ike` key, whatever its value* (#519).
    #
    # Paul's words: *"I wanna allow `key:` as a wildcard but once I
    # get to the `:` I want it to show me an additional filter with
    # possible values."* So `ike:` and `ike:do` are both filters, and
    # they are two questions rather than one question half typed.
    #
    # **A separate record rather than a nilable `value` on `Pair`, and
    # the reason is a defect the other shape builds in.** The engine's
    # matcher asks `todo.pairs[term.key]? == term.value`; with a
    # nilable value both sides are nil for a task that does *not*
    # carry the key, so a wildcard would match exactly the tasks it is
    # asking about the absence of. That is a silent wrong answer
    # rather than a type smell. A sentinel value fails one layer
    # further out instead, in `SmartView`'s grammar, where it is a
    # value somebody can type.
    #
    # The cost is an arm in each of the four `case ... in` over
    # `Term`, and that cost is the point: the compiler names every
    # site rather than leaving one to a reader. `Pair.new(key: "ike")`
    # still does not compile.
    #
    # `exclude` means what it means on every other member: `-ike:` is
    # *no task carrying an `ike` key*.
    record PairKey, key : String, exclude : Bool = false do
      # The trailing colon is not decoration. It is what makes the
      # token self-describing in a saved view -- `pair:ike:` is
      # unambiguous because `SmartView.term_of` has always refused a
      # `key:` whose value half is empty, so this spelling was free
      # and cost the grammar no collision.
      def label : String
        "#{key}:"
      end
    end

    # A todo.txt priority letter as a filter term: `(B)`.
    #
    # In the union from the start rather than added later, which is
    # burl-41's catch and the reason worth keeping: building the term
    # union for kv and not for priority means retrofitting a member
    # type into an already-serialising record **twice**, and #364 asks
    # for all three in one sentence -- *"a tag, kv pair, or priority"*.
    record Priority, letter : Char, exclude : Bool = false do
      def label : String
        "(#{letter})"
      end
    end

    # Which state a `Question` chip asks for. The words are Paul's:
    # `?done`, not `?answered` (2026-10-11), and `?stale` for a question
    # closed without an answer (2026-11-16, plan 1303). The three are
    # disjoint: every question is in exactly one.
    enum QuestionState
      Open
      Done
      Stale

      # The word after the `?`, as a person types it and a view stores it.
      def word : String
        to_s.downcase
      end

      # The state a word names, or nil for any other word.
      def self.of_word?(word : String) : QuestionState?
        values.find { |state| state.word == word }
      end
    end

    # A question's state as a filter term: `?open`, `?done` or `?stale`
    # (plan 369, slice 1; plan 1303).
    #
    # A term rather than a field on `Query`, because it behaves as
    # every chip does (Paul, 2026-10-11: *"?open narrows the whole
    # result, so other kinds drop out"*). Only a question line can bear
    # it, so a task or body line fails it the way a question line fails
    # a `+project`.
    #
    # `Done` is answered **or invalid**, `Open` is unanswered and `Stale`
    # is closed without an answer: `Search.question_state` is where
    # a question's state is read.
    record Question, state : QuestionState, exclude : Bool = false do
      def label : String
        "?#{state.word}"
      end
    end

    # Which side of a day a `DueBound` keeps.
    enum DueSide
      Before
      After

      # The word a person types and a view stores, before the colon.
      def word : String
        before? ? "due_before" : "due_after"
      end

      def self.of_word?(word : String) : DueSide?
        values.find { |side| side.word == word }
      end
    end

    # A due-date bound as a filter term: `due_before:2026-09-30` keeps
    # tasks whose `due:` day is strictly before that day, and
    # `due_after:2026-09-01` those strictly after it (#470, plan 370).
    # Paul: "due_after and due_before no ranges to parse just keywords",
    # and `due_after:D` excludes day D, mirroring `due_before:D`. A
    # month is the two chips together, and the default grouping puts
    # the two sides in separate groups, so they AND into the open
    # interval between them. A task with no parseable `due:` bears
    # neither, as `burl_task_list`'s `due_before` already says.
    #
    # `day` is the `YYYY-MM-DD` text, checked by `SmartView.term_of`
    # before one is built, so the label round-trips byte for byte.
    record DueBound, side : DueSide, day : String, exclude : Bool = false do
      def label : String
        "#{side.word}:#{day}"
      end
    end

    # What a group holds. A `+project`, an `@context`, a `key:value`
    # pair, a bare `key:` wildcard, a priority, or a question's state.
    #
    # A union rather than one record with a kind discriminator and
    # four half-used fields: each member carries exactly its own
    # halves, so `Pair.new(key: "ike")` does not compile and a
    # `Priority` cannot acquire a name. Every member defines `#label`
    # and `#exclude`, which is what lets a caller draw a chip or
    # serialise a clause **without asking which kind it is** --
    # Crystal resolves a call on a union when every member has it.
    alias Term = Tag | Pair | PairKey | Priority | Question | DueBound

    # How the terms of one group combine. Note 81's second pass,
    # entry 13, option B: each group is `any` or `all` over its own
    # terms and the groups are AND'd with each other.
    #
    # `Join` rather than `Mode`, which `App` already has, and rather
    # than `Match`, which is the other mode-ish thing on a query. The
    # words a person sees are `any` and `all`; this is how they join.
    #
    # **Ask which member a join is with the member path, not `.any?`.**
    # ameba's `Performance/AnyInsteadOfEmpty` matches the name `any?`, so
    # the predicate `join.any?` (or `in .any?` in a `case`) reads to it as
    # `Enumerable#any?` and fails `burl-lint` (both measured on ameba
    # 1.6.4; `.all?` and `Join::Any` pass). It is a false positive, and
    # this repo fixes those at the call rather than in `.ameba.yml`:
    # write `Join::Any`, as `SmartView.join_word` and
    # `SearchDrawer.join_label` do (plan 281, item 169).
    enum Join
      # OR within the group.
      Any
      # AND within the group.
      All
    end

    # One group: its join, and its terms.
    #
    # **One level, no parentheses, no precedence.** Paul chose this
    # (W11-B) over the implicit kind rule that shipped and over inline
    # operator pills, *knowing it cannot express an OR of ANDs* --
    # `(+burl and @desk) or (+design and @home)` is unrepresentable
    # and there is deliberately no room for it here rather than a
    # disabled hook. Only W11-C could express that, and it was
    # declined for being an expression editor in a strip.
    record Group, join : Join, terms : Array(Term)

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
      # The groups, AND'd with each other. **Always the truth**: a
      # query built from `tags:` has its default grouping
      # materialised at construction, so there is no sentinel and no
      # second path. Empty means no terms at all.
      getter groups : Array(Group)
      # Whether the text predicate distinguishes case.
      #
      # **Independent of `match`, and its default is not.** Note 81's
      # third pass, entry 14: two toggles reach four states where the
      # one cycling chip reached two, and the engine could already
      # perform all four. The default is `match.regexp?` purely for
      # compatibility -- a `match:regex` clause already written to a
      # `.burl` carries no case line and has to keep reading back
      # case-sensitive. That is a constraint from disk, not a
      # preference, and it is the only place the old welded pair
      # survives.
      getter case_sensitive : Bool
      # 0 to 2, clamped. What `#effective_context_lines` does with it
      # is section 14 Q3's other half.
      getter context_lines : Int32

      # Whether the query asks for archived notes (#538).
      #
      # **Opt-in, and the default is the whole ruling.** Paul: *"I
      # should be able to include archived notes but they should be
      # distinctly labelled or sectioned for clarity"* -- able to
      # include. So a query that says nothing gets live notes only, and
      # one that opts in gets both, live first and every archived row
      # flagged.
      #
      # Excluded rather than merely demoted because archived notes
      # become the majority of what a mature file holds: demoting them
      # would still put every settled fact a person ever archived
      # underneath every search they run, which is the isolation
      # problem from the other side.
      #
      # A `Bool` rather than a tri-state: "only archived" is not a
      # state anybody has asked for, and inventing it here would be
      # enumerating over a population nobody named.
      getter? include_archived : Bool

      # The four a fresh drawer asks for, and what a saved view with no
      # `kind:` line reads back as. `Questions` is not among them: a
      # person switches it on (frame Q4-filter-typed-r2).
      DEFAULT_KINDS = [Kind::Titles, Kind::Body, Kind::Tasks, Kind::Tags]

      # Every kind there is, in declaration order: the drawer's toggle
      # row and the MCP's advertised kind words.
      ALL_KINDS = Kind.values

      # `tags` and `groups` are two ways to say the same thing and
      # **only one of them is storage**. A caller passing `tags:` is
      # saying "the default grouping over these terms", which is what
      # every call site written before #507 meant and still means;
      # `groups:` is the explicit form. Passing both is a caller
      # contradicting itself, so the tags are folded in as one more
      # group rather than silently dropped.
      def initialize(@text : String = "",
                     kinds : Enumerable(Kind) = DEFAULT_KINDS,
                     @match : Match = Match::Text,
                     scope : Enumerable(Place) = [] of Place,
                     tags : Enumerable(Term) = [] of Term,
                     groups : Enumerable(Group) = [] of Group,
                     case_sensitive : Bool? = nil,
                     context_lines : Int32 = DEFAULT_CONTEXT_LINES,
                     @include_archived : Bool = false)
        @kinds = kinds.to_a.uniq.sort_by!(&.value)
        @scope = Query.normalise_scope(scope)
        @groups = Query.normalise_groups(groups, tags)
        # The compatibility default, and the only welding left.
        @case_sensitive = case_sensitive.nil? ? @match.regexp? : case_sensitive
        @context_lines = context_lines.clamp(MIN_CONTEXT_LINES, MAX_CONTEXT_LINES)
      end

      # The terms of every group, flattened -- what the whole query
      # filters on, regardless of how it is grouped.
      def terms : Array(Term)
        @groups.flat_map(&.terms)
      end

      # The `+project` and `@context` terms alone.
      #
      # **A derived reader, not a second store.** Before #507 this was
      # the field and groups did not exist; keeping it as a reader is
      # what lets every caller written against it stay correct, and
      # makes it impossible for a tag to be in the flat list and
      # absent from the groups -- the failure that having both would
      # have built in.
      def tags : Array(Tag)
        terms.compact_map { |term| term.as?(Tag) }
      end

      def pairs : Array(Pair)
        terms.compact_map { |term| term.as?(Pair) }
      end

      # The bare `key:` wildcards alone (#519). **Deliberately not
      # folded into `#pairs`**, which is where the option-3 decision
      # shows through: a caller asking for pairs is asking about
      # `key:value` terms, and one that silently answered `ike:` too
      # would be the nilable-`value` shape wearing a different name.
      def pair_keys : Array(PairKey)
        terms.compact_map { |term| term.as?(PairKey) }
      end

      def priorities : Array(Priority)
        terms.compact_map { |term| term.as?(Priority) }
      end

      # Is this query grouped the way its own terms would group
      # themselves?
      #
      # The default grouping is one `Any` group per kind of term --
      # projects together, contexts together, pairs together,
      # priorities together -- AND'd with each other. That is not a
      # new rule: it is exactly what shipped before #507 (*same kind
      # OR'd, kinds AND'd*), expressed as a grouping instead of as a
      # special case in the matcher.
      #
      # **The default is materialised at construction, not stored as a
      # sentinel.** `#groups` is always the truth, so the engine reads
      # one thing and there is no second path to keep in step -- which
      # is what makes "a query with no explicit grouping behaves as it
      # did" true by construction. This predicate exists for the one
      # caller that has to tell the two apart: `SmartView.serialize`
      # writes plain term clauses for a default-grouped query, so a
      # body already on disk round-trips byte-identically, and
      # `group:` lines only when somebody actually grouped.
      # **An empty group is ignored here**, which is what keeps a
      # gesture from rewriting a file. `+ group` adds a row carrying no
      # filter; without this reject the query stops being
      # default-grouped, `SmartView.serialize` takes the `group:`
      # branch for *every* clause, and a body that was
      # `tag:+burl / tag:@home` becomes
      # `group:any:+burl / group:any:@home`. `SmartView.rewrite` pairs
      # clause text to block id byte for byte, so **no line survives**:
      # N clauses deleted and N unrelated ones created, applied with no
      # conflict, and a person editing the same view elsewhere loses
      # their clause with nothing to notice.
      #
      # That is the rule `#with_exclusion` already keeps for a
      # right-clicked chip, arriving through a different gesture. With
      # the reject, `+ group` is a **zero-byte change to the file**,
      # which is stronger than "a small one".
      #
      # **It therefore answers the serialiser's question and not the
      # drawer's**, and `#grouped_by_hand?` below is the other one.
      # See there for the two-line truth table and for the defect that
      # separated them; they are deliberately **not** negations of each
      # other.
      def default_grouping? : Bool
        @groups.reject(&.terms.empty?) == Query.default_grouping(terms)
      end

      # Has the person touched the grouping at all -- including opening
      # a row they have not filled?
      #
      # **The drawer's question, and it is not `!default_grouping?`.**
      # The two came apart the moment an empty group could exist and be
      # invisible to serialisation, and a query holding one answers
      # **true to both**:
      #
      #     query                        default_grouping?  grouped_by_hand?
      #     +burl @home                  true               false
      #     +burl @home, one open row    true               true
      #     one `all` group of both      false              true
      #
      # The row is why this exists. `#with_exclusion` has two
      # overloads, and the one that names no group **re-defaults the
      # grouping** -- correct for a chip strip, and for a query with an
      # open row it silently deletes the row the person just made.
      # Press `+ group`, right-click a chip, row gone, nothing said.
      # Found by the group-rows lane reading the commit that relaxed
      # `#default_grouping?`, not by a failure (2026-09-11).
      #
      # It is a predicate rather than a condition composed at each call
      # site because the composed form is what drifts: the next surface
      # asking "is this ungrouped" reaches for the obvious name and
      # gets the serialiser's answer. Same shape as the `#copy_with`
      # note below -- a method exactly right for every caller it had,
      # met by a new caller with a different question.
      def grouped_by_hand? : Bool
        @groups != Query.default_grouping(terms)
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
      # The sort key that puts terms of one kind together and orders
      # them inside it, so two filter sets meaning one search are one
      # value. Projects, then contexts, then bare keys, then pairs,
      # then priorities -- written once here rather than implied in
      # four places.
      #
      # **The bucket is finer than the record type, and always has
      # been.** A project and a context are both `Tag` and get buckets
      # 0 and 1, because the bucket is what `.default_grouping` makes
      # an `Any` group of -- it is a kind of *chip a person sees*,
      # not a Crystal type. #519's `PairKey` takes bucket 2 on that
      # existing precedent rather than sharing `Pair`'s: `ike:` and
      # `ike:high` are two questions, so two chips of those kinds AND
      # rather than OR.
      #
      # Giving it its own bucket also makes this function injective
      # again, which sharing would not have: a `PairKey` and a `Pair`
      # with an empty value would produce one tuple, and
      # `.normalise_terms` keys on exactly this, so the wildcard would
      # silently swallow the pair. Nothing can mint an empty-valued
      # pair today -- `SmartView.term_of` refuses one and `Vocabulary`
      # never builds one -- and "nothing can today" is the premise
      # this repo keeps watching expire, so it is not the one holding
      # the key apart from the pair.
      def self.term_order(term : Term) : {Int32, String, String}
        case term
        in Tag      then {term.kind.project? ? 0 : 1, term.name, ""}
        in PairKey  then {2, term.key, ""}
        in Pair     then {3, term.key, term.value}
        in Priority then {4, term.letter.to_s, ""}
        in Question then {5, term.label, ""}
        in DueBound then {term.side.before? ? 6 : 7, term.day, ""}
        end
      end

      # The identity two terms are the same term by -- everything
      # except `exclude`, so `+home` and `-+home` collide and the
      # exclusion rule below decides which survives.
      def self.term_key(term : Term) : {Int32, String, String}
        term_order(term)
      end

      # One entry per term, sorted, **and exclusion wins**.
      #
      # `Place`'s rule one screen up, applied to terms for the reason
      # it gives: a filter set holding `+home` and `-+home` is a
      # contradiction only a UI bug or a hand-edited view produces, so
      # it needs a rule rather than a raise, and the two answers are
      # not symmetric -- showing what somebody asked to hide puts text
      # on screen they excluded on purpose.
      def self.normalise_terms(terms : Enumerable(Term)) : Array(Term)
        excluded = {} of {Int32, String, String} => Bool
        first = {} of {Int32, String, String} => Term
        terms.each do |term|
          key = term_key(term)
          first[key] ||= term
          excluded[key] = true if term.exclude
          excluded[key] ||= false
        end
        first.keys.sort_by! { |key| key }.map do |key|
          term_with_exclusion(first[key], excluded[key])
        end
      end

      # One term with its exclusion set, everything else untouched.
      #
      # Written once because three callers need it -- normalisation
      # above and both `#with_exclusion` overloads -- and a second
      # spelling of "rebuild this member with one field changed" is
      # three places for a new union member to be forgotten.
      def self.term_with_exclusion(term : Term, exclude : Bool) : Term
        case term
        in Tag      then Tag.new(kind: term.kind, name: term.name, exclude: exclude)
        in PairKey  then PairKey.new(key: term.key, exclude: exclude)
        in Pair     then Pair.new(key: term.key, value: term.value, exclude: exclude)
        in Priority then Priority.new(letter: term.letter, exclude: exclude)
        in Question then Question.new(state: term.state, exclude: exclude)
        in DueBound then DueBound.new(side: term.side, day: term.day, exclude: exclude)
        end
      end

      # The grouping that reproduces the pre-#507 rule exactly: one
      # `Any` group per kind of **included** term, plus one `All`
      # group holding every **excluded** term.
      #
      # **The exclusions are the half that is easy to get wrong**, and
      # getting it wrong silently widens every existing query. The old
      # `#chips_pass?` OR'd includes within a kind and ANDed across
      # kinds, but each exclusion rejected *independently* --
      # `-+home -+work` means neither. Dropping the exclusions into
      # their kind's `Any` group would make that "lacks home **or**
      # lacks work", which almost everything satisfies. They are one
      # `All` group because "not A and not B" is what a row of
      # crossed-out chips means, and `search_spec.cr` has asserted it
      # since #491.
      def self.default_grouping(terms : Enumerable(Term)) : Array(Group)
        normalised = normalise_terms(terms)
        included, excluded = normalised.partition { |term| !term.exclude }
        groups = included.group_by { |term| term_order(term)[0] }
          .to_a.sort_by! { |(bucket, _)| bucket }
          .map { |(_, members)| Group.new(join: Join::Any, terms: members) }
        groups << Group.new(join: Join::All, terms: excluded) unless excluded.empty?
        groups
      end

      # The groups a constructor's two arguments mean together.
      #
      # `tags:` is the default grouping over those terms and `groups:`
      # is explicit, so a caller passing both has said two things: the
      # explicit groups are kept as given and the loose terms are
      # folded in as the default grouping of themselves. Nothing is
      # dropped, which is the property that matters -- a term passed
      # and silently absent is the bug this whole one-storage design
      # is avoiding.
      def self.normalise_groups(groups : Enumerable(Group),
                                terms : Enumerable(Term)) : Array(Group)
        explicit = groups.map { |group|
          Group.new(join: group.join, terms: normalise_terms(group.terms))
        }.to_a
        explicit + default_grouping(terms)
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
                    tags : Enumerable(Term)? = nil,
                    groups : Enumerable(Group)? = nil,
                    case_sensitive : Bool? = nil,
                    context_lines : Int32? = nil,
                    include_archived : Bool? = nil) : Query
        # `tags:` and `groups:` are one field here, unlike in the
        # constructor: a copy naming either replaces the grouping
        # wholesale, and naming neither keeps it. Passing `tags:`
        # therefore *re-defaults* the grouping over those terms,
        # which is what every pre-#507 caller of
        # `copy_with(tags: ...)` already meant.
        #
        # **Which makes every surviving `copy_with(tags:)` call site a
        # flattening waiting for a group to exist** (burl-41 and the
        # group lane, 2026-09-11). `SearchDrawer#with_tag`,
        # `#without_tag` and `#toggle_tag_exclude` all end here with
        # `tags:`, and all three are correct *today* because nothing
        # can build a group yet. The day AC 3 ships a `+ group` row,
        # each of those gestures silently discards the grouping the
        # person just built -- no error, no conflict, a query that
        # parses. It is a migration the drawer owes, not a defect
        # here: those three are precisely the pre-#507 callers this
        # paragraph is about, and `#with_exclusion` is the verb
        # `#toggle_tag_exclude` should become.
        replaced = groups || (tags ? Query.default_grouping(tags) : @groups)
        Query.new(
          text: text || @text,
          kinds: kinds || @kinds,
          match: match || @match,
          scope: scope || @scope,
          groups: replaced,
          case_sensitive: case_sensitive.nil? ? @case_sensitive : case_sensitive,
          context_lines: context_lines || @context_lines,
          # #538. `#copy_with` carries every field or it is a silent
          # reset -- which is what `smart_view_spec`'s field-growth
          # tripwire exists to catch, and did.
          #
          # **Nameable as well as carried**, since the drawer's archived
          # toggle has to *change* it. `nil` means "keep", exactly as
          # `case_sensitive` above does and for its reason: the field is
          # a `Bool`, so `||` would read `false` as "unset" and make the
          # toggle one-way.
          include_archived: include_archived.nil? ? @include_archived : include_archived)
      end

      # --- the drawer's verbs (#507) --------------------------------
      #
      # The gestures the builder actually makes, named, because each
      # one has to normalise and because the alternative is every
      # surface composing `copy_with(groups:)` and growing its own
      # copy of the rules. burl-eb's drawer calls exactly these.
      #
      # **Two overloads where the group is optional, and that is not
      # sugar.** Adding a term *without* saying which group can only
      # mean "put it where the default grouping would", which places
      # it by kind; adding one *to group i* means group i. On a
      # default-grouped query the first is right and the second would
      # be wrong, because group 0 is whichever kind sorted first and
      # an `@context` does not belong in the projects group.

      # Add a term under the default grouping -- placed by its kind.
      def with_term(term : Term) : Query
        copy_with(groups: Query.default_grouping(terms + [term])).asking_questions_for(term)
      end

      # Add a term to one group, by index. Out of range is a no-op
      # rather than a raise: an index is a drawn row, and a row that
      # is gone by the time the click lands is the ordinary race, not
      # a programming error.
      def with_term(group : Int32, term : Term) : Query
        return self unless (0...@groups.size).includes?(group)
        replaced = @groups.map_with_index do |existing, index|
          index == group ? Group.new(join: existing.join, terms: existing.terms + [term]) : existing
        end
        copy_with(groups: replaced).asking_questions_for(term)
      end

      # A `?open` or `?done` chip added while the questions kind is off
      # turns it on (Paul, 2026-10-11: *"Turns the questions toggle
      # on"*). Without it the chip would match nothing, silently: only a
      # question line bears it, and with the kind off no question line
      # is read. Any other term leaves the kinds alone.
      protected def asking_questions_for(term : Term) : Query
        return self unless term.is_a?(Question)
        return self if @kinds.includes?(Kind::Questions)
        copy_with(kinds: @kinds + [Kind::Questions])
      end

      # The same rule over every term a query already holds, for a query
      # built in one piece rather than chip by chip, where
      # `#asking_questions_for` never ran: burl-mcp's `burl_search_query`
      # and `burl_view_create` (plan 369 backlog, burl-coordinator
      # 2026-11-19). Without it an agent's `?open` group answered nothing,
      # silently.
      def asking_questions : Query
        return self unless terms.any?(Question)
        return self if @kinds.includes?(Kind::Questions)
        copy_with(kinds: @kinds + [Kind::Questions])
      end

      # These kinds, and the mirror of `#asking_questions_for`: turning
      # the questions kind off takes its `?open` and `?done` chips with
      # it (Paul, 2026-11-05: *"The ?open chip goes too"*), because a
      # chip left behind would empty the result with nothing on screen
      # saying why. What the drawer's kind toggles call.
      def with_kinds(kinds : Enumerable(Kind)) : Query
        widened = copy_with(kinds: kinds)
        return widened if widened.kinds.includes?(Kind::Questions)
        return widened unless terms.any?(Question)
        widened.copy_with(groups: @groups.map { |group|
          Group.new(join: group.join, terms: group.terms.reject(Question).map(&.as(Term)))
        }.reject(&.terms.empty?))
      end

      # Every question, or those in one state: the questions kind alone,
      # with a `?open` or `?done` chip when a state is given. It is
      # public so a surface other than the search drawer can ask, as the
      # Updates view's "? open questions" filter will (REVIEW 1135 item
      # 11: *"built as the search's questions kind plus ?open, so both
      # share one engine"*).
      def self.questions(state : QuestionState? = nil) : Query
        Query.new(kinds: [Kind::Questions],
          tags: state ? [Question.new(state: state)] of Term : [] of Term)
      end

      # Remove a term wherever it is, and drop a group it empties.
      def without_term(term : Term) : Query
        replaced = @groups.map do |group|
          Group.new(join: group.join,
            terms: group.terms.reject { |held| Query.term_key(held) == Query.term_key(term) })
        end
        copy_with(groups: replaced.reject(&.terms.empty?))
      end

      # :ditto:, from one group only.
      def without_term(group : Int32, term : Term) : Query
        return self unless (0...@groups.size).includes?(group)
        replaced = @groups.map_with_index do |existing, index|
          next existing unless index == group
          Group.new(join: existing.join,
            terms: existing.terms.reject { |held| Query.term_key(held) == Query.term_key(term) })
        end
        copy_with(groups: replaced.reject(&.terms.empty?))
      end

      # Flip one group between `any` and `all`.
      def with_join(group : Int32, join : Join) : Query
        return self unless (0...@groups.size).includes?(group)
        copy_with(groups: @groups.map_with_index { |existing, index|
          index == group ? Group.new(join: join, terms: existing.terms) : existing
        })
      end

      # Append an empty group for the builder to fill.
      #
      # An empty group is dropped by every other verb here, so this is
      # the one place one can exist -- which is right: `+ group`
      # creates a row before it has terms, and the row is the thing
      # the person is about to fill.
      def with_group(join : Join = Join::Any) : Query
        Query.new(text: @text, kinds: @kinds, match: @match, scope: @scope,
          groups: @groups + [Group.new(join: join, terms: [] of Term)],
          case_sensitive: @case_sensitive, context_lines: @context_lines,
          include_archived: @include_archived)
      end

      def without_group(group : Int32) : Query
        return self unless (0...@groups.size).includes?(group)
        copy_with(groups: @groups.each_with_index.reject { |(_, index)| index == group }.map { |(group_held, _)| group_held }.to_a)
      end

      # Flip a term between included and excluded (#507 AC 3). Paul's
      # right-click, 2026-09-07.
      #
      # **An eighth verb rather than a composition**, and the reason is
      # not the obvious one. `without_term(g, t).with_term(g, t')`
      # looks equivalent and is not: `#without_term` drops a group it
      # empties, so excluding the **only** term in a group deletes that
      # group, shifts every later index down, and lands the re-added
      # term in whichever group now sits at `g`. Measured on
      # `[Any[+burl], All[@desk]]`, excluding `+burl` through the
      # composition gives `[All[-+burl, @desk]]` -- two groups become
      # one, and the term acquires a join nobody chose.
      #
      # Position, by contrast, was never the hazard: `normalise_terms`
      # sorts on `term_order`, which does not read `exclude`, so a flip
      # cannot move a term within its group either way.
      #
      # **No group named re-defaults the grouping**, which is what
      # keeps a chip strip a chip strip. The default grouping puts
      # includes in per-kind `Any` groups and every exclusion in one
      # `All` group, so a flip genuinely *moves* the term between
      # groups; replacing it where it sat would leave an exclusion
      # inside an `Any` group, and the view would start writing
      # `group:` lines because somebody right-clicked a chip.
      def with_exclusion(term : Term, exclude : Bool) : Query
        copy_with(tags: terms.map { |held|
          Query.term_key(held) == Query.term_key(term) ? Query.term_with_exclusion(held, exclude) : held
        })
      end

      # :ditto:, in one group and in place, so an explicit grouping
      # stays exactly as the person built it. Out of range is a no-op,
      # on `#with_term`'s reason.
      def with_exclusion(group : Int32, term : Term, exclude : Bool) : Query
        return self unless (0...@groups.size).includes?(group)
        copy_with(groups: @groups.map_with_index { |existing, index|
          next existing unless index == group
          Group.new(join: existing.join, terms: existing.terms.map { |held|
            Query.term_key(held) == Query.term_key(term) ? Query.term_with_exclusion(held, exclude) : held
          })
        })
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
      # An empty group is not a filter. `#with_group` appends one
      # for the builder to fill, so a query can hold a group and no
      # terms -- that is a row on screen, not a question, and running
      # it would return the whole notebook.
      #
      # **The questions kind alone is a search too** (plan 369, slice
      # 1): switching it on lists every question, and `?open` or `?done`
      # narrows that (Paul, 2026-10-11: *"Every question; ?open / ?done
      # narrow it"*). Questions are a population small enough to list,
      # which a body line is not. The engine lists only questions for
      # it, however many other kinds are lit.
      def runnable? : Bool
        !@text.blank? || !terms.empty? || @kinds.includes?(Kind::Questions) ||
          @kinds.includes?(Kind::Conflicts)
      end

      # The Conflicts view's query (plan 2052 S7): the conflicts kind and
      # nothing else -- no text, no chips. Its document says how many lines
      # owe an answer rather than what was searched for, lists the notes
      # newest conflict first, and has its own empty state.
      def conflicts_only? : Bool
        @kinds == [Kind::Conflicts] && @text.blank? && terms.empty?
      end

      # The query the footer's conflict chip opens (plan 2052 CONFLICTLIST).
      # It asks for archived notes too, because the chip counts every
      # unanswered line wherever it is: Paul's three were all on an
      # archived note, and a search that leaves archived notes out listed
      # none of them under a chip reading "3 conflicts". They come after
      # the live ones, in the archived band.
      def self.conflicts_view : Query
        new(kinds: [Kind::Conflicts], include_archived: true)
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
      #
      # `Questions` counts as a task-line kind here, and nowhere else: a
      # question is one task on its heading line (plan 308), a row
      # rather than a place in a document, and frame Q2-r2 draws a
      # questions-only result with no context rows. It stays out of
      # `Kind#task_line?` because that predicate also picks which hits
      # the tag gesture and `burl_search_query`'s task projection read.
      def task_only? : Bool
        !@kinds.empty? && @kinds.all? { |kind| kind.task_line? || kind.questions? }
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
        Regex.new(@text, regex_options)
      rescue ArgumentError
        nil
      end

      # The case flag as PCRE2 options. The one place the field turns
      # into behaviour, so both match modes read it from here rather
      # than each deciding.
      def regex_options : Regex::Options
        @case_sensitive ? Regex::Options::None : Regex::Options::IGNORE_CASE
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
