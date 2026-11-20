module Burl
  module Recipe
    class Linter
      # The marks a call to a verb note can carry: the call that closes a
      # cycle this verb is on, a call into a cycle, a call that nests
      # deeper than `MAX_DEPTH`, or a call to a verb note that does not
      # lint clean itself (burl-support2's break pass on slice 4a: such a
      # note's steps cannot be planned -- a line no verb reads, or one two
      # verbs read -- and the recipe linted clean regardless). That note's
      # own lint applies this rule to its calls, so a problem at any depth
      # reaches the recipe, one call at a time.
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
        if chain.size > MAX_DEPTH
          return add(number, start, stop,
            "Verbs nest #{chain.size} deep from here (#{chain.map { |id| title(id) }.join(" > ")}); the limit is #{MAX_DEPTH}.")
        end
        count = @vocabulary.verb_problems(callee)
        return if count.zero?
        add(number, start, stop,
          "#{title(callee)} has #{count == 1 ? "1 problem" : "#{count} problems"}, so this step cannot run.")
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
