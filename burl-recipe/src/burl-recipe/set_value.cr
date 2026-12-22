module BurlRecipe
  # What every set value says of itself, so step-through can show any set
  # as its count and its first items (ADR-0064, ruling 6; REVIEW 2153 item
  # 1, shared with RL5's task sets). An includer calls `SetValue.held` with
  # the type of its items and gives each item's label and the word for one.
  module SetValue
    # The word for one item: "row", "task".
    abstract def item_word : String

    abstract def count : Int32

    # Each item's label, in order: a row's first cell, a task's text.
    abstract def item_labels : Array(String)

    # The first item's label, or nil for an empty list.
    abstract def first_label : String?

    # The first `n` items' labels.
    abstract def labels(n : Int32) : Array(String)

    # "1 row", "2 rows".
    def noun : String
      "#{count} #{count == 1 ? item_word : "#{item_word}s"}"
    end

    # A list's items: those of `all` from place `from` on. A verb that goes
    # through a list takes the rest of it once an item, so the rest is the
    # same array and a later place: a copy each time grows as the list
    # squared. The includer has `all`, `from` and `label_of`.
    macro held(item)
      def items : Array({{item}})
        from.zero? ? all : all[from..]
      end

      def count : Int32
        all.size - from
      end

      # The first `n` items.
      def head(n : Int32) : Array({{item}})
        all[from, n]
      end

      # The list without its first `n` items, which it must have.
      def rest(n : Int32) : self
        copy_with(from: from + n)
      end

      def item_labels : Array(String)
        items.map { |item| label_of(item) }
      end

      def first_label : String?
        head(1).first?.try { |item| label_of(item) }
      end

      def labels(n : Int32) : Array(String)
        head(n).map { |item| label_of(item) }
      end
    end
  end
end
