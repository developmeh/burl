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
    # ## Four families, and only two of them are terms today
    #
    # A project or a context is a `Search::Tag` and becomes a chip the
    # moment it is accepted. A pair key and a priority are listed because
    # Paul asked for them (*"when I press + or @ or start a kv like
    # ike:"*, and `(B) only` is a chip in three of the wireframes) and
    # because the count is as useful for `due:` as for `+burl` -- but
    # the query model's term is a `Tag` today, so `#term` answers nil
    # for those two and the picker draws them as something that cannot
    # be accepted yet rather than hiding them. burl-a1's lane widens the
    # term to `Tag | Pair | Priority`; when it lands `#term` is the one
    # method that changes, and a pair key's acceptance still has to ask
    # for its value.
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
        # the query cannot hold yet.
        def term : Tag?
          case family
          in .project?              then Tag.new(kind: TagKind::Project, name: name)
          in .context?              then Tag.new(kind: TagKind::Context, name: name)
          in .pair_key?, .priority? then nil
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
