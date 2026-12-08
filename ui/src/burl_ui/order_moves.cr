module Burl
  module UI
    # Which lines of one side "moved", for the order card (MR-PANE, note
    # 1068; REVIEW 2332 item 2: "Lines that moved are blue"). A line moved
    # unless it is in **every** longest run of lines that kept their base
    # order. So of two lines swapped, both moved, since either could have
    # stayed; and a line taken from the end to near the top moved alone,
    # since everything it passed kept its order. Lines the base does not
    # hold are new, not moved.
    module OrderMoves
      # Indexes into `side` of the lines that moved.
      def self.moved(base : Array(String), side : Array(String)) : Set(Int32)
        at = {} of String => Int32
        base.each_with_index { |line, i| at[line] ||= i }
        known = side.each_index.select { |i| at.has_key?(side[i]) }.to_a
        seq = known.map { |i| at[side[i]] }
        n = seq.size
        ends = Array.new(n, 1)   # longest increasing run ending at k
        starts = Array.new(n, 1) # longest increasing run starting at k
        n.times { |k| k.times { |j| ends[k] = {ends[k], ends[j] + 1}.max if seq[j] < seq[k] } }
        (n - 1).downto(0) { |k| (k + 1...n).each { |j| starts[k] = {starts[k], starts[j] + 1}.max if seq[j] > seq[k] } }
        best = ends.max? || 0
        on_some = (0...n).select { |k| ends[k] + starts[k] - 1 == best }
        by_rank = on_some.group_by { |k| ends[k] }
        stayed = by_rank.values.select { |ks| ks.size == 1 }.map(&.first).to_set
        moved = Set(Int32).new
        known.each_with_index { |i, k| moved << i unless stayed.includes?(k) }
        moved
      end
    end
  end
end
