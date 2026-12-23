module Burl
  class Notes
    # RL9b (plan 430, slice 2478): a recipe step pinned to a heading over a
    # table follows the heading as burl changes it. After a save of a note,
    # each recipe pinned to one of its headings is rewritten in place,
    # invisibly, as a link rebind is (`#bind_link_ids!`): a renamed
    # heading's new name (AC 5a), or, for a pinned id no heading has, the
    # id of the one heading over a table with the pinned name (AC 2).
    # `Recipe::TableRefs.resync` decides.
    #
    # A recipe in a markdown note's fence follows too, in the note itself or
    # in one that links it: a step names its table's note by a link.
    #
    # So the links say which saves matter: one read of the notes that link
    # the saved one, and the save looks no further unless one of them, or
    # the note itself, holds a quote that ends in a line id: a pinned table
    # name, or a place that remembers what it found (`Recipe::PlaceRefs`,
    # slice 3). A link's id has `]]` after it, so a link is none.

    @publishing_depth = 0
    @tables_to_resync = Set(Int64).new

    # How many saves have gone past that read, to the recipes: a spec counts
    # it, so a save of a note no recipe pins is shown to stop there.
    getter table_resync_queries = 0

    # The block relinks many notes, one `#sync_links!` each. A recipe's link
    # may be written after the note it reads, so the recipes are looked for
    # once every link is in.
    def relinking(&) : Nil
      @publishing_depth += 1
      begin
        yield
      ensure
        @publishing_depth -= 1
      end
      resync_tables! if @publishing_depth.zero?
    end

    private def resync_tables! : Nil
      return if @tables_to_resync.empty?
      pending = @tables_to_resync
      @tables_to_resync = Set(Int64).new
      pending.each { |id| resync_table_referrers!(id) }
    end

    private def resync_table_referrers!(id : Int64) : Nil
      recipes = [] of {Int64, String, String}
      @db.query(<<-SQL, id, id, Recipe::FORMAT) do |rs|
        SELECT id, format, body FROM notes
        WHERE (id = ? OR id IN (SELECT src_id FROM links WHERE dst_id = ? AND kind = 'ref'))
          AND archived = 0 AND format IN (?, 'markdown') AND body LIKE '%::________________________________"%'
        SQL
        rs.each { recipes << {rs.read(Int64), rs.read(String), rs.read(String)} }
      end
      return if recipes.empty?
      return unless @db.query_one?("SELECT format FROM notes WHERE id = ?", id, as: String) == "markdown"
      @table_resync_queries += 1
      vocabulary = Recipe::Vocabulary.of(self)
      recipes.each do |recipe, format, body|
        table = Recipe::TableRefs.resync(self, body, id, vocabulary, format, recipe)
        place = Recipe::PlaceRefs.resync(self, table || body, id, vocabulary, format, recipe)
        rewritten = place || table || next
        rewrite_recipe_in_place!(recipe, rewritten, vocabulary)
      end
    rescue NewerFileRefused | UnknownSchemaRefused | WriteRefused | HeldElsewhereRefused | QueueAhead | Queued | ReadOnly::Refused
      # Best effort, as an invisible rewrite is: the next save of the
      # table's note tries again, and until then the step reads the table
      # by its pinned id, or is marked.
    end

    # `body` written over a recipe's lines in place: the same lines, so
    # the same blocks, their ids kept; its `updated_at` put back, since a
    # rewrite the person did not make is no edit of theirs, as a link
    # rebind is not (`#bind_link_ids!`). Neither a recipe note nor a
    # markdown one has rich spans.
    #
    # An accept of the recipe goes with it, in this one write: a look at a
    # text later could not tell burl's rewrite from somebody else's.
    private def rewrite_recipe_in_place!(id : Int64, body : String, vocabulary : Recipe::Vocabulary) : Nil
      return if skips_archived?(id)
      updated_at = @db.query_one?("SELECT updated_at FROM notes WHERE id = :id", id, as: String) || return
      publishing(id) do
        WriteTransaction.open(@db) do |conn|
          find(id).try { |note| Recipe::Acceptance.new(@db, self).carry!(conn, note, body, vocabulary) }
        end
        @blocks.rewrite_texts(id, Blocks.split(body))
        WriteTransaction.open(@db) do |conn|
          conn.exec "UPDATE notes SET updated_at = :updated_at WHERE id = :id", updated_at, id
        end
      end
    end
  end
end
