require "./recipe/counts"

module Burl
  module CLI
    # `burl-backend recipe-counts PATH [--json | --delete]` reads or removes
    # what `burl-mcp --count-recipes` counted for one notebook. Of the
    # notebook it reads the id only, so it migrates and writes nothing.
    RECIPE_COUNTS_USAGE = "recipe-counts takes PATH, and at most one of --json and --delete"

    private def self.recipe_counts_of(path : String, json : Bool, delete : Bool,
                                      stdout : IO, stderr : IO) : Int32
      id = recipe_counts_id(path)
      unless id && OutsideIds.valid?(id)
        stderr.puts "This notebook's id is not one that burl makes, so it has no counts."
        return REFUSED
      end
      counts = Recipe::Counts.new
      if delete
        return recipe_counts_delete(counts, id, stdout, stderr)
      end
      table = counts.read(id)
      case table.state
      when .unreadable?
        stderr.puts "These counts cannot be read. Delete them with --delete."
        REFUSED
      when .counted?
        json ? recipe_counts_json(path, table, stdout) : recipe_counts_table(path, table, stdout)
        OK
      else
        stdout.puts "No counts for this notebook."
        OK
      end
    end

    private def self.recipe_counts_delete(counts : Recipe::Counts, id : String,
                                          stdout : IO, stderr : IO) : Int32
      stdout.puts counts.delete(id) ? "Deleted the counts for this notebook." : "No counts for this notebook."
      OK
    rescue ex : File::Error | IO::Error
      reason = ex.is_a?(File::Error) ? ex.os_error.try(&.message) : ex.message
      stderr.puts "Could not delete the counts for this notebook: #{reason}"
      REFUSED
    end

    private def self.recipe_counts_id(path : String) : String?
      require_notebook_file!(path)
      Database.read_beside(path) { |db| db.scalar("SELECT id FROM notebook_identity").as?(String) }
    rescue SQLite3::Exception | DB::Error
      # An older notebook has no id yet.
      nil
    end

    # Most runs first.
    private def self.recipe_counts_rows(table : Recipe::Counts::Table) : Array({String, Recipe::Counts::Row})
      table.rows.to_a.sort_by! { |key, row| {-row.runs, -row.sessions, key} }
    end

    private def self.recipe_counts_table(path : String, table : Recipe::Counts::Table, stdout : IO) : Nil
      stdout.puts "Recipe counts for #{path}, since #{table.since}"
      heads = {"Runs", "Sessions", "Failed", "Marked", "Undone", "Previews"}
      stdout << heads.join("  ") << "  " << "First".ljust(10) << "  " << "Last".ljust(10) << "  Steps\n"
      recipe_counts_rows(table).each do |key, row|
        numbers = {row.runs, row.sessions, row.failed, row.marked, row.undone, row.previews}
        numbers.each_with_index { |number, at| stdout << number.to_s.rjust(heads[at].size) << "  " }
        stdout << row.first << "  " << row.last << "  " << key << '\n'
      end
    end

    private def self.recipe_counts_json(path : String, table : Recipe::Counts::Table, stdout : IO) : Nil
      stdout.puts({"notebook" => path, "since" => table.since}.to_json)
      recipe_counts_rows(table).each do |key, row|
        stdout.puts({"steps" => key, "runs" => row.runs, "sessions" => row.sessions,
                     "failed" => row.failed, "marked" => row.marked, "undone" => row.undone,
                     "previews" => row.previews, "first" => row.first, "last" => row.last}.to_json)
      end
    end
  end
end
