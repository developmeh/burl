module Burl
  module Search
    # The words a filter can be made of, counted (#507, AC 2).
    #
    # `+ filter` in the drawer opens a completion, and what it completes
    # over is not a dictionary but *this file*: the projects, contexts
    # and `key:` pair keys its tasks already carry, each with how many
    # tasks carry it. The count is the useful half. Two tags that differ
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
    # ## Four families, and three of them are terms
    #
    # A project or a context is a `Search::Tag`, and a priority is a
    # `Search::Priority`; all three become a chip the moment they are
    # accepted. A **pair key** is listed and still cannot be accepted,
    # for a reason that is about the key rather than about the query:
    # `Search::Pair` is a key *and a value*, so `ike:` alone is not a
    # filter and `ike:schedule` is. Accepting a key would have to ask
    # for its value, and this vocabulary does not enumerate values --
    # `.of` counts `todo.pairs.each_key`. See #519.
    #
    # ## What this paragraph used to say, and what it cost
    #
    # It said the query's term was a `Tag`, so priority answered nil
    # too, and that "burl-a1's lane widens the term to
    # `Tag | Pair | Priority`; **when it lands** `#term` is the one
    # method that changes".
    #
    # That lane landed in #507. `Search::Term` has been
    # `Tag | Pair | Priority` ever since, and `Query#with_term` has
    # taken a `Term` ever since — so the query could hold a priority
    # the whole time and this method was the only thing still refusing
    # it. Paul reported it as *"priority and kv k are grayed out, they
    # count but are grayed"*.
    #
    # **The comment is why the work was not done.** Written while the
    # widening was genuinely pending, it kept describing it as pending
    # after it landed, so every reader since — including the ones
    # editing this file — read "when it lands" and concluded it had
    # not. A comment about the world expires; this one expired into a
    # missing feature rather than into a merely wrong sentence.
    #
    # Raylib-free and under `Burl::Search` beside the query it feeds, so
    # `checks.burl-backend-spec` covers it with no display, and so the
    # UI shard reaches it through the shard's own `require "burl"` --
    # which is why `burl.cr` requires it, and why a spec asserts that it
    # does (`search_query_spec.cr`'s reason: a file nothing requires is
    # invisible to the other shard and fails there, not here).
    module Vocabulary
      enum Family
        Project
        Context
        PairKey
        Priority
      end

      # One word and how many tasks carry it. `name` is the bare word:
      # `burl` for `+burl`, `home` for `@home`, `due` for `due:...`, `A`
      # for `(A)`.
      record Entry, family : Family, name : String, count : Int32 do
        # The chip this entry becomes when accepted, or nil for a family
        # that cannot become one on its own.
        #
        # **Only `PairKey` is nil now**, and it is nil because a key
        # without a value is half a `Pair` rather than because the query
        # cannot hold one. `#acceptable?` in `filter_picker.cr` is
        # defined as `!term.nil?`, so widening this method is the whole
        # of the fix on the picker's side.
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
          in .pair_key? then nil
          end
        end

        # The word as a person types it: the sigil and the name, a
        # trailing colon for a pair key, parentheses for a priority --
        # each the way the file spells it.
        def label : String
          case family
          in .project?  then "+#{name}"
          in .context?  then "@#{name}"
          in .pair_key? then "#{name}:"
          in .priority? then "(#{name})"
          end
        end
      end

      # Every word in the file, most-used first, then by family and by
      # name so that a tie is the same order in every notebook holding
      # the same words -- a picker that reordered between two frames
      # would move the row under the pointer.
      def self.of(tasks : Tasks) : Array(Entry)
        counts = Hash({Family, String}, Int32).new(0)
        tasks.all.each do |task|
          todo = task.sentinel_todo
          todo.projects.uniq.each { |name| counts[{Family::Project, name}] += 1 }
          todo.contexts.uniq.each { |name| counts[{Family::Context, name}] += 1 }
          todo.pairs.each_key { |key| counts[{Family::PairKey, key}] += 1 }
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
      # prefix is matched against the bare name across all four. A
      # closing parenthesis on a priority is ignored, so `(A)` typed in
      # full still finds `(A)`. Case-insensitive, since
      # the list is for finding a word and not for spelling it -- the
      # entry keeps the file's own case and that is what a chip gets.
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
        else          {nil, text}
        end
      end
    end
  end
end
