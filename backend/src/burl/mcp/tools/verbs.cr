# The verb tools (plan 430, slice 0): every verb in `Burl::Verbs::REGISTRY`
# runs as the MCP tool its spec names, and `burl_verb_search` searches the
# registry.
#
# A verb's tool answers as the hand-written tools for those two notes did:
# the note it acted on, without its body. A verb's `Refused` becomes a
# `ToolFailure` with the same message, so an agent sees the refusals it
# saw before the verb moved onto the registry.
module Burl
  module MCP
    class Tools
      # The verb whose tool is `name`, run; or nil when `name` is no verb's.
      private def dispatch_verb(name : String, arguments : JSON::Any) : String?
        verb = Burl::Verbs.by_tool(name) || return nil
        id = begin
          verb.call(@notes, Burl::Verbs::Args.new(arguments))
        rescue ex : Burl::Verbs::Refused
          raise ToolFailure.new(ex.message || "#{name} rejected")
        end
        JSON.build { |json| write_note(json, fetch(id), body: false) }
      end

      private def verb_search(args : JSON::Any) : String
        mode = case arg_s?(args, "mode")
               when nil, "loose" then Burl::Verbs::SearchMode::Loose
               when "prefix"     then Burl::Verbs::SearchMode::Prefix
               else                   raise ToolFailure.new("mode must be \"prefix\" or \"loose\"")
               end
        # A verb that is no MCP tool is not offered to an agent either, or it
        # would list a tool the server refuses (burl-support2's F2 on S4).
        matches = Burl::Verbs.matching(arg_s?(args, "query") || "", mode).select(&.verb.verb_spec.mcp)
        JSON.build do |json|
          json.object do
            json.field "count", matches.size
            json.field "verbs" do
              json.array { matches.each { |match| write_verb(json, match.verb.verb_spec) } }
            end
          end
        end
      end

      private def write_verb(json : JSON::Builder, spec : Burl::Verbs::Spec) : Nil
        json.object do
          json.field "name", spec.name
          json.field "pattern", spec.pattern
          json.field "tool", spec.tool
          json.field "writes", spec.writes
          json.field "source", spec.source.notebook? ? "notebook" : "built-in"
          json.field "summary", spec.doc.summary
          json.field "params" do
            json.array do
              spec.params.each do |param|
                json.object do
                  json.field "name", param.name
                  json.field "kind", param.kind.to_s.downcase
                  json.field "required", param.required
                  json.field "description", param.description
                end
              end
            end
          end
          json.field "doc_writes", spec.doc.writes
          json.field "doc_preview", spec.doc.preview
        end
      end
    end
  end
end

module Burl
  module MCP
    class Tools
      # `burl_recipe_lint` (plan 430, slice 2): the marks the app draws on
      # a recipe, as data. A recipe note is linted whole; a markdown
      # note's ```recipe fences are linted, its prose is not. `body`, when
      # given, is linted in place of the stored text, so an agent can lint
      # a recipe before writing it. Reads only.
      #
      # Each issue says whether it has a fix, and `fixed_body` is the text
      # with every fix applied, or null when no issue has one (RECIPEFIX,
      # REVIEW 2151 item 2). Writing it stays with the write tools.
      private def recipe_lint(args : JSON::Any) : String
        note = fetch(arg_i64(args, "id"))
        unless note.format == Burl::Recipe::FORMAT || note.format == "markdown"
          raise ToolFailure.new("Note #{note.id} is #{note.format}: burl_recipe_lint reads recipe notes, " \
                                "and the ```recipe fences of markdown notes")
        end
        body = arg_s?(args, "body") || note.body
        vocabulary = Burl::Recipe::Vocabulary.of(@notes, {note.id, body})
        issues = Burl::Recipe.lint(body, note.format, vocabulary, note.id)
        fixable = issues.count(&.fix)
        JSON.build do |json|
          json.object do
            json.field "note_id", note.id
            json.field "format", note.format
            json.field "count", issues.size
            json.field "fixable", fixable
            json.field "fixed_body", fixable > 0 ? Burl::Recipe.fixed(body, note.format) : nil
            json.field "issues" do
              json.array do
                issues.each do |issue|
                  json.object do
                    json.field "line", issue.line
                    json.field "start", issue.start
                    json.field "end", issue.stop
                    json.field "message", issue.message
                    json.field "fix", !issue.fix.nil?
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
