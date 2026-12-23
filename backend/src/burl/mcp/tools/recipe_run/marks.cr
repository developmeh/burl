module Burl
  module MCP
    # A sent recipe's marks. **A mark must teach** (burl-coordinator,
    # 2026-12-23): a step no verb reads comes with the nearest step
    # patterns, and a name that is not bound with the names that are.
    module RecipeMarks
      record Mark, line : Int32, start : Int32, stop : Int32, message : String, fix : Bool = false,
        nearest : Array(String)? = nil, bound : Array(String)? = nil do
        def to_json(json : JSON::Builder) : Nil
          json.object do
            json.field "line", line
            json.field "start", start
            json.field "end", stop
            json.field "message", message
            json.field "fix", fix
            nearest.try { |patterns| json.field "nearest", patterns }
            bound.try { |names| json.field "bound", names }
          end
        end
      end

      # What a model writes for a word burl's steps say otherwise.
      SAME = {"append" => "add", "insert" => "add", "remove" => "delete", "erase" => "delete",
              "create" => "make", "new" => "make", "mark" => "set", "change" => "set",
              "update" => "set"}

      def self.of(text : String, vocabulary : Burl::Recipe::Vocabulary, names : Int32) : Array(Mark)
        issues = Burl::Recipe.lint(text, Burl::Recipe::FORMAT, vocabulary)
        return unsendable(text) if issues.empty?
        lines = text.split('\n')
        reads = Burl::Recipe.step_reads(text, Burl::Recipe::FORMAT, vocabulary, nil)
        issues.map do |issue|
          nearest = issue.message.starts_with?("No verb reads this step.") ? nearest_to(lines[issue.line - 1]? || "") : nil
          bound = if issue.message.ends_with?(" is not bound.")
                    # The nearest ones, where there are many.
                    above = reads.select { |read| read.line < issue.line }.flat_map(&.names.map(&.text))
                    above.last(names) + BurlRecipe::Linter::DATE_WORDS
                  end
          Mark.new(issue.line, issue.start, issue.stop, issue.message, !issue.fix.nil?, nearest, bound)
        end
      end

      # A recipe the linter passes that still cannot be sent: nothing is
      # kept that could be scheduled or called.
      private def self.unsendable(text : String) : Array(Mark)
        blocks = BurlRecipe::Parser.note(text).blocks
        marks = [] of Mark
        blocks.each do |block|
          if block.kind.verb?
            marks << Mark.new(block.line, 0, 0, "A sent recipe is a \"Recipe:\", not a \"Verb:\"; a verb is a note.")
          end
          written = block.lines
          written.each do |line|
            next unless line.is_a?(BurlRecipe::Meta) && line.key == "Schedule"
            marks << Mark.new(line.line, 0, 0, "A sent recipe runs once, now; it has no schedule.")
          end
        end
        marks
      end

      private def self.words(line : String) : Set(String)
        bare = line.gsub(/"[^"]*"|\[\[[^\]]*\]\]|\{[^}]*\}/, " ")
        bare.downcase.scan(/[a-z]+/).map { |m| SAME[m[0]]? || m[0] }.to_set
      end

      # Up to three patterns sharing the most words with `line`, then
      # taking the kinds of value it gives, then the shortest.
      private def self.nearest_to(line : String) : Array(String)
        said = words(line)
        quotes = line.includes?('"')
        link = line.includes?("[[")
        scored = Verbs::REGISTRY.map(&.verb_spec).select { |spec| spec.recipe && spec.sent }.compact_map do |spec|
          shared = (words(spec.pattern) & said).size
          next if shared == 0
          unfit = 0
          unfit += 1 if quotes != spec.params.any?(&.kind.text?)
          unfit += 1 if link != spec.params.any?(&.kind.note?)
          {-shared, unfit, spec.pattern.size, spec.pattern}
        end
        scored.sort!.map(&.[3]).uniq!.first(3)
      end
    end
  end
end
