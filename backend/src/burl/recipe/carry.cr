require "./place_refs"

module Burl
  module Recipe
    # Whether one text of a recipe is another as burl's own rewrite leaves it,
    # so an accept of the first is one of the second (slice 3, note 2892,
    # *Acceptance follows burl's own rewrite*, 3 and 4). It only compares: that
    # the rewrite is burl's own, and that the first text was accepted, is for
    # the write that asks (`Notes#rewrite_recipes_in_place!`).
    module Carry
      # A quote that can hold ids: its line and columns, the marks included,
      # what it holds, and how many of its ids, the last, are headings'. A
      # `table` name is one heading's, whatever ids stand before it.
      record Quote, line : Int32, start : Int32, stop : Int32, words : String, ids : Array(String), headings : Int32, table : Bool

      # The same but for the names in such quotes and the ids after them, and
      # each quote still finds what it found, by id. Ids added where there were
      # none change no word.
      def self.same?(before : String, after : String, format : String, vocabulary : Vocabulary, note_id : Int64?) : Bool
        was, now = quotes(before, format, vocabulary, note_id), quotes(after, format, vocabulary, note_id)
        return false unless was.size == now.size && without(before, was) == without(after, now)
        was.zip(now).all? { |(old, new)| old == new || finds_same?(old, new) }
      end

      # Two things are meant here. A quote that remembers tables or code blocks
      # may find more than it did, and its heading may have another id: what a
      # step finds is the note's content, which whoever may write the note decides
      # with or without a rewrite (`recipe_accept_carried_spec.cr`, "a heading
      # over the same table is typed again"). And a quote whose ids were taken
      # out is never the same (`new.ids.empty?`), so it is accepted again.
      private def self.finds_same?(old : Quote, new : Quote) : Bool
        return false if new.ids.empty? || new.ids.size < new.headings || new.headings.zero?
        return new.words == old.words if old.ids.empty?
        return new.ids.last == old.ids.last if old.table
        things = old.ids[0...-old.headings]
        found = new.ids[0...-new.headings]
        things.empty? ? found.empty? && new.ids.last == old.ids.last : (things - found).empty?
      end

      private def self.quotes(body : String, format : String, vocabulary : Vocabulary, note_id : Int64?) : Array(Quote)
        found = TableRefs.refs(body, format, vocabulary, note_id).map do |ref|
          words, ids = BurlRecipe::Remembered.split(ref.text)
          Quote.new(ref.line, ref.start, ref.stop, words, ids, 1, true)
        end
        PlaceRefs.refs(body, format, vocabulary, note_id).each do |ref|
          found << Quote.new(ref.line, ref.start, ref.stop, ref.words, ref.ids, ref.names, false)
        end
        found.sort_by! { |quote| {quote.line, quote.start} }
      end

      # `body` with what stands between each quote's marks taken out.
      private def self.without(body : String, quotes : Array(Quote)) : String
        lines = body.split('\n')
        quotes.reverse_each do |quote|
          line = lines[quote.line - 1]
          lines[quote.line - 1] = line[0, quote.start + 1] + line[(quote.stop - 1)..]
        end
        lines.join('\n')
      end
    end
  end
end
