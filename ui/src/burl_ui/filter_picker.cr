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

        # A row that can become a chip on its own. Only a **pair key**
        # cannot: `Search::Pair` is a key and a value, so `ike:` is half
        # a term (#519).
        #
        # Priorities were greyed here too until #521 — not because the
        # query lacked a term for them, which it has had since #507, but
        # because `Vocabulary::Entry#term` had never been widened to
        # return one. Paul reported the greying; the cause was a comment
        # in that file still describing the widening as pending.
        #
        # Still defined as "does it have a term" rather than by naming
        # the families, which is why this line needed no edit for that
        # fix and will need none for #519.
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
      def self.accept(rows : Array(Row), selected : Int32, typed : String) : Burl::Search::Term?
        if row = rows[selected]?
          return row.entry.term
        end
        typed_term(typed)
      end

      # The typed text as a term: a sigil and a name with no whitespace
      # in it. Anything else -- bare words, `key:value`, `(A)` -- is nil
      # here.
      #
      # **The reason for `(A)` has changed and the old one was left
      # standing.** This said such text is nil "because the query cannot
      # hold it"; the query has held a `Priority` since #507, so that is
      # no longer why. What is true is narrower: this method only runs
      # when **no row matched**, and `Vocabulary.matching` ignores a
      # closing parenthesis, so a priority the file actually carries is
      # always offered as a row and accepted there. The only text this
      # would newly admit is a priority letter **no task uses** —
      # `(Z)` on a file with no `(Z)`.
      #
      # Whether that should be accepted is a decision rather than an
      # oversight, and it is deliberately not taken here: the tag arms
      # above do accept an unused `+design`, so the symmetry argues for
      # it, and nobody has asked for it. Raised with the coordinator
      # alongside #519 rather than settled in a patch about greyed rows.
      def self.typed_term(typed : String) : Burl::Search::Term?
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
