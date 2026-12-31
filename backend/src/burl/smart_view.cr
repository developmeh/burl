require "./blocks"
require "./note"
require "./notes"
require "./search"
require "./search_query"

module Burl
  # A smart view (#500, #26): a saved filter set that travels with the
  # `.burl` until deleted, stored as a note of `Note::VIEW_FORMAT` whose
  # body is one clause per line -- and this module is the grammar of
  # that line.
  #
  # ## Why a note, and why one clause per block (ADR-0041, amended)
  #
  # Paul, 2026-09-10: *"consider each filter or search/regex is its own
  # addressable content for the smart view ... so conflicts are each
  # clause."* A clause that is its own addressable content is a block:
  # it has a `stable_id`, a fractional `ordinal` that converges between
  # two offline devices by the mechanism sibling order already uses,
  # and the drain's three tiers run over it. Two people editing
  # different clauses of one view merge with no decision; a clause
  # changed on both sides queues in `merge_conflicts` with a real
  # `block_stable_id`, and nothing here is written -- all of it is
  # inherited by being a note. The alternative, a root-field object,
  # cannot own blocks (`blocks.note_id` is `NOT NULL REFERENCES notes`)
  # and would have to reimplement them.
  #
  # ## Every clause is a set element, and nothing refers to anything
  #
  # **No clause may depend on another clause.** That is the invariant
  # per-clause merging rests on, and it is why a duplicate is harmless
  # rather than a conflict: two people who each add `+burl` offline
  # drain to two surviving blocks that parse to one tag, because
  # `Query` normalises on construction. Order is irrelevant to the
  # query and kept for the person.
  #
  # The rule that falls out, written down because #507 nearly broke
  # it: **a clause may not refer to another clause by anything a
  # serialiser computes.** A group numbered by position was the
  # tempting shape and it fails two ways, one loud and one silent.
  # Loud: two people each add a group, both get index 3, and whichever
  # declaration the drain orders first governs the other's terms --
  # on the other device the roles reverse, so the two copies converge
  # to *different views*. Silent, and worse: mine removes group 1
  # while theirs adds a term to group 2. Renumbering on serialise
  # lands theirs' clause in what mine now calls group 2 and used to
  # call group 3. Clean drain, no conflict, and a query nobody built
  # that parses perfectly -- the "composes to a query nobody typed"
  # failure Paul's no-Diff3 rule closed for `find:`, arriving through
  # an index instead.
  #
  # So a group is **one line**, terms inside it, no cross-line
  # reference at all. Two people each adding a group get two lines,
  # both survive, both AND'd, which is what already happens when two
  # people each add a tag. Two people editing *the same* group queue
  # as one conflict, which the no-Diff3 rule below already says is
  # right for a structured value.
  #
  # ## The line
  #
  # todo.txt's own `key:value` shape, the drawer's vocabulary as the
  # keys, so the file speaks nothing it does not already speak:
  #
  #     find:burl
  #     match:regex
  #     case:sensitive
  #     kind:titles
  #     kind:tasks
  #     in:+<stable_id>
  #     in:-<stable_id>
  #     tag:+burl
  #     tag:-@home
  #     pair:ike:sched
  #     pair:-due:7d
  #     prio:(B)
  #     prio:-(C)
  #     group:any:+burl @desk ike:sched (B)
  #     group:all:-+home -+work
  #     group:any
  #     lines:1
  #
  # One `kind:` line per lit kind, deliberately: toggling `body` off
  # touches one block, so two people toggling *different* kinds never
  # collide -- the per-clause rule showing up in the format itself. A
  # scope names a stable id and never a title, so a rename cannot touch
  # a clause. `match:` absent means text.
  #
  # **Every clause is absent when it is the default**, which is what
  # makes a body written by an older build round-trip through a newer
  # one byte for byte. `case:` is the sharp one: it is written only
  # when it disagrees with `match`, because `Query#case_sensitive`
  # defaults to `match.regexp?` and a `match:regex` view already on
  # disk carries no case line and has to keep reading back
  # case-sensitive.
  #
  # ## A term token, and why the separator is a space
  #
  # Inside a `group:` line the terms are separated by **whitespace**,
  # and each token is exactly what `Search::Term#label` spells, with a
  # leading `-` for an exclusion. That is todo.txt's own tokenisation
  # rather than a choice, and the shard's own patterns are why it is
  # exact:
  #
  #     PROJECT   = /(?:\A|\s)\+(\S+)/
  #     CONTEXT   = /(?:\A|\s)@(\S+)/
  #     KEY_VALUE = /(?:\A|\s)([^\s:]+):([^\s:]+)(?=\s|\z)/
  #
  # Every token a task line can carry is whitespace-free, a priority
  # is `(B)`, and a pair's halves contain no colon either. So a space
  # cannot appear inside a term that could ever match anything.
  #
  # **A comma could not have been the separator**, and this is not
  # hypothetical: a project or context name is `\S+` and may contain
  # one. `@desk,` is a real context in this repo's demo corpus, pinned
  # across 33 render `.rules` files, so `group:any:+burl,@desk,,@home`
  # would have been ambiguous on a fixture that already exists.
  # `ui/spec/render/rules.cr` separates on ` | ` in three places for
  # the neighbouring reason, after `searches-kinds-filtered` failed as
  # `expected ["tasks", "tags"], got ["tasks, tags"]`. Space is chosen
  # over ` | ` here because the regexes above make it *exact* for this
  # population, where rules.cr separates arbitrary label text.
  #
  # A `group:` line with no terms -- written `group:any`, no trailing
  # colon -- is an **empty group**, a row `+ group` drew that the
  # person has not filled. It is kept rather than dropped:
  # `Search.group_passes?` returns true for one, and
  # `Query#with_group` is the verb that makes one.
  #
  # ## Loose clauses and `group:` lines may share a body
  #
  # A loose `tag:`, `pair:` or `prio:` clause means *the default
  # grouping of these terms*, and `Query.new(tags:, groups:)` already
  # folds the two together: explicit groups as given, loose terms as
  # one more default grouping, nothing dropped. So a stray loose
  # clause landing beside `group:` lines after a drain needs no rule
  # of its own and refuses nothing.
  #
  # It does mean a mixed body is **not** byte-stable: re-serialising
  # it writes every group as a `group:` line, because a query holding
  # explicit groups is not `#default_grouping?`. One pass, then a
  # fixed point -- which is the property that matters, and
  # `smart_view_spec.cr` asserts it rather than the stronger one.
  #
  # ## Refuse, do not guess (ADR-0039)
  #
  # A line that does not parse is kept and reported, never dropped and
  # never repaired; an unknown key is kept and ignored, so a file
  # written by a build with one more clause kind than this one still
  # opens here and loses nothing on the way back. `Parsed#refused`
  # lists refusals **in the order the body carries them**, so what a
  # person is shown reads down their own file.
  #
  # ## No Diff3 inside a clause
  #
  # Paul, 2026-09-10: a clause changed on both sides queues, full stop.
  # The drain's second tier composes disjoint character edits on one
  # line, which is right for prose and wrong for a structured value --
  # `find:burl` against `find:burl notes` composes to a query nobody
  # typed, and it parses. `Import#merge_blocks` skips that tier for a
  # note of this format; `smart_view_import_spec.cr` builds the
  # collision and asserts the queue.
  #
  # That rule is also what makes a one-line group safe. A group is a
  # structured value, so two people editing one queue rather than
  # compose -- the alternative, composing `group:any:+burl` with
  # `group:all:+burl @home`, is exactly the query nobody typed.
  module SmartView
    FIND  = "find"
    MATCH = "match"
    CASE  = "case"
    KIND  = "kind"
    IN    = "in"
    TAG   = "tag"
    PAIR  = "pair"
    PRIO  = "prio"
    GROUP = "group"
    LINES = "lines"
    # #538. Two states, not three: "only archived" is not something
    # anybody has asked for, and a key that spells it would be a
    # population invented here rather than named by a person.
    ARCHIVED = "archived"
    # Plan 369: `question:?open`. A key of its own, so a build older
    # than the questions kind reports the line as one it does not know
    # (ADR-0039, "refuse, do not guess") rather than reading the view as
    # a broader search than it was.
    QUESTION = "question"

    # **There is no list of keys** (#557). There was one, `KEYS`, checked
    # before `#parse`'s `case key`, and a key with a constant and a `when`
    # arm but missing from it was read as unknown and dropped: #538's
    # `archived:` round-tripped to its default that way, silently. Now
    # the `case` is the registry: a key is known exactly when it has an
    # arm, and its `else` is what classifies a line `UnknownKey`. There
    # is no second list for a new key to be left out of.

    # The keys whose value is one `Search::Term`. Written once because
    # `#serialize` and `#parse` both need exactly this set, and a key
    # in one and not the other is a silent half-feature.
    TERM_KEYS = [TAG, PAIR, PRIO, QUESTION]

    MATCH_REGEX = "regex"

    CASE_SENSITIVE   = "sensitive"
    CASE_INSENSITIVE = "insensitive"

    # The only value `archived:` takes. Absent means excluded, which
    # is the default and therefore writes no line at all -- the rule
    # this file states at the top and keeps for every clause.
    ARCHIVED_INCLUDE = "include"

    # What a body parsed to: the query, and the lines it could not
    # read, in body order.
    # **One body line, in body order, and every line has exactly one**
    # (#531, ADR-0039).
    #
    # The shape test is why this exists. Four of burl's five grammars
    # parse a body into something the same shape as the body -- a
    # todo.txt line to a line, a block to a line, a PlantUML line to one
    # element -- so writing is *carrying* and keeping a line you did not
    # understand is free. This one parses a body into a `Search::Query`,
    # a different shape, so writing is *regeneration* and regeneration
    # can only emit what the writer knows how to spell. An unrecognised
    # line had nowhere to live between the two, and #530 was the data
    # loss that followed.
    #
    # `PlantUML::Unsupported` is the worked example this copies
    # (`plantuml/src/plantuml/unsupported.cr`): the element carries its own
    # bytes and its own reason, so a caller can reproduce it, count it
    # or name it without going back to the file.
    enum ElementKind
      # Read into the query -- or understood and deliberately dropped,
      # which an empty `group:` line is. Either way `#serialize` owns
      # whether it comes back, so this is the one kind `.rewrite` does
      # not carry.
      Clause
      # A key this build does not know. ADR-0039's first population.
      UnknownKey
      # A key it knows whose value would not parse. The second, and the
      # only one `Parsed#refused` ever held.
      UnreadableValue
      # Blank, or no `:` at all. Not a clause and not a gap: nothing
      # promised to understand it, so there is nothing to report. It is
      # still carried, because bytes and position are the ADR's claim
      # about every line and not only about the interesting ones.
      NotAClause
    end

    # `index` is the line's position in the body, and it is stored
    # rather than taken from the array because **`#gaps` is filtered**:
    # in the sequence, position and index agree; in anything selected
    # out of it they do not, and the margin mark this exists for needs
    # to say WHICH line. A caller reading array position off a filtered
    # list would be right until the first body with two gaps in it.
    record Element, index : Int32, source : String, kind : ElementKind do
      # Whether `#serialize` owns this line. The question `.rewrite`
      # asks, and the reason `#contributed?` -- which answered it by
      # re-parsing the body and matching strings -- is gone.
      def clause? : Bool
        kind.clause?
      end

      # A line this build could not read, either way round. **ADR-0039's
      # reporting half, and it has no asker yet.**
      #
      # Paul has decided an unsupported clause gets a mark in the
      # margin; it is unscheduled rather than undecided, and #531
      # deliberately does not draw it. So this method and `#gaps` below
      # are reachable from specs alone today, which is the profile
      # `checks.burl-unreachable` reports and the category #518's
      # phase-0 pass deletes on. **Do not delete it on that evidence:**
      # the mark cannot be built until something can be asked, and this
      # is the something. When the mark lands, this gets its caller.
      def gap? : Bool
        kind.unknown_key? || kind.unreadable_value?
      end
    end

    # A parsed body: the query it asks for, and **every line of it, in
    # order, each represented exactly once** (#531).
    #
    # `#refused` is derived rather than stored, and keeps the name and
    # the meaning it has always had -- a known key whose value would not
    # parse. Its one production reader is `.rewrite` below... and since
    # #531, not even that: it is kept because twenty examples spell it
    # and because it is the narrower of the two questions a caller can
    # ask. **The ticket said the drawer reads it for refusal reporting.
    # It does not; nothing in `ui/` has ever read it.**
    record Parsed, query : Search::Query, elements : Array(Element) do
      # The lines this build could not read, whichever way round, in
      # body order. ADR-0039's reporting half -- see `Element#gap?` for
      # why it has no caller yet and must not be deleted for that.
      def gaps : Array(Element)
        elements.select(&.gap?)
      end

      # A known key whose value would not parse. The older, narrower
      # half of `#gaps`, unchanged in meaning since before the element
      # model existed.
      def refused : Array(String)
        elements.select(&.kind.unreadable_value?).map(&.source)
      end

      # A key this build does not know -- the half that could never be
      # reported before #531, because `.parse` skipped such a line
      # before anything recorded it.
      #
      # **`unknown_keys` rather than `unknown`, because `Parsed` is a
      # name this codebase already uses twice.** `SearchDrawer::Parsed`
      # has an `unknown` member meaning unresolved `in:` note titles,
      # read in `app_search.cr`; this one would have meant unknown
      # clause keys. Two records, one member name, two meanings, both
      # reachable from `ui/`.
      def unknown_keys : Array(String)
        elements.select(&.kind.unknown_key?).map(&.source)
      end
    end

    # The word a kind is written as, and the kind a word names.
    # `Burl::UI::SearchDrawer.kind_label` is a second copy, the word on screen,
    # kept apart so that it can change without changing what a file reads as
    # (`ui/spec/search_drawer_spec.cr` holds them equal).
    def self.kind_word(kind : Search::Kind) : String
      case kind
      in .titles?    then "titles"
      in .body?      then "body"
      in .tasks?     then "tasks"
      in .tags?      then "tags"
      in .questions? then "questions"
      in .conflicts? then "conflicts"
      end
    end

    def self.kind_of(word : String) : Search::Kind?
      Search::Kind.each { |kind| return kind if kind_word(kind) == word }
      nil
    end

    # The word a join is written as, and the join a word names. `any` and
    # `all` are what `Search::Join`'s own comment says a person sees;
    # `SearchDrawer.join_label` is the second copy, on `.kind_word`'s terms.
    #
    # Spelled with the members rather than with `in .any?` like
    # `#kind_word` above, because `Performance/AnyInsteadOfEmpty` reads
    # that predicate as `Enumerable#any?` and fires. Fixed rather than
    # disabled, on `.ameba.yml`'s own precedent -- the findings it
    # records were "fixed rather than configured away", and the
    # members are the clearer spelling anyway.
    def self.join_word(join : Search::Join) : String
      case join
      in Search::Join::Any then "any"
      in Search::Join::All then "all"
      end
    end

    def self.join_of(word : String) : Search::Join?
      Search::Join.each { |join| return join if join_word(join) == word }
      nil
    end

    # The key a loose clause writes a term under.
    #
    # **A `PairKey` writes under `pair:` too, and gains no clause key
    # of its own.** The token carries the distinction already -- a
    # trailing colon with nothing after it -- so `pair:ike:` and
    # `pair:ike:high` are told apart by `.term_of` rather than by the
    # key. A fifth key would have been a second way to say the same
    # thing, and `.parse`'s `term_key(term) == key` guard would then
    # have to refuse the crossed pairings, which is work a grammar
    # does not need to invent for itself.
    def self.term_key(term : Search::Term) : String
      case term
      in Search::Tag      then TAG
      in Search::PairKey  then PAIR
      in Search::Pair     then PAIR
      in Search::Priority then PRIO
      in Search::Question then QUESTION
      in Search::DueBound then PAIR
      end
    end

    # One term as a token: `#label`, with `-` for an exclusion.
    #
    # The same token in a loose clause and inside a `group:` line, so
    # there is one grammar to read rather than two that can drift. A
    # priority is `(B)` here as well as in a group, which is what
    # `Priority#label` already spells and what todo.txt writes.
    def self.term_token(term : Search::Term) : String
      "#{term.exclude ? "-" : ""}#{term.label}"
    end

    # A token back into a term, or nil. Self-describing by sigil: `+`
    # a project, `@` a context, `(X)` a priority, a remaining
    # `key:value` a pair, and a bare `key:` the wildcard over that
    # key (#519).
    def self.term_of(token : String) : Search::Term?
      exclude = token.starts_with?('-')
      bare = exclude ? token[1..] : token
      return nil if bare.size < 2
      case bare[0]
      when '+' then Search::Tag.new(kind: Search::TagKind::Project, name: bare[1..], exclude: exclude)
      when '@' then Search::Tag.new(kind: Search::TagKind::Context, name: bare[1..], exclude: exclude)
      when '?'
        # `?open`, `?done` and `?stale` (plans 369 and 1303), exactly: the
        # state words are Paul's, and any other `?` word is refused rather
        # than read as one of them. Free before this arm, because `?open`
        # has no colon and so was always refused below.
        state = Search::QuestionState.of_word?(bare[1..])
        state && Search::Question.new(state: state, exclude: exclude)
      when '('
        # Any single character, not `A`-`Z`: `Priority` takes a `Char`
        # and says nothing about its range, so validating here would
        # make `#serialize` and `#parse` disagree about one somebody
        # minted, and a lossy round trip is worse than a letter no
        # todo.txt reader will match.
        return nil unless bare.size == 3 && bare[2] == ')'
        Search::Priority.new(letter: bare[1], exclude: exclude)
      else
        key, sep, value = bare.partition(':')
        return nil if sep.empty? || key.empty?
        if side = Search::DueSide.of_word?(key)
          # A due bound is a day, or nothing: `due_before:tomorrow` is a
          # typo to refuse, not a pair that no task carries.
          return nil unless Todotxt.parse_date(value)
          return Search::DueBound.new(side: side, day: value, exclude: exclude)
        end
        # **An empty value half is the wildcard, and this line is why
        # it needed no new spelling** (#519). Before it, `ike:` was
        # refused here -- so the token was already unusable for
        # anything else, and giving it a meaning could not collide
        # with a view anybody had saved. A key with no colon at all
        # is still refused, because `ike` on its own is a word and
        # not a filter.
        return Search::PairKey.new(key: key, exclude: exclude) if value.empty?
        Search::Pair.new(key: key, value: value, exclude: exclude)
      end
    end

    # An `in:` clause's value back into a `Place`, or nil. `+id`
    # includes the subtree rooted at that stable id, `-id` excludes it
    # -- the spelling `#serialize` writes.
    #
    # Public, and beside `.term_of` rather than inlined in `.parse`,
    # for the reason `.term_of` is: a second reader of this grammar
    # must reach the *parser* and not a copy of it. `MCP::Tools` takes
    # its `in` argument as these same tokens, so a scope entry a model
    # types and one a saved view carries are read by one function --
    # and a sign this stopped accepting would stop being accepted in
    # both places at once rather than in one of them.
    def self.place_of(value : String) : Search::Place?
      return nil unless signed_value = signed(value)
      exclude, stable_id = signed_value
      return nil if stable_id.empty?
      Search::Place.new(stable_id: stable_id, exclude: exclude)
    end

    # The clauses of `query`, one per line, in a fixed order so two
    # serialisations of one query are one body.
    def self.serialize(query : Search::Query) : Array(String)
      lines = [] of String
      lines << "#{FIND}:#{query.text}" if query.text?
      lines << "#{MATCH}:#{MATCH_REGEX}" if query.match.regexp?
      # Only when it disagrees with `match`. See "The line" above: the
      # welded default is a constraint from disk, not a preference.
      unless query.case_sensitive == query.match.regexp?
        lines << "#{CASE}:#{query.case_sensitive ? CASE_SENSITIVE : CASE_INSENSITIVE}"
      end
      # Every kind lit is the default and reads back as itself from no
      # `kind:` line at all, so it writes none: a view kept from an
      # untouched drawer is one `find:` line, not five.
      unless query.kinds == Search::Query::DEFAULT_KINDS
        query.kinds.each { |kind| lines << "#{KIND}:#{kind_word(kind)}" }
      end
      query.scope.each do |place|
        lines << "#{IN}:#{place.exclude ? '-' : '+'}#{place.stable_id}"
      end
      if query.default_grouping?
        # Loose clauses, byte-identical to what every view already on
        # disk carries -- which is what keeps `SmartView.rewrite`'s
        # pairing of clause text to block id intact for those views.
        query.terms.each { |term| lines << "#{term_key(term)}:#{term_token(term)}" }
      else
        # **An unfilled row is not a filter, so it is not written.** A
        # `group:` line with no terms says nothing the file needs to
        # record, and writing one costs twice: it is a block that means
        # nothing, and several of them arrive after a drain where two
        # people each opened a row, so the *file* would decide how many
        # empty rows the drawer draws. `Query#with_group` still makes
        # one and the engine still passes it -- the live query is where
        # an open row belongs. It simply does not survive a save, which
        # is the right answer for a row nobody finished.
        query.groups.reject(&.terms.empty?).each { |group| lines << group_clause(group) }
      end
      lines << "#{LINES}:#{query.context_lines}" if query.context_lines != Search::DEFAULT_CONTEXT_LINES
      # Written only when it is not the default, like every clause
      # above it: a view that says nothing about archiving excludes
      # them, so the absence IS the setting.
      lines << "#{ARCHIVED}:#{ARCHIVED_INCLUDE}" if query.include_archived?
      lines
    end

    # One group as one line. No trailing colon for an empty group, so
    # `group:any` is the row `+ group` drew.
    def self.group_clause(group : Search::Group) : String
      return "#{GROUP}:#{join_word(group.join)}" if group.terms.empty?
      "#{GROUP}:#{join_word(group.join)}:#{group.terms.map { |term| term_token(term) }.join(' ')}"
    end

    def self.body(query : Search::Query) : String
      Blocks.join(serialize(query))
    end

    # What a kept search is called when nobody named it.
    #
    # `SEARCH "invoice" +burl`: the panel's word, then the subject the
    # result document's own header names. It was `SearchSource#label` in
    # `ui/`, and it is here because a **second door opened onto this**
    # (#540): `burl_view_create` keeps a slice a person asked for, and a
    # view kept that way must be the same note as one kept from the
    # drawer -- same parent, same body, same title. Two doors onto one
    # thing that disagree about what they produce is #510's whole
    # lesson, and the cheapest way not to have that argument is for
    # there to be one function rather than two that match today.
    #
    # A UI word in the backend, and it belongs here anyway: the moment a
    # search is kept, this string is a row in `notes` that travels in
    # the merkle and shows up on another machine. It is data, not
    # chrome.
    def self.default_title(query : Search::Query) : String
      subject = Search::Document.subject(query)
      subject.empty? ? "SEARCH" : "SEARCH #{subject}"
    end

    # Keep `query` as a view, and it is the *only* way one is minted.
    #
    # **Parent `nil` -- the root -- is not the caller's choice.** Where a
    # kept view lives is a property of the feature rather than of who
    # kept it, so this takes no parent argument to be inconsistent
    # about. `Note::VIEW_FORMAT` for the same reason, and because that
    # value is deliberately outside `Note::FORMATS`: a view is made by
    # keeping a search, never by switching a note's format, and a
    # function that mints one is the only place that distinction can be
    # kept honest.
    #
    # `title` is the one half a caller may supply, defaulting to
    # `.default_title`, because a person asking for a slice to be kept
    # may well have named it -- and an unnamed save through either door
    # produces the identical note.
    def self.create!(notes : Burl::Notes, query : Search::Query,
                     title : String? = nil) : Burl::Note
      notes.create(nil, title || default_title(query),
        body: body(query), format: Burl::Note::VIEW_FORMAT)
    end

    # The clauses of `query` as `{stable_id?, text}` pairs, carrying over
    # the id of the block that already spells each line -- the shape
    # `Notes#set_body_lines` takes, and the only safe way to *edit* a
    # kept view (#507).
    #
    # ## Why editing cannot go through `#set_body`
    #
    # `Notes#set_body` matches blocks across two versions by **index
    # equality**, and says so at length: an edit that shifts lines
    # "re-mints every id below the caret, because index equality is what
    # it is". Its comment calls that the price of not guessing, and for
    # prose it is -- a re-minted paragraph is a paragraph somebody
    # rewrote.
    #
    # For a view it is not a price, it is the loss of the feature. A
    # clause is addressable content on purpose (Paul, 2026-09-10: *"each
    # filter or search/regex is its own addressable content ... so
    # conflicts are each clause"*), so removing one chip through
    # `#set_body` would re-mint the `stable_id` of every clause under it.
    # The other copy does not see one clause removed and the rest
    # untouched; it sees N clauses deleted and N unrelated ones created,
    # applies that confidently, and queues nothing. A person editing the
    # same view over there loses their clause with nothing to notice, and
    # the machine that made the edit sees a file that is perfect. Only
    # the second copy can tell.
    #
    # ## Why pairing by text is not the guess ADR-0016 rejects
    #
    # What ADR-0016 part 3 refuses is *matching blocks across two
    # versions* by similarity -- deciding this paragraph descends from
    # that one, a guess that fails silently and worst when it matters
    # most. Nothing here is similar-to: `#serialize` is total and
    # deterministic, so a clause line either survives an edit **byte for
    # byte** or it does not exist any more, and a line that is not
    # already in the note is genuinely new. Exact equality on a
    # generated, order-fixed vocabulary is not a guess; it is the same
    # "produce a new block where the answer is not certain" rule, one
    # layer up, where certainty is available.
    #
    # Ids are consumed from a pool rather than looked up, so a body
    # hand-edited into two identical clauses hands its two ids to the two
    # occurrences rather than one id to both -- `#set_body_lines` would
    # refuse the duplicate, and a view that opens is worth more than a
    # view that is tidy.
    # ## A line this build did not write is carried, not dropped (#530)
    #
    # This used to map over `serialize(query)` alone, which meant the
    # output could only ever contain lines *this* build knows how to
    # write. Anything else in the note -- a clause kind from a newer
    # build, a line somebody typed by hand, a known key whose value will
    # not parse -- was absent from the result and gone from the file on
    # the next write. A **no-op** write was enough: parse a body and hand
    # the same query straight back, and the line went.
    #
    # `smart_view.cr`'s own `:145` promised the opposite. The half that
    # was true is about a *read*: parsing writes nothing, so the line
    # survives being opened. The half that was false is this method.
    #
    # **The rule for telling a removed clause from an unrecognised
    # line**, which is the whole problem: *did this line contribute to
    # the query?* A line that parsed into the query and is now absent
    # from `serialize` was **removed by a person**, and dropping it is
    # the point. A line that never contributed cannot have been removed
    # that way, so its absence says nothing and it is carried.
    #
    # That covers **both** populations the parser fails on, and they are
    # easy to conflate: an unknown key (`colour:red`), which `.parse`
    # skips before recording anything, and a known key with a value that
    # will not parse (`kind:bodies`), which lands in `Parsed#refused`.
    # Only the first was in #530's report; the second is the same loss
    # and is fixed here rather than left for somebody to find twice.
    #
    # `.parse` is called rather than a second is-this-a-clause table
    # being written here, for the reason `#kind_word` gives about the
    # drawer and the file: two tables that must agree are two tables
    # that will not.
    #
    # **Position is kept by walking `existing`**, not by appending. The
    # ADR asks for position and bytes, and a carried line appended to the
    # end has neither. Lines `serialize` produces that were not in the
    # note at all are genuinely new and go after, in its order.
    #
    # ### Deliberately undone here: the reporting half
    #
    # ADR-0039 asks for two things and this is one of them. *"An
    # unrecognised line keeps its position and its bytes"* is what this
    # method now does. *"The parser can be asked whether it understood
    # everything, and callers that render are expected to ask"* is not
    # done: an unknown key still never reaches `Parsed#refused`, so
    # nothing can report it and no caller asks.
    #
    # **Putting unknown keys into `refused` would satisfy reporting and
    # not preservation**, because nothing maps `refused` back into a
    # body -- which is exactly why this fix could not be done there.
    # Real compliance is `.parse` returning a **sequence** of
    # known-clause-or-unsupported-line in body order, with this method
    # mapping over that instead of over two inputs it has to reconcile.
    # That is a structural change to a parse result and to every caller,
    # it is a different piece of work, and ADR-0039 is still **Proposed**
    # rather than Accepted -- so whether this grammar adopts its element
    # model is a decision somebody takes, not a gap to fill quietly.
    def self.rewrite(parsed : Parsed, query : Search::Query,
                     existing : Array(Blocks::Block)) : Array({String?, String})
      pool = {} of String => Array(String)
      existing.each { |block| (pool[block.text] ||= [] of String) << block.stable_id }
      take_id = ->(line : String) {
        ids = pool[line]?
        (ids && !ids.empty?) ? ids.shift : nil
      }

      # **`serialize` stays the backbone.** An earlier build of this
      # walked the note's blocks instead and put carried lines back
      # correctly, but it also imposed the note's order on the clauses
      # the query owns -- so a group *edited* in place became a new
      # string, counted as new, and moved below its neighbour. That
      # broke "keeps every id when a group is edited beside its
      # neighbours", which is the example guarding exactly that.
      #
      # Position for a clause is `serialize`'s business and always was.
      # Position for a carried line is this method's, and only this
      # method knows it. Keeping the two separate means **a body with
      # nothing unrecognised in it comes out byte-identical to what this
      # method produced before #530** -- the fix cannot regress a note it
      # has no reason to touch.
      backbone = serialize(query)

      # **Carried lines come from `parsed`, not from `existing` (#531).**
      # That is the whole ticket. Before this they were recovered by
      # re-parsing the note's own blocks inside this method and matching
      # strings, so an unrecognised line survived a write because
      # `.rewrite` happened to be handed the blocks -- a side channel,
      # not a property of the grammar. Any future writer not given them
      # reintroduced #530 exactly. Now the parse result represents the
      # line, and `existing` is **only** the id pool: hand this an empty
      # one and preservation still holds, which is the test that
      # separates the grammar from the side channel.
      carried = [] of {Int32, String}
      ahead = 0
      parsed.elements.each do |element|
        if element.clause?
          ahead += 1
        else
          carried << {ahead, element.source}
        end
      end

      result = [] of {String?, String}
      next_carried = 0
      flush = ->(upto : Int32) {
        while next_carried < carried.size && carried[next_carried][0] <= upto
          result << {nil, carried[next_carried][1]}
          next_carried += 1
        end
      }
      backbone.each_with_index do |line, i|
        flush.call(i)
        result << {nil, line}
      end
      # Anything anchored past the last clause, including a note whose
      # clauses were all removed.
      flush.call(Int32::MAX)
      # **Ids are drawn in output order, from text, exactly as before.**
      # Keyed on the line's bytes rather than on its position, which is
      # a decided question rather than an incidental one: three examples
      # hold it -- "pairs the new clause forms by text like any other"
      # names it, "hands two ids to two identical clauses rather than
      # one id to both" pins the duplicate case, and "keeps the
      # surviving clauses' ids when one is removed from the middle"
      # states the alternative and rejects it in as many words, *"which
      # is where a positional rewrite would re-mint them"*. #531 changes
      # where the lines come from and deliberately not how they are
      # identified.
      result.map { |(_, line)| {take_id.call(line), line} }
    end

    # A body back into a query, and since #531 a body back into the
    # SEQUENCE of its own lines as well -- every one represented once,
    # in order, whether or not this build could read it.
    #
    # Blank lines and lines with no `:` are not clauses and are carried;
    # an unknown key is carried and now reported; a known key with a
    # value that does not parse is carried and was always reported. No `kind:` line at all means every kind, so
    # a view saved from a drawer with all four lit reads back the same.
    #
    # One pass, because no clause depends on another one. Loose terms
    # and explicit groups are both collected and handed to
    # `Query.new`, which folds them: the groups as given, the loose
    # terms as one more default grouping.
    def self.parse(body : String) : Parsed
      text = ""
      match = Search::Match::Text
      case_flag = nil.as(Bool?)
      kinds = [] of Search::Kind
      scope = [] of Search::Place
      terms = [] of Search::Term
      groups = [] of Search::Group
      context = Search::DEFAULT_CONTEXT_LINES
      include_archived = false
      refused = [] of String
      elements = [] of Element
      # **Every branch below is untouched, and the element is decided
      # from the outside.** A line that adds to `refused` on this pass
      # is an unreadable value; one that does not is a clause. Reading
      # the delta rather than threading a flag through fourteen `when`
      # arms means a future arm gets its element for nothing -- and a
      # new arm that forgets to would be the way this rots.
      # **An empty body has no lines, and `Blocks.split` disagrees.**
      # It answers `[""]` for `""`, which is its representation of
      # emptiness rather than a line anybody typed -- and carrying it
      # would put a blank line above the clauses of any view whose body
      # was empty when it was rewritten. Found by a mutation aimed at
      # something else: reverting the sequence source made an example
      # fail with a leading `{nil, ""}` that had nothing to do with the
      # mutation. A blank line INSIDE a body is still a line and is
      # still carried; this is only the degenerate whole-body case.
      (body.empty? ? [] of String : Blocks.split(body)).each_with_index do |line, index|
        if line.blank?
          elements << Element.new(index, line, ElementKind::NotAClause)
          next
        end
        key, sep, value = line.partition(':')
        if sep.empty?
          elements << Element.new(index, line, ElementKind::NotAClause)
          next
        end
        key = key.strip
        was_refused = refused.size
        # **`find:` keeps its value verbatim; every other clause strips
        # its own.** `Query#text` is deliberately not normalised -- a
        # trailing space is a legitimate substring to search for, and
        # `Match::Regexp` makes every character load-bearing -- so
        # stripping here would make a query with one unrepresentable,
        # which is a round trip that silently changes what a saved
        # view asks for. Found by the every-field round-trip property
        # rather than by reading, and it predates #507.
        raw = value
        value = value.strip
        case key
        when FIND then text = raw
        when MATCH
          if value == MATCH_REGEX
            match = Search::Match::Regexp
          else
            refused << line
          end
        when CASE
          case value
          when CASE_SENSITIVE   then case_flag = true
          when CASE_INSENSITIVE then case_flag = false
          else                       refused << line
          end
        when KIND
          if kind = kind_of(value)
            kinds << kind
          else
            refused << line
          end
        when IN
          if place = place_of(value)
            scope << place
          else
            refused << line
          end
        when TAG, PAIR, PRIO, QUESTION
          # The key says which member the token must be, so `tag:(B)`
          # refuses rather than quietly becoming a priority --
          # ADR-0039's "refuse, do not guess" at token level.
          if (term = term_of(value)) && term_key(term) == key
            terms << term
          else
            refused << line
          end
        when GROUP
          if group = group_of(value)
            # An empty `group:` line parses and is then **dropped**,
            # not refused: `#serialize` never writes one, so the only
            # way a body carries one is a hand edit or a build that
            # predates this rule, and what it asks for is nothing. Read
            # tolerantly, kept out of the query, never written back --
            # which is also why several of them after a drain cannot
            # turn into several rows in somebody's drawer.
            groups << group unless group.terms.empty?
          else
            refused << line
          end
        when ARCHIVED
          # One legal value, and anything else is refused rather than
          # read as "yes" -- ADR-0039's "refuse, do not guess" at the
          # value level, and it matters more here than for most keys:
          # a mis-typed `archived:` silently read as include would put
          # every settled note in somebody's results and look like the
          # feature misbehaving rather than like a typo.
          if value == ARCHIVED_INCLUDE
            include_archived = true
          else
            refused << line
          end
        when LINES
          if (n = value.to_i?) && n >= Search::MIN_CONTEXT_LINES && n <= Search::MAX_CONTEXT_LINES
            context = n
          else
            refused << line
          end
        else
          # The only place a key is judged unknown (#557): no arm above.
          elements << Element.new(index, line, ElementKind::UnknownKey)
          next
        end
        elements << Element.new(index, line,
          refused.size > was_refused ? ElementKind::UnreadableValue : ElementKind::Clause)
      end
      query = Search::Query.new(
        text: text,
        kinds: kinds.empty? ? Search::Query::DEFAULT_KINDS : kinds,
        match: match, scope: scope, tags: terms, groups: groups,
        case_sensitive: case_flag, context_lines: context,
        include_archived: include_archived)
      Parsed.new(query, elements)
    end

    # `any` -> an empty group, `all:-+home -+work` -> that group. Nil
    # when the join is unreadable or any token is, because a group
    # half-read is a filter that silently asks for less than it says.
    private def self.group_of(value : String) : Search::Group?
      word, sep, rest = value.partition(':')
      return nil unless join = join_of(word.strip)
      return Search::Group.new(join: join, terms: [] of Search::Term) if sep.empty?
      terms = [] of Search::Term
      rest.split.each do |token|
        next if token.empty?
        return nil unless term = term_of(token)
        terms << term
      end
      Search::Group.new(join: join, terms: terms)
    end

    # `+x` -> {false, "x"}, `-x` -> {true, "x"}, anything else nil.
    private def self.signed(value : String) : {Bool, String}?
      return nil if value.size < 2
      case value[0]
      when '+' then {false, value[1..]}
      when '-' then {true, value[1..]}
      else          nil
      end
    end
  end
end
