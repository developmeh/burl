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

      private def recipe_steps(arguments : JSON::Any) : String
        query = arguments["query"]?.try(&.as_s?) || ""
        raise ToolFailure.new("query is at most #{STEP_TEXT} bytes") if query.bytesize > STEP_TEXT
        offers = Burl::Recipe::Complete.steps(query, Burl::Recipe::Vocabulary.of(@notes)).reject do |offer|
          spec = Burl::Recipe::Complete.spec_of(offer.signature)
          !spec.nil? && !spec.sent
        end
        JSON.build do |json|
          json.object do
            json.field "steps" do
              json.array { offers.first(STEPS_LISTED).each { |offer| recipe_step(json, offer) } }
            end
            json.field "more", offers.size - STEPS_LISTED if offers.size > STEPS_LISTED
          end
        end
      end

      private def recipe_step(json : JSON::Builder, offer : Burl::Recipe::Complete::Offer) : Nil
        signature = offer.signature
        notebook = signature.origin.notebook? && !signature.burl_own?
        json.object do
          json.field "pattern", one_line(signature.pattern)
          json.field "does", one_line(offer.doc.first?.try(&.[1]) || "")
          writes = offer.doc.find { |label, _| label == "Writes" }.try(&.[1])
          # burl's own verbs that go through a list say no more than their text.
          writes ||= "what its steps write" if signature.burl_own?
          writes.try { |text| json.field "writes", one_line(text) }
          signature.result.try { |kind| json.field "holds", kind.to_s.downcase }
          json.field "source", notebook ? "notebook" : "built-in"
        end
      end

      private def one_line(text : String) : String
        line = text.each_line.first? || ""
        line.size > STEP_TEXT ? line[0, STEP_TEXT] : line
      end
    end
  end
end
