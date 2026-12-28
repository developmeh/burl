require "./refusal"
require "./tree"
require "../sites"
require "../gate/results"

module Muta
  module Runner
    # What an earlier run of the same sites file left in the output
    # directory, so a run killed part-way goes on from the next site.
    module Progress
      IN_FLIGHT = "in-flight.tsv"

      # The rows already recorded in `dest`, each checked against the
      # site at its place in the sites file.
      #
      # Without `resume`, rows already there refuse with 16: a results
      # file is days of a box's work, and a run started again without the
      # flag would write over it. With it, a row that is not about its
      # site refuses with 16 as well, because the file is then another
      # sites file's. A last line with no newline is a row the kill cut
      # short; it is dropped and its mutant runs again.
      def self.recorded(dest : String, sites : Array(Sites::Site), resume : Bool) : Array(Gate::Results::Row)
        path = File.join(dest, "results.tsv")
        return [] of Gate::Results::Row unless File.exists?(path)
        text = File.read(path)
        cut = text.rindex('\n')
        whole = cut ? text[0..cut] : ""
        rows = Gate::Results.parse(whole, path)
        if !resume
          return rows if rows.empty?
          raise Refusal.new("#{path} already holds #{rows.size} row(s). --resume goes on from the next " \
                            "site; another --out starts a run of its own", 16)
        end
        rows.each_with_index do |row, i|
          site = sites[i]?
          next if site && about?(row, site, i + 1)
          raise Refusal.new("row #{i + 1} of #{path} is #{row.file}:#{row.line}:#{row.op}:#{row.token}, " \
                            "and the sites file's site #{i + 1} is #{site ? site.to_s : "absent"}. " \
                            "These results are another sites file's", 16)
        end
        File.write(path, whole) unless whole == text
        upgrade(path, rows) unless whole.starts_with?("#{Gate::Results::MAGIC}\n")
        rows
      rescue ex : Gate::Refusal
        raise Refusal.new("#{ex.message}; a results file that does not parse cannot be resumed", 16)
      end

      # Writes the rows of an older format again in the one the run appends:
      # a file of two row lengths does not parse.
      private def self.upgrade(path : String, rows : Array(Gate::Results::Row)) : Nil
        File.open("#{path}.new", "w") do |f|
          Gate::Results.write_header(f)
          rows.each { |row| Gate::Results.write_row(f, row) }
        end
        File.rename("#{path}.new", path)
      end

      private def self.about?(row : Gate::Results::Row, site : Sites::Site, n : Int32) : Bool
        row.n == n.to_s && row.file == site.path && row.line == site.line && row.op == site.op &&
          row.token == site.token
      end

      # Names the mutant about to be applied, before its file is written.
      def self.mark(dest : String, n : Int32, path : String) : Nil
        File.write(File.join(dest, IN_FLIGHT), "#{n}\t#{path}\n")
      end

      def self.clear(dest : String) : Nil
        File.delete?(File.join(dest, IN_FLIGHT))
      end

      # Puts back the one file a killed run was mutating. A kill runs no
      # `ensure`, so the mutation is still on disk; the marker names it,
      # and nothing else is restored: any other change in the tree is
      # somebody's work, and the clean-tree guard that follows refuses on
      # it.
      def self.recover(dest : String, dir : String) : String?
        marker = File.join(dest, IN_FLIGHT)
        return nil unless File.exists?(marker)
        path = File.read(marker).chomp.split('\t')[1]?
        Tree.git(dir, ["checkout", "--", path]) if path && !path.empty?
        File.delete?(marker)
        path
      end
    end
  end
end
