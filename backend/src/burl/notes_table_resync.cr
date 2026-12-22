module Burl
  class Notes
    # RL9b (plan 430, slice 2478): a recipe step pinned to a `{table}`
    # heading follows the heading as burl changes it. After a save of a
    # markdown note that holds a `{table}` heading, each recipe pinned to
    # one of its headings is rewritten in place, invisibly, as a link
    # rebind is (`#bind_link_ids!`): a renamed heading's new name (AC 5a),
    # or, for a pinned id no heading has, the id of the one heading that
    # carries the pinned name (AC 2). `Recipe::TableRefs.resync` decides.
    #
    # A recipe in a markdown note's fence follows too, in the note itself or
    # in one that links it: a step names its table's note by a link.
    #
    # A save whose body holds no `{table}` reads nothing more: a rename and
    # a rebind each need a heading after the save, so a save that took the
    # last one out has none to resync (burl-recipeiter, DECIDED, 2026-12-21).
    TABLE_MARKER = "{table}"

    @publishing_depth = 0
    @tables_to_resync = Set(Int64).new

    # How many times a save has looked for the recipes to resync: a spec
    # counts it, so a save with no `{table}` is shown to look for none.
    getter table_resync_queries = 0

    private def resync_tables! : Nil
      return if @tables_to_resync.empty?
      pending = @tables_to_resync
      @tables_to_resync = Set(Int64).new
      pending.each { |id| resync_table_referrers!(id) }
    end

    private def resync_table_referrers!(id : Int64) : Nil
      note = find(id) || return
      return unless note.format == "markdown"
      @table_resync_queries += 1
      recipes = [] of {Int64, String, String}
      @db.query(<<-SQL, Recipe::FORMAT, id, id) do |rs|
        SELECT id, format, body FROM notes
        WHERE archived = 0 AND body LIKE '%with table "%::%'
          AND (format = ? OR (format = 'markdown' AND
            (id = ? OR id IN (SELECT src_id FROM links WHERE dst_id = ? AND kind = 'ref'))))
        SQL
        rs.each { recipes << {rs.read(Int64), rs.read(String), rs.read(String)} }
      end
      return if recipes.empty?
      vocabulary = Recipe::Vocabulary.of(self)
      recipes.each do |recipe, format, body|
        rewritten = Recipe::TableRefs.resync(self, body, id, vocabulary, format, recipe) || next
        rewrite_recipe_in_place!(recipe, rewritten)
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
    private def rewrite_recipe_in_place!(id : Int64, body : String) : Nil
      return if skips_archived?(id)
      updated_at = @db.query_one?("SELECT updated_at FROM notes WHERE id = :id", id, as: String) || return
      publishing(id) do
        @blocks.rewrite_texts(id, Blocks.split(body))
        WriteTransaction.open(@db) do |conn|
          conn.exec "UPDATE notes SET updated_at = :updated_at WHERE id = :id", updated_at, id
        end
      end
    end
  end
end
