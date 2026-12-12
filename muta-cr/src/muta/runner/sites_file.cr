require "./refusal"
require "./tree"
require "../sites"

module Muta
  module Runner
    # A sites file is a list of line numbers, and a line number is a fact
    # about one tree.
    module SitesFile
      # The sites of `path`, refused unless its first line is `#rev <sha>`
      # naming `dir`'s HEAD, and refused when a site appears twice.
      #
      # A commit between writing the file and running it moves every site
      # below its edits. In burl's 40-mutant bracket one site had moved 19
      # lines, and was caught only because the line it then named was a
      # comment. A repeated site would run one mutant once per copy.
      def self.read(path : String, dir : String) : Array(Sites::Site)
        lines = File.read_lines(path)
        stamped = lines.first?.try(&.match(/\A#rev +(\S+)/)).try(&.[1])
        head = Tree.head(dir)
        if stamped.nil?
          raise Refusal.new("#{path} carries no '#rev <sha>' first line, so nothing can say which " \
                            "tree its line numbers describe. `muta-cr sites` writes one", 7)
        end
        if stamped != head
          raise Refusal.new("#{path} was generated at #{stamped} and #{dir} is at #{head}. Every site " \
                            "below a changed line has moved; list the sites again against this tree", 7)
        end
        body = lines.reject { |l| l.starts_with?('#') || l.strip.empty? }
        if dup = body.tally.find { |_, n| n > 1 }
          raise Refusal.new("the site #{dup[0]} appears #{dup[1]} times in #{path}, so one mutant " \
                            "would run for each", 12)
        end
        body.map do |l|
          Sites::Site.parse(l)
        rescue ex : ArgumentError
          raise Refusal.new("#{path}: #{ex.message}", 7)
        end
      rescue ex : File::Error
        raise Refusal.new("#{path}: #{ex.message}", 7)
      end
    end
  end
end
