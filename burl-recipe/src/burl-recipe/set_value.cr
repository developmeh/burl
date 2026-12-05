module BurlRecipe
  # What every set value says of itself, so step-through can show any set
  # as its count and its first items (ADR-0064, ruling 6; REVIEW 2153 item
  # 1, shared with RL5's task sets). An includer gives each item's label,
  # in order, and the word for one item.
  module SetValue
    # Each item's label, in order: a row's first cell, a task's text.
    abstract def item_labels : Array(String)

    # The word for one item: "row", "task".
    abstract def item_word : String

    def count : Int32
      item_labels.size
    end

    # The first `n` items' labels.
    def labels(n : Int32) : Array(String)
      item_labels.first(n)
    end

    # "1 row", "2 rows".
    def noun : String
      "#{count} #{count == 1 ? item_word : "#{item_word}s"}"
    end
  end
end
