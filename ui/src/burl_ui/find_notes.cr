module Burl
  module UI
    # The gray notes on each Find that a pass found nothing for, and the
    # text it read (plan 430, slice NAMES). A note stays while the next pass
    # is pending, since lines that moved up and back after every save would
    # annoy whoever types below them (burl-coordinator, 2026-12-22). It goes
    # at once when its own line changes, or a line that sets a name it
    # reads. It holds no window.
    class FindNotes
      # `lines` is the text the pass read, and `places` where its names are.
      def initialize(@lines : Array(String), @nothing : Array(BurlRecipe::Find::Nothing), places : Array(BurlRecipe::Names::Place))
        @needs = {} of Int32 => Set(Int32)
        @nothing.each { |found| @needs[found.line] = needs(found.line, places) }
      end

      def self.none : FindNotes
        new([] of String, [] of BurlRecipe::Find::Nothing, [] of BurlRecipe::Names::Place)
      end

      # The notes that still stand in `lines`, each on the line its step is
      # on now. What changed is read as one stretch: the lines above it are
      # where they were, and those below it moved together.
      def standing(lines : Array(String)) : Array(BurlRecipe::Find::Nothing)
        return @nothing if @nothing.empty? || lines == @lines
        least = {lines.size, @lines.size}.min
        above = (0...least).index { |k| lines[k] != @lines[k] } || least
        below = (0...least - above).index { |k| lines[-1 - k] != @lines[-1 - k] } || least - above
        moved = lines.size - @lines.size
        @nothing.compact_map do |found|
          next unless @needs[found.line].all? { |line| line <= above || line > @lines.size - below }
          found.line <= above ? found : found.copy_with(line: found.line + moved)
        end
      end

      def empty? : Bool
        @nothing.empty?
      end

      # `line` and every line that sets a name it reads, or a name one of
      # those reads.
      private def needs(line : Int32, places : Array(BurlRecipe::Names::Place)) : Set(Int32)
        found = Set{line}
        queue = [line]
        while at = queue.pop?
          places.each do |place|
            next if place.line != at || place.bound.zero?
            queue << place.bound if found.add?(place.bound)
          end
        end
        found
      end
    end
  end
end
