require "cmark"

module Burl
  module UI
    # A thin, deliberately raylib-free wrapper over `cr-cmark-gfm` — Crystal
    # bindings to GitHub's own `cmark-gfm` C library, the same parser GitHub
    # renders markdown with.
    #
    # Why a real C library and not a hand-rolled parser: CommonMark alone is
    # a ~60-page specification with genuinely hostile corner cases (nested
    # emphasis delimiter runs, lazy continuation lines, link reference
    # definitions), and GFM adds tables, task lists, strikethrough and
    # autolinks on top. `ui/src/burl_ui/todotxt.cr` next door *is* hand
    # rolled, and the contrast is the point: todo.txt is one flat regex-
    # shaped line grammar, markdown is not.
    #
    # This module's only dependency is `cmark` — no raylib, no raylib-cr, no
    # GPU, no display — so `ui/spec/markdown_spec.cr` runs under a bare
    # `crystal spec`. That is a deliberate constraint, not an accident: the
    # renderer that will consume this (D8) is the part that needs pixels,
    # and keeping the parse/inspect half separable means the AST logic stays
    # testable without any of that. Keep it that way — anything here that
    # starts wanting a font metric or a colour belongs in the renderer.
    #
    # The `Cmark::Node` values handed back are thin wrappers over C pointers
    # owned by the document node `parse` returns. Keep that document alive
    # for as long as any node reached through it is in use; dropping it frees
    # the whole tree.
    module Markdown
      # Every GFM extension. burl renders whole note bodies, not user-
      # supplied HTML from the internet, so there is no reason to enable
      # only some of them — a table typed into a note should parse as a
      # table.
      EXTENSIONS = Cmark::Extension::All

      # Parses `source` as GitHub Flavored Markdown, returning the root
      # document node.
      def self.parse(source : String) : Cmark::Node
        Cmark.parse_document(source, Cmark::Option::None, EXTENSIONS)
      end

      # The top-level block nodes of a parsed document, in document order —
      # the list a renderer walks to lay a note body out.
      def self.blocks(node : Cmark::Node) : Array(Cmark::Node)
        node.children
      end

      def self.document?(node : Cmark::Node) : Bool
        node.type.document?
      end

      def self.heading?(node : Cmark::Node) : Bool
        node.type.heading?
      end

      # `1` for `#`, `6` for `######`, or nil when `node` is not a heading.
      # cmark reports 0 rather than raising for a non-heading, which is
      # exactly the kind of in-band sentinel that reads as a real level at
      # the call site; nil forces the caller to say what it means.
      def self.heading_level(node : Cmark::Node) : Int32?
        return nil unless heading?(node)
        node.heading_level
      end

      # A list container (`Item` children hang off this, not off the
      # paragraph).
      def self.list?(node : Cmark::Node) : Bool
        node.type.list?
      end

      def self.list_item?(node : Cmark::Node) : Bool
        node.type.item?
      end

      # True for a bulleted list; false for an ordered one *and* for
      # anything that is not a list at all, so pair it with `list?`.
      def self.bullet_list?(node : Cmark::Node) : Bool
        list?(node) && node.list_type.bullet?
      end

      def self.ordered_list?(node : Cmark::Node) : Bool
        list?(node) && node.list_type.ordered?
      end

      # `*one asterisk*` — italic. cmark calls it "emph"; the predicate is
      # named for what a reader of burl's renderer will be looking for.
      def self.emphasis?(node : Cmark::Node) : Bool
        node.type.emph?
      end

      # `**two asterisks**` — bold.
      def self.strong?(node : Cmark::Node) : Bool
        node.type.strong?
      end

      # A fenced or indented code block (a whole block), as opposed to
      # `inline_code?`'s `` `backticks` `` inside a paragraph.
      def self.code_block?(node : Cmark::Node) : Bool
        node.type.code_block?
      end

      def self.inline_code?(node : Cmark::Node) : Bool
        node.type.code?
      end

      def self.paragraph?(node : Cmark::Node) : Bool
        node.type.paragraph?
      end

      # The language tag off a fenced code block's info string
      # (```` ```crystal ```` → `"crystal"`), or nil for a bare fence or an
      # indented block. cmark keeps the whole info string, which may carry
      # more than the language (```` ```crystal linenos ````), so take the
      # first word — that is the part every highlighter agrees on.
      def self.code_language(node : Cmark::Node) : String?
        return nil unless code_block?(node)
        info = node.fence_info.strip
        return nil if info.empty?
        info.split(/\s+/).first
      end

      # The plain text of `node` and everything under it, markup stripped.
      #
      # Walked by hand rather than via `Cmark::Node#render_plaintext`: that
      # goes back through the C renderer, which hard-wraps at a column width
      # and re-emits list bullets and code fences — a *rendering* of the
      # node as text, not the node's text. This is what a caller asking
      # "what does this heading say" means.
      #
      # Softbreaks (a single newline inside a paragraph) become a space,
      # linebreaks (an explicit hard break) a newline, matching how the
      # source would read aloud.
      def self.text(node : Cmark::Node) : String
        String.build do |io|
          Cmark::EventIterator.new(node).each do |event|
            next unless event.enter?
            current = event.node
            case
            when current.type.text?, current.type.code?
              io << current.literal
            when current.type.code_block?
              io << current.literal
            when current.type.softbreak?
              io << ' '
            when current.type.linebreak?
              io << '\n'
            end
          end
        end
      end
    end
  end
end
