module Burl
  module Search
    # The words a filter can be made of, counted (#507, AC 2).
    #
    # `+ filter` in the drawer opens a completion, and what it completes
    # over is not a dictionary but *this file*: the projects, contexts,
    # `key:` pair keys, `key:value` pairs and priorities its tasks
    # already carry, each with how many tasks carry it. The count is
    # the useful half. Two tags that differ
    # by a letter look identical in a list; the one on forty tasks and
    # the one on two do not, and the count is what tells a person which
    # one they meant to type. Nothing in the backend counted tags before
    # this: `Tasks#all` filters *by* a project or a context and never
    # says which ones exist.
    #
    # ## Over every task, done or not, in either grammar
    #
    # The population is `Tasks#all` with no filter -- todotxt bodies and
    # the `- [ ]` items of markdown bodies alike, read through
    # `Task#sentinel_todo` so a markdown item's `+tag` counts the way a
    # todotxt line's does. Done tasks count too: a tag that only appears
    # on finished work is still a word this file uses, and a search for
    # it is exactly how somebody finds the finished work. Filtering the
    # population is the query's job, after a term is chosen; this only
    # says what the terms are.
    #
    # ## Five families, and every one of them is a term
    #
    # A project or a context is a `Search::Tag`, a priority is a
    # `Search::Priority`, a **pair key** is a `Search::PairKey` and a
    # **pair value** is a whole `Search::Pair`. All five become a chip
    # the moment they are accepted.
    #
    # The last two are #519 and they are one design rather than two
    # families that happened to arrive together. Paul: *"I wanna allow
    # `key:` as a wildcard but once I get to the `:` I want it to show
    # me an additional filter with possible values. So I can get all
    # `ike:` or `ike:do` and the autocomplete covers both."* A
    # `PairValue` entry's `name` is the whole `ike:do`, which is what
    # makes "the autocomplete covers both" fall out of `.matching`
    # with no case for it: typing `ike` prefix-matches the key and its
    # values alike, and typing the colon leaves only the values,
    # because a key's own name has no colon in it.
    #
    # ## What this section used to say, twice, and what each cost
    #
    # **First:** that the query's term was a `Tag`, so priority
    # answered nil too, and that "burl-a1's lane widens the term to
    # `Tag | Pair | Priority`; **when it lands** `#term` is the one
    # method that changes". That lane landed in #507 and the sentence
    # did not, so every reader since — including the ones editing this
    # file — read "when it lands" and concluded it had not. Paul
    # reported the result as *"priority and kv k are grayed out, they
    # count but are grayed"*.
    #
    # **Second:** that a pair key "still cannot be accepted, for a
    # reason that is about the key rather than about the query", and
    # that accepting one "would have to ask for its value". The first
    # half was a true description of a decision that Paul then
    # reversed by asking for the wildcard; the second was the missing
    # feature stated as an obstacle. `.of` counting
    # `todo.pairs.each_key` was cited as the evidence, and it was the
    # other half of the work rather than a reason not to do it.
    #
    # Both are the same failure at different distances from the code,
    # which is the argument for re-deriving a comment's premise rather
    # than trusting that somebody did: **a comment about the world
    # expires, and one of these expired into a missing feature rather
    # than into a merely wrong sentence.**
    #
    # Raylib-free and under `Burl::Search` beside the query it feeds, so
    # `checks.burl-backend-spec` covers it with no display, and so the
    # UI shard reaches it through the shard's own `require "burl"` --
    # which is why `burl.cr` requires it, and why a spec asserts that it
    # does (`search_query_spec.cr`'s reason: a file nothing requires is
    # invisible to the other shard and fails there, not here).
    module Vocabulary
      # `PairValue` sits beside `PairKey` rather than replacing it:
      # `ike:` and `ike:do` are both offered, and #519 is the ticket
      # for why both are filters.
      enum Family
        Project
        Context
        PairKey
        PairValue
        Priority
        # A question's state (plans 369 and 1303): `open`, `done` or
        # `stale`, counted over the notebook's questions. Typing `?`
        # offers each state that has a question, with its count.
        Question
      end

      # One word and how many tasks carry it. `name` is the bare word:
      # `burl` for `+burl`, `home` for `@home`, `due` for `due:...`, `A`
      # for `(A)` -- and for a **pair value** the whole `due:2026-09-12`,
      # because the value alone does not name a filter and `.matching`
      # completes on this field.
      record Entry, family : Family, name : String, count : Int32 do
        # The chip this entry becomes when accepted, or nil for an
        # entry that cannot become one.
        #
        # **Every family can now**, which is #519 landing: a pair key
        # is a `PairKey` wildcard and a pair value is a whole `Pair`.
        # `#acceptable?` in `filter_picker.cr` is defined as
        # `!term.nil?`, so this method is still the whole of the fix on
        # the picker's side and needed no edit there.
        #
        # The nil arm that remains is about a **malformed** entry
        # rather than a family: a `PairValue` whose `name` carries no
        # colon is not a pair, and this refuses it rather than minting
        # `Pair.new(key: name, value: "")`. `.of` never builds one --
        # every value it counts is written `key:value` by this file --
        # but `Entry` is a public record and the MCP surface and the
        # specs both construct them, so the guard is reachable by
        # anybody holding the type. It is also the separating
        # condition `search_vocabulary_spec.cr` asks for by name: with
        # all five families acceptable, an example asserting "not
        # everything is a term" needs something that still is not.
        #
        # `name` carries the bare letter for a priority — `"A"` for
        # `(A)`, written by `.of` as `letter.to_s` — so `name[0]` is
        # total here for any entry this module builds. A `Priority`
        # holds a `Char` because a priority *is* one letter; the
        # `String` is the vocabulary's own uniform key type and not a
        # claim that a longer one is meaningful.
        def term : Term?
          case family
          in .project?  then Tag.new(kind: TagKind::Project, name: name)
          in .context?  then Tag.new(kind: TagKind::Context, name: name)
          in .priority? then Priority.new(letter: name[0])
          in .pair_key? then PairKey.new(key: name)
          in .pair_value?
            key, sep, value = name.partition(':')
            sep.empty? || key.empty? || value.empty? ? nil : Pair.new(key: key, value: value)
          in .question?
            QuestionState.of_word?(name).try { |state| Question.new(state: state) }
          end
        end

        # The word as a person types it: the sigil and the name, a
        # trailing colon for a pair key, parentheses for a priority --
        # each the way the file spells it. A pair value is already
        # written `key:value` in `name`, which is how a person types
        # it and what the file holds.
        def label : String
          case family
          in .project?    then "+#{name}"
          in .context?    then "@#{name}"
          in .pair_key?   then "#{name}:"
          in .pair_value? then name
          in .priority?   then "(#{name})"
          in .question?   then "?#{name}"
          end
        end
      end

      # Every word in the file, most-used first, then by family and by
      # name so that a tie is the same order in every notebook holding
      # the same words -- a picker that reordered between two frames
      # would move the row under the pointer.
      def self.of(tasks : Tasks) : Array(Entry)
        counts = Hash({Family, String}, Int32).new(0)
        # Every word in the file, put-away notes' too.
        tasks.all(archived: true, deleted: true).each do |task|
          # A question is one task on its heading line (plan 308), and
          # its state is `Search.question_state`, the reading the search's
          # questions arm filters on -- so the count beside `?open` is
          # the number of rows `?open` lists.
          if asked = task.question
            counts[{Family::Question, Search.question_state(asked.question).word}] += 1
            next
          end
          todo = task.sentinel_todo
          todo.projects.uniq.each { |name| counts[{Family::Project, name}] += 1 }
          todo.contexts.uniq.each { |name| counts[{Family::Context, name}] += 1 }
          # **`.each`, not `.each_key`** (#519). The key half was all
          # this counted until the value half was asked for, and the
          # comment above `#term` cited that as the reason a key could
          # not be accepted -- so the one-word gap was doing duty as an
          # argument. Both families come off one walk, which is what
          # keeps their counts answers about the same population.
          todo.pairs.each do |key, value|
            counts[{Family::PairKey, key}] += 1
            counts[{Family::PairValue, "#{key}:#{value}"}] += 1
          end
          if letter = todo.priority
            counts[{Family::Priority, letter.to_s}] += 1
          end
        end
        counts.map { |(family, name), count| Entry.new(family, name, count) }
          .sort_by! { |entry| {-entry.count, entry.family.value, entry.name} }
      end

      def self.of(db : DB::Database) : Array(Entry)
        of(Tasks.new(db))
      end

      # The entries a partly typed word could still become. A leading
      # sigil narrows to its family (`+bu` offers projects only, `@`
      # alone offers every context, `(` every priority); without one the
      # prefix is matched against the bare name across all five. A
      # closing parenthesis on a priority is ignored, so `(A)` typed in
      # full still finds `(A)`. Case-insensitive, since
      # the list is for finding a word and not for spelling it -- the
      # entry keeps the file's own case and that is what a chip gets.
      #
      # **The colon needs no case here, and that is a property of the
      # names rather than a shortcut** (#519). A `PairKey` is named
      # `ike` and a `PairValue` `ike:do`, so `ike` prefix-matches both
      # and `ike:` prefix-matches only the values -- which is exactly
      # Paul's *"I can get all `ike:` or `ike:do` and the autocomplete
      # covers both"*, reached by the existing prefix rule. Adding a
      # `when ':'` to `.split_typed` would have been a second way to
      # answer a question the first way already answers, and the two
      # could then disagree.
      def self.matching(entries : Array(Entry), typed : String) : Array(Entry)
        family, prefix = split_typed(typed)
        needle = prefix.downcase
        entries.select do |entry|
          next false if family && entry.family != family
          entry.name.downcase.starts_with?(needle)
        end
      end

      private def self.split_typed(typed : String) : {Family?, String}
        text = typed.strip
        case text[0]?
        when '+' then {Family::Project, text[1..]}
        when '@' then {Family::Context, text[1..]}
        when '(' then {Family::Priority, text[1..].rchop(')')}
        when '?' then {Family::Question, text[1..]}
        else          {nil, text}
        end
      end
    end
  end
end
