require "burl-backend/burl"

module Burl
  module UI
    # What `+ filter` completes over, and what Enter accepts (#507, AC 2,
    # W3-B and W8). The raylib-free half of the drawer's filter picker:
    # `app_search.cr` draws the rows and moves the selection; this
    # decides which rows there are and what choosing one means.
    #
    # ## The link picker's shape, not its parser
    #
    # Paul's instruction was that burl already owns this widget --
    # `app_link_picker.cr`'s `[[` completion -- and the instruction is
    # about not making a person learn a second interaction: the same
    # Up/Down/Enter/Escape, the same box of rows with a right-aligned
    # detail. The *parser* is not shared, because `LinkPicker.opening`
    # finds an unclosed `[[` inside a paragraph and there is no
    # paragraph here: the field is its own text, the whole of it is the
    # query, and the vocabulary is `Burl::Search::Vocabulary` rather
    # than note titles. What is shared lives in `app_find.cr`
    # (`#stepped_selection`, `#each_visible_list_row`) and is shared by
    # the link picker for the same reason.
    #
    # ## The count is the detail
    #
    # Where the link picker right-aligns a tree path to tell two notes
    # with one title apart, this right-aligns a count: `+burl 40` and
    # `+bural 2` look alike and are not, and the number is what tells a
    # person which one they meant (note 99 entry 3).
    module FilterPicker
      # Rows on offer at once. Fewer than the link picker's six because
      # the box opens *upward* over the results pane, and every row
      # covers a result the person is refining against.
      DEFAULT_LIMIT = 6

      record Row, entry : Burl::Search::Vocabulary::Entry do
        def label : String
          entry.label
        end

        def count : Int32
          entry.count
        end

        # A row the query can hold today. A pair key or a priority is
        # listed with its count and drawn greyed until the query model
        # has a term for it (`Vocabulary::Entry#term` says which).
        def acceptable? : Bool
          !entry.term.nil?
        end
      end

      EMPTY = [] of Row

      # The rows for what has been typed so far, most-used first, in
      # the vocabulary's own order.
      def self.run(vocabulary : Array(Burl::Search::Vocabulary::Entry), typed : String,
                   limit : Int32 = DEFAULT_LIMIT) : Array(Row)
        Burl::Search::Vocabulary.matching(vocabulary, typed).first(limit).map { |entry| Row.new(entry) }
      end

      # What Enter means: the selected row's term, or -- with nothing
      # selected because nothing matched -- the typed text itself when
      # it spells a term the file does not carry yet. `+design` on a
      # file with no `+design` task is a legal filter that matches
      # nothing, the way `in:` accepts a name and reports it unknown; it
      # is not an error, and a person who typed it in full meant it. A
      # selected row that cannot be accepted yet (a pair key) accepts
      # nothing, so Enter is a no-op rather than a surprise.
      def self.accept(rows : Array(Row), selected : Int32, typed : String) : Burl::Search::Tag?
        if row = rows[selected]?
          return row.entry.term
        end
        typed_term(typed)
      end

      # The typed text as a term: a sigil and a name with no whitespace
      # in it. Anything else -- bare words, `key:value`, `(A)` -- is nil
      # here, because the query cannot hold it or because the file
      # should be asked first.
      def self.typed_term(typed : String) : Burl::Search::Tag?
        text = typed.strip
        return nil if text.size < 2
        name = text[1..]
        return nil if name.empty? || name.each_char.any?(&.whitespace?)
        case text[0]
        when '+' then Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: name)
        when '@' then Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: name)
        else          nil
        end
      end
    end
  end
end
