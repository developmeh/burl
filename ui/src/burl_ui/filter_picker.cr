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

        # A row that can become a chip on its own. **Every family can,
        # since #519**, which gave a bare `ike:` its own meaning -- any
        # task carrying an `ike` key -- and added the pair values
        # beside it.
        #
        # Two families were greyed here in turn and each for the same
        # shape rather than for its own reason. Priorities until #521:
        # not because the query lacked a term, which it had since #507,
        # but because `Vocabulary::Entry#term` had never been widened.
        # Pair keys until #519: not because a key could not be a
        # filter, but because the comment saying it could not outlived
        # the decision it described. Paul reported both as greying.
        #
        # **This line has never been edited for either**, which was the
        # claim the previous version of this comment made about #519
        # and is now a measurement rather than a prediction: defined as
        # "does it have a term", it moves whenever that method does.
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
      # is not an error, and a person who typed it in full meant it.
      #
      # The sentence that used to end this paragraph -- *"a selected
      # row that cannot be accepted yet (a pair key) accepts nothing,
      # so Enter is a no-op rather than a surprise"* -- described the
      # only row that was ever in that state, and #519 gave it a term.
      # A row still accepts nothing when `Entry#term` answers nil, and
      # that is now reachable only for an entry this vocabulary did not
      # build, so it is a guard rather than a behaviour anybody meets.
      def self.accept(rows : Array(Row), selected : Int32, typed : String) : Burl::Search::Term?
        if row = rows[selected]?
          return row.entry.term
        end
        typed_term(typed)
      end

      # The typed text as a term: `+project`, `@context`, `(A)`,
      # `key:value`, or the bare `key:` wildcard. Anything else --
      # a bare word, anything with whitespace in it -- is nil here.
      #
      # ## Who decided this accepts words the file does not carry
      #
      # This method only runs when **no row matched**, so every term it
      # can return is one no task in the file uses. Paul ruled on that
      # directly, 2026-09-13, for the case the old comment here parked:
      # *should `(Z)` on a file with no `(Z)` be accepted?* — **yes,
      # for symmetry with the tag arms that already take an unused
      # `+design`.**
      #
      # **He ruled on priority; kv is extended from his reason, not
      # from his case.** The reason he gave was the symmetry with the
      # tags, which says nothing specific to `(Z)`, and a `key:value`
      # nobody has typed yet is the same shape as a `+design` nobody
      # has typed yet. Approved as an extension by the coordinator on
      # exactly that argument (#519). If kv ever turns out to be unlike
      # priority here, that is a fresh question rather than a corollary.
      #
      # ## One grammar, two gates
      #
      # The arms are `SmartView.term_of`'s rather than a second copy of
      # them, because a picker and a keyboard that parse a filter
      # separately are what let the priority gap sit unseen for weeks:
      # the row was offered and the typed form was refused, and no
      # single place said what a filter is. This is now the file's
      # grammar, minus exactly two things a **field** does not have:
      #
      # - **whitespace**, because the whole field is one term here
      #   while a saved view splits a `group:` line on spaces -- so
      #   `+two words` must not quietly become one project named
      #   `two words`;
      # - **a leading `-`**, because exclusion in the drawer is a
      #   gesture on an existing chip and not something typed into the
      #   field. `term_of` would read `-+home` as an excluded project,
      #   which is a filter nobody can currently make this way, and
      #   admitting it here would be a feature rather than a widening.
      #
      # Both are refusals stated here rather than absences in the
      # parser, so the parser stays the one answer to "what is a
      # filter" and this stays the one answer to "what may be typed".
      def self.typed_term(typed : String) : Burl::Search::Term?
        text = typed.strip
        return nil if text.size < 2
        return nil if text.each_char.any?(&.whitespace?)
        return nil if text.starts_with?('-')
        Burl::SmartView.term_of(text)
      end
    end
  end
end
