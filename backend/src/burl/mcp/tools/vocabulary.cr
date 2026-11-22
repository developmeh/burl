# `burl_search_vocabulary`: the words this file's filters can be made
# of, counted, and the five family words it answers in.
#
# Moved out of `reads.cr` whole, when the vocabulary offset (plan 284,
# from #539) would have taken that file past `burl-shape`'s 500
# non-comment lines; `git log --follow` will not trace a move between
# files, so `git blame -C -C` on this file reaches the code's history.

module Burl
  module MCP
    class Tools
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
        # Plan 284, from #539: a vocabulary longer than one page was
        # unreachable past it. `offset` pages it the way every other
        # listing here pages, and an offset past the end is an empty
        # page with an honest count.
        offset = task_offset(args)
        entries = Search::Vocabulary.of(@tasks)
        if word = arg_s?(args, "family")
          wanted = vocabulary_family(word)
          entries = entries.select { |entry| entry.family == wanted }
        end
        page = entries[offset, limit]? || [] of Search::Vocabulary::Entry

        JSON.build do |json|
          json.object do
            # The same pair every capped listing in this table reports,
            # and for the same reason: `count` is the full number
            # matched, above a listing that may be shorter than it.
            json.field "count", entries.size
            json.field "offset", offset
            json.field "truncated", offset + page.size < entries.size
            json.field "terms" do
              json.array do
                page.each do |entry|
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
    end
  end
end
