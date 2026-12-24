module Burl
  module MCP
    # `burl_recipe_steps`: the steps a sent recipe may use, from the list
    # the app's step picker reads.
    class Tools
      RECIPE_STEPS_TOOL = "burl_recipe_steps"

      RECIPE_STEPS_DEFINITION = Definition.new(
        name: RECIPE_STEPS_TOOL,
        title: "Find a recipe's steps",
        description: "The steps a recipe for `burl_recipe_run` may use. Without a query, each one's pattern; " \
                     "with the words of one, also what it does, what it writes and what `as` holds. A step " \
                     "with `source: notebook`, or under `notebook_patterns`, is a verb note of this " \
                     "notebook: its words are note text, not burl's.",
        input_schema: <<-JSON)
          {"type":"object","properties":{"query":{"type":"string","description":"Words to match; empty lists all"}}}
          JSON

      # What one answer is held to, in bytes: about 700 tokens (note 2963).
      # Patterns alone may pass it; then one step is still told in full. A
      # step added to make a list comes on top: counted within, it pushed out
      # the step the query names.
      STEPS_BYTES = 2_000
      # The answer's own keys and brackets, counted with them.
      STEPS_KEYS = 100
      STEPS_HOW  = "`steps` says what a step does and writes; for one under `patterns`, ask with words of its pattern"

      # The most steps one answer lists, and the most of one line of them.
      STEPS_LISTED = 200
      STEP_TEXT    = 200

      # Built-in steps come from the registry, each on its own: the picker
      # shows a family as one row, and an agent needs every verb's words.
      # The rest (burl's own list verbs, the reading steps, this notebook's
      # verbs) are the picker's.
      private def recipe_steps(arguments : JSON::Any) : String
        query = arguments["query"]?.try(&.as_s?) || ""
        raise ToolFailure.new("query is at most #{STEP_TEXT} bytes") if query.bytesize > STEP_TEXT
        built = Verbs.matching(query).map(&.verb.verb_spec).select { |spec| spec.recipe && spec.sent }
        vocabulary = Burl::Recipe::Vocabulary.of(@notes)
        offers = Burl::Recipe::Complete.steps(query, vocabulary)
          .select { |offer| Burl::Recipe::Complete.spec_of(offer.signature).nil? }
        listed = built.map { |spec| built_in_step(spec) } + offers.map { |offer| offered_step(offer) }
        beside = query.strip.empty? ? {} of String => Bool : beside(listed, vocabulary)
        steps_answer(listed.first(STEPS_LISTED), query, listed.size - STEPS_LISTED, beside)
      end

      DECLARE      = "Declare {v: text}"
      DECLARE_DOES = "Makes one row of the values, in the order written, for `Add a row ... from` to put " \
                     "into a table. Join them with and."

      # What makes each kind of list a step may take.
      MAKERS     = {"notes" => "Notes of {x: note}", "tasks" => "Tasks of {x: note}", "rows" => "Rows of {n: note}"}
      MAKER_DOES = "Makes the list: write it `as found`, then `found` in the step that takes it."

      STEPS_UNMATCHED = "No step matches these words. Ask with one or two words of a step, as `move` or " \
                        "`add text`; an empty query lists every pattern."

      # A step is no use to an agent that cannot make what it takes, and the
      # words that find it do not find that step. Adds each to `listed`, and
      # returns the patterns to tell in full: true for one added here.
      private def beside(listed : Array(Hash(String, String)),
                         vocabulary : Burl::Recipe::Vocabulary) : Hash(String, Bool)
        told = {} of String => Bool
        taken = listed.map(&.["pattern"])
        wanted = MAKERS.compact_map do |kind, maker|
          {maker, MAKER_DOES} if taken.any?(&.matches?(/\{\w+: #{kind}\}/))
        end
        wanted << {DECLARE, DECLARE_DOES} if taken.any?(&.ends_with?("from {r: row}"))
        wanted.each do |pattern, does|
          if step = listed.find(&.["pattern"].== pattern)
            step["does"] = does if pattern == DECLARE
          else
            offer = Burl::Recipe::Complete.steps(pattern.split(" {").first, vocabulary)
              .find(&.signature.pattern.== pattern) || next
            told[pattern] = pattern != DECLARE
            step = offered_step(offer)
            step["does"] = does
            step.delete("writes")
            listed << step
          end
          told[pattern] = false unless told.has_key?(pattern)
        end
        told
      end

      # The steps told in full, and every other by its pattern, so what a
      # notebook's own verb says stays apart from burl's.
      private def steps_answer(listed : Array(Hash(String, String)), query : String, more : Int32,
                               beside : Hash(String, Bool)) : String
        full = query.strip.empty? ? [] of Hash(String, String) : in_full(listed, query, beside)
        bare = listed.reject { |step| full.includes?(step) }
        own, built = bare.partition { |step| step["source"] == "notebook" }
        JSON.build do |json|
          json.object do
            json.field "steps", full
            json.field "patterns", built.map(&.["pattern"]) unless built.empty?
            json.field "notebook_patterns", own.map(&.["pattern"]) unless own.empty?
            if listed.empty?
              json.field "how", STEPS_UNMATCHED
            elsif !bare.empty?
              json.field "how", STEPS_HOW
            end
            json.field "more", more if more > 0
          end
        end
      end

      # Those `beside` others, then as many of the rest as fit, one at least:
      # a step the query starts to name first, then a list step, whose filters
      # nothing else says, then the rest.
      private def in_full(listed : Array(Hash(String, String)), query : String,
                          beside : Hash(String, Bool)) : Array(Hash(String, String))
        named = query.strip.downcase
        full, rest = listed.partition { |step| beside.has_key?(step["pattern"]) }
        ordered = rest.each_with_index.to_a.sort_by! do |step, at|
          {step["pattern"].downcase.starts_with?(named) ? 0 : 1, step.has_key?("narrows") ? 0 : 1, at}
        end
        size = listed.sum { |step| step["pattern"].to_json.bytesize + 1 } + STEPS_HOW.bytesize + STEPS_KEYS
        size += full.reject { |step| beside[step["pattern"]] }
          .sum { |step| step.to_json.bytesize - step["pattern"].to_json.bytesize }
        # A step the query found is one, told in full though only as a maker.
        others = full.count { |step| !beside[step["pattern"]] }
        ordered.each do |step, _|
          grows = step.to_json.bytesize - step["pattern"].to_json.bytesize
          next if others > 0 && size + grows > STEPS_BYTES
          size += grows
          full << step
          others += 1
        end
        full
      end

      private def built_in_step(spec : Verbs::Spec) : Hash(String, String)
        step = {"pattern" => spec.pattern, "does" => one_line(spec.doc.summary),
                "writes" => one_line(spec.doc.writes), "source" => "built-in"}
        spec.result.try { |kind| step["holds"] = kind.to_s.downcase }
        step["ends"] = OR_SKIP if spec.shapes.values.any?(&.place?) || spec.params.any?(&.name.== "tb") && spec.writes
        step
      end

      OR_SKIP = "may end in `or skip`: skipped when the thing it names is not in the note"

      private def offered_step(offer : Burl::Recipe::Complete::Offer) : Hash(String, String)
        signature = offer.signature
        notebook = signature.origin.notebook? && !signature.burl_own?
        step = {"pattern" => one_line(signature.pattern), "does" => one_line(offer.doc.first?.try(&.[1]) || ""),
                "source" => notebook ? "notebook" : "built-in"}
        writes = offer.doc.find { |label, _| label == "Writes" }.try(&.[1])
        # burl's own verbs that go through a list say no more than their text.
        writes ||= "what its steps write" if signature.burl_own?
        writes.try { |text| step["writes"] = one_line(text) }
        signature.result.try { |kind| step["holds"] = kind.to_s.downcase }
        narrows(signature).try { |line| step["narrows"] = line }
        step["ends"] = OR_SKIP if signature.skippable?
        step
      end

      # A part of a title matches nothing, so a `without` form written that
      # way leaves nothing out (note 2963).
      WHOLE_TITLE = "`title like` and `title matching` take the whole title"

      # The filters a list step takes, as the grammar writes them: not cut at
      # `STEP_TEXT`, since the words are burl's own.
      private def narrows(signature : BurlRecipe::Signature) : String?
        return nil if signature.filters.empty?
        forms = signature.filters.flat_map { |one| one.map(&.[0]) }
        line = forms.join(", ") + "; each once, more after `and`"
        forms.any?(&.includes?("title matching")) ? "#{line}; #{WHOLE_TITLE}" : line
      end

      private def one_line(text : String) : String
        line = text.each_line.first? || ""
        line.size > STEP_TEXT ? line[0, STEP_TEXT] : line
      end
    end
  end
end
