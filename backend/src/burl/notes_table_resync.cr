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

    # Every note's links made again, for a write that may have changed any
    # of them: a merge, or a revert. Each note is reconciled once, after
    # every body is final, so no embedder needs a second pass
    # (`#resync_embedders!`), and the recipes are read once, after every
    # link is in.
    def relink_all! : Nil
      @blocks.came_in.clear if @publishing_depth.zero?
      every = all(including_views: true)
      every.each { |note| reconcile_links!(note.id, note.body) }
      resync_every_table!(every)
    end

    # `#resync_table_referrers!` for each of *every*, from one read of the
    # recipes whose quotes end in a line id.
    private def resync_every_table!(every : Array(Note)) : Nil
      recipes = {} of Int64 => {String, String}
      @db.query(<<-SQL, Recipe::FORMAT) do |rs|
        SELECT id, format, body FROM notes
        WHERE archived = 0 AND format IN (?, 'markdown') AND body LIKE '%::________________________________"%'
        SQL
        rs.each { recipes[rs.read(Int64)] = {rs.read(String), rs.read(String)} }
      end
      return if recipes.empty?
      # Who reads each note: a recipe's own, and those it links.
      readers = {} of Int64 => Array(Int64)
      recipes.each_key do |recipe|
        (readers[recipe] ||= [] of Int64) << recipe
        @db.query("SELECT dst_id FROM links WHERE src_id = ? AND kind = 'ref'", recipe) do |rs|
          rs.each { (readers[rs.read(Int64)] ||= [] of Int64) << recipe }
        end
      end
      vocabulary = nil
      every.each do |note|
        next unless note.format == "markdown"
        read_by = readers[note.id]? || next
        @table_resync_queries += 1
        begin
          words = vocabulary ||= Recipe::Vocabulary.of(self)
          rewrites = {} of Int64 => {String, String}
          read_by.uniq.each do |recipe|
            format, body = recipes[recipe]
            table = Recipe::TableRefs.resync(self, body, note.id, words, format, recipe, came_in: @blocks.came_in)
            place = Recipe::PlaceRefs.resync(self, table || body, note.id, words, format, recipe)
            (place || table).try { |rewritten| rewrites[recipe] = {body, rewritten} unless skips_archived?(recipe) }
          end
          next if rewrites.empty?
          rewrite_recipes_in_place!(rewrites)
          rewrites.each { |recipe, (_, body)| recipes[recipe] = {recipes[recipe][0], body} }
        rescue NewerFileRefused | UnknownSchemaRefused | WriteRefused | HeldElsewhereRefused | QueueAhead | Queued | ReadOnly::Refused
          # Best effort, as `#resync_table_referrers!` is.
        end
      end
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
      rewrites = {} of Int64 => {String, String}
      recipes.each do |recipe, format, body|
        table = Recipe::TableRefs.resync(self, body, id, vocabulary, format, recipe, came_in: @blocks.came_in)
        place = Recipe::PlaceRefs.resync(self, table || body, id, vocabulary, format, recipe)
        (place || table).try { |rewritten| rewrites[recipe] = {body, rewritten} unless skips_archived?(recipe) }
      end
      rewrite_recipes_in_place!(rewrites) unless rewrites.empty?
    rescue NewerFileRefused | UnknownSchemaRefused | WriteRefused | HeldElsewhereRefused | QueueAhead | Queued | ReadOnly::Refused
      # Best effort, as an invisible rewrite is: the next save of the
      # table's note tries again, and until then the step reads the table
      # by its pinned id, or is marked.
    end

    # Each note's new text written over its lines in place: the same lines, so
    # the same blocks, their ids kept; its `updated_at` put back, since a
    # rewrite the person did not make is no edit of theirs, as a link
    # rebind is not (`#bind_link_ids!`). Neither a recipe note nor a
    # markdown one has rich spans. The writer named is burl on this computer.
    #
    # One write for all of them, and the accepts of the recipes they reach go
    # with it (`Acceptance#carrying`): a look at a text later could not tell
    # burl's rewrite from somebody else's. `rewrites` has each text as it was
    # read too: a note written since then is left for its own next save.
    private def rewrite_recipes_in_place!(rewrites : Hash(Int64, {String, String})) : Nil
      in_write_window do |conn|
        now = rewrites.select { |id, (was, _)| find(id).try(&.body) == was }
        Recipe::Acceptance.new(@db, self, @device_id).carrying(now.keys) do
          written_by(Attribution.burl) { now.each { |id, (_, body)| rewrite_recipe_in_place!(conn, id, body) } }
        end
      end
    end

    private def rewrite_recipe_in_place!(conn : DB::Connection, id : Int64, body : String) : Nil
      updated_at = conn.query_one("SELECT updated_at FROM notes WHERE id = ?", id, as: String)
      publishing(id) { attributing(id) { @blocks.rewrite_texts(id, Blocks.split(body)) } }
      conn.exec "UPDATE notes SET updated_at = ? WHERE id = ?", updated_at, id
    end
  end
end
