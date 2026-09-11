require "./blocks"
require "./note"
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
  # ## The line
  #
  # todo.txt's own `key:value` shape, the drawer's vocabulary as the
  # keys, so the file speaks nothing it does not already speak:
  #
  #     find:burl
  #     match:regex
  #     kind:titles
  #     kind:tasks
  #     in:+<stable_id>
  #     in:-<stable_id>
  #     tag:+burl
  #     tag:-@home
  #     tag:-+burl
  #     lines:1
  #
  # One `kind:` line per lit kind, deliberately: toggling `body` off
  # touches one block, so two people toggling *different* kinds never
  # collide -- the per-clause rule showing up in the format itself. A
  # scope names a stable id and never a title, so a rename cannot touch
  # a clause. `match:` absent means text. Order is irrelevant to the
  # query and kept for the person.
  #
  # ## Refuse, do not guess (ADR-0039)
  #
  # A line that does not parse is kept and reported, never dropped and
  # never repaired; an unknown key is kept and ignored, so a file
  # written by a build with one more clause kind than this one still
  # opens here and loses nothing on the way back.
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
  module SmartView
    FIND  = "find"
    MATCH = "match"
    KIND  = "kind"
    IN    = "in"
    TAG   = "tag"
    LINES = "lines"

    KEYS = [FIND, MATCH, KIND, IN, TAG, LINES]

    MATCH_REGEX = "regex"

    # What a body parsed to: the query, and the lines it could not read.
    record Parsed, query : Search::Query, refused : Array(String)

    # The word a kind is written as, and the kind a word names. The same
    # four words `Burl::UI::SearchDrawer.kind_label` draws, so the drawer
    # and the file agree by construction rather than by two tables.
    def self.kind_word(kind : Search::Kind) : String
      case kind
      in .titles? then "titles"
      in .body?   then "body"
      in .tasks?  then "tasks"
      in .tags?   then "tags"
      end
    end

    def self.kind_of(word : String) : Search::Kind?
      Search::Kind.each { |kind| return kind if kind_word(kind) == word }
      nil
    end

    # The clauses of `query`, one per line, in a fixed order so two
    # serialisations of one query are one body.
    def self.serialize(query : Search::Query) : Array(String)
      lines = [] of String
      lines << "#{FIND}:#{query.text}" if query.text?
      lines << "#{MATCH}:#{MATCH_REGEX}" if query.match.regexp?
      # Every kind lit is the default and reads back as itself from no
      # `kind:` line at all, so it writes none: a view kept from an
      # untouched drawer is one `find:` line, not five.
      unless query.kinds == Search::Query::ALL_KINDS
        query.kinds.each { |kind| lines << "#{KIND}:#{kind_word(kind)}" }
      end
      query.scope.each do |place|
        lines << "#{IN}:#{place.exclude ? '-' : '+'}#{place.stable_id}"
      end
      query.tags.each do |tag|
        # A tag carries its own sigil (`+burl`, `@home`), so only exclusion
        # adds a mark: `tag:-+burl`, `tag:-@home`.
        lines << "#{TAG}:#{tag.exclude ? "-" : ""}#{tag.label}"
      end
      lines << "#{LINES}:#{query.context_lines}" if query.context_lines != Search::DEFAULT_CONTEXT_LINES
      lines
    end

    def self.body(query : Search::Query) : String
      Blocks.join(serialize(query))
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
    def self.rewrite(query : Search::Query, existing : Array(Blocks::Block)) : Array({String?, String})
      pool = {} of String => Array(String)
      existing.each { |block| (pool[block.text] ||= [] of String) << block.stable_id }
      serialize(query).map do |line|
        ids = pool[line]?
        {(ids && !ids.empty?) ? ids.shift : nil, line}
      end
    end

    # A body back into a query. Blank lines are nothing; an unknown key
    # is ignored; a known key with a value that does not parse is
    # refused and reported. No `kind:` line at all means every kind, so
    # a view saved from a drawer with all four lit reads back the same.
    def self.parse(body : String) : Parsed
      text = ""
      match = Search::Match::Text
      kinds = [] of Search::Kind
      scope = [] of Search::Place
      tags = [] of Search::Tag
      context = Search::DEFAULT_CONTEXT_LINES
      refused = [] of String
      Blocks.split(body).each do |line|
        next if line.blank?
        key, sep, value = line.partition(':')
        next if sep.empty?
        key = key.strip
        next unless KEYS.includes?(key)
        value = value.strip
        case key
        when FIND then text = value
        when MATCH
          if value == MATCH_REGEX
            match = Search::Match::Regexp
          else
            refused << line
          end
        when KIND
          if kind = kind_of(value)
            kinds << kind
          else
            refused << line
          end
        when IN
          if (place = signed(value)) && !place[1].empty?
            scope << Search::Place.new(stable_id: place[1], exclude: place[0])
          else
            refused << line
          end
        when TAG
          exclude = value.starts_with?('-')
          if tag = tag_of(exclude ? value[1..] : value, exclude)
            tags << tag
          else
            refused << line
          end
        when LINES
          if (n = value.to_i?) && n >= Search::MIN_CONTEXT_LINES && n <= Search::MAX_CONTEXT_LINES
            context = n
          else
            refused << line
          end
        end
      end
      query = Search::Query.new(
        text: text,
        kinds: kinds.empty? ? Search::Query::ALL_KINDS : kinds,
        match: match, scope: scope, tags: tags, context_lines: context)
      Parsed.new(query, refused)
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

    # `+burl` -> a project tag, `@home` -> a context tag.
    private def self.tag_of(label : String, exclude : Bool) : Search::Tag?
      return nil if label.size < 2
      name = label[1..]
      case label[0]
      when '+' then Search::Tag.new(kind: Search::TagKind::Project, name: name, exclude: exclude)
      when '@' then Search::Tag.new(kind: Search::TagKind::Context, name: name, exclude: exclude)
      else          nil
      end
    end
  end
end
