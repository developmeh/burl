module Burl
  module Recipe
    class Linter
      # The marks a call to a verb note can carry: the call that closes a
      # cycle this verb is on, a call into a cycle, or a call that nests
      # deeper than `MAX_DEPTH`.
      private def calls(phrase : Phrase, tokens : Array(Token), number : Int32) : Nil
        callee = phrase.note_id || return
        start, stop = tokens[0].start, tokens[-1].stop
        if (own = @note_id) && (cycle = @graph.cycle(own)) && cycle[0].line == number
          return add(number, start, stop, "Cycle: #{spell(cycle)}. A verb may not reach itself.")
        end
        if @graph.reaches_cycle?(callee)
          ring = @graph.cycle(callee).try { |c| " (#{c.map { |h| title(h.verb) }.push(title(callee)).join(" -> ")})" }
          return add(number, start, stop, "#{title(callee)} reaches a cycle#{ring}, so this step cannot run.")
        end
        chain = @graph.chain(callee)
        chain = [own] + chain if (own = @note_id) && @doc.head.verb?
        return if chain.size <= MAX_DEPTH
        add(number, start, stop,
          "Verbs nest #{chain.size} deep from here (#{chain.map { |id| title(id) }.join(" > ")}); the limit is #{MAX_DEPTH}.")
      end

      # "Tidy calls Sweep (here), and Sweep calls Tidy (Sweep, line 2)".
      private def spell(cycle : Array(Hop)) : String
        clauses = cycle.each_with_index.map do |hop, i|
          following = cycle[(i + 1) % cycle.size].verb
          where = i.zero? ? "here" : "#{title(hop.verb)}, line #{hop.line}"
          "#{title(hop.verb)} calls #{title(following)} (#{where})"
        end.to_a
        return clauses[0] if clauses.size == 1
        clauses[0...-1].join(", ") + ", and " + clauses[-1]
      end

      private def title(id : Int64) : String
        @vocabulary.verb_notes[id]?.try(&.title) || "note #{id}"
      end
    end
  end
end
