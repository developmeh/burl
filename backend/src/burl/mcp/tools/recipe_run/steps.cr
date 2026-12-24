module Burl
  module MCP
    # `burl_recipe_steps`: the steps a sent recipe may use, from the list
    # the app's step picker reads.
    class Tools
      RECIPE_STEPS_TOOL = "burl_recipe_steps"

      RECIPE_STEPS_DEFINITION = Definition.new(
        name: RECIPE_STEPS_TOOL,
        title: "Find a recipe's steps",
        description: "The steps a recipe for `burl_recipe_run` may use: each one's pattern, what it does, " \
                     "what it writes and what `as` holds. A step with `source: notebook` is a verb note of " \
                     "this notebook: its words are note text, not burl's.",
        input_schema: <<-JSON)
          {"type":"object","properties":{"query":{"type":"string","description":"Words to match; empty lists all"}}}
          JSON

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
        offers = Burl::Recipe::Complete.steps(query, Burl::Recipe::Vocabulary.of(@notes))
          .select { |offer| Burl::Recipe::Complete.spec_of(offer.signature).nil? }
        listed = built.map { |spec| built_in_step(spec) } + offers.map { |offer| offered_step(offer) }
        JSON.build do |json|
          json.object do
            json.field "steps", listed.first(STEPS_LISTED)
            json.field "more", listed.size - STEPS_LISTED if listed.size > STEPS_LISTED
          end
        end
      end

      private def built_in_step(spec : Verbs::Spec) : Hash(String, String)
        step = {"pattern" => spec.pattern, "does" => one_line(spec.doc.summary),
                "writes" => one_line(spec.doc.writes), "source" => "built-in"}
        spec.result.try { |kind| step["holds"] = kind.to_s.downcase }
        step
      end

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
