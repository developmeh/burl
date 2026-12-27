require "cmark"
require "burl-md"

module Burl
  # The two pieces of cmark plumbing more than one backend module needs:
  # parsing a body to a raw C document, and asking a raw node what core
  # type it is.
  #
  # ## Why this exists rather than a second copy
  #
  # `MarkdownTasks` had both inline, and its own comment says
  # `parse_to_c` is *"the same inlining `ui/src/burl_ui/markdown.cr`
  # performs, verbatim"* — a deliberate copy across a shard boundary,
  # because `backend/` cannot require `ui/`. That argument does not
  # reach a **second copy inside `backend/`**, which is what a heading
  # scan would have been: the same twenty lines, in the same directory,
  # able to drift from each other with nothing to say so. This file is
  # those twenty lines with one home.
  #
  # ## No `Cmark::Node` is ever constructed
  #
  # The whole reason both callers work against `LibCmark` pointers
  # rather than the shard's wrapper: `Cmark::Node` registers a
  # per-node finalizer over a pointer into a tree the caller frees, so
  # constructing them over a large document is a crash waiting for a
  # collection. Everything here is raw and the caller owns the free.
  module CmarkDoc
    # Every GFM extension, matching `Burl::UI::Markdown::EXTENSIONS` and
    # `MarkdownTasks`' own constant before it moved here. A scan that
    # attached fewer would disagree with the renderer about what the
    # document contains, which is the one thing a parser must not do.
    EXTENSIONS = Cmark::Extension::All

    # Parse `source` to a raw document. **The caller owns it** and must
    # `cmark_node_free` it — `cmark_parser_finish` hands ownership over,
    # and freeing the parser does not free the document.
    def self.parse(source : String) : Cmark::LibCmark::CmarkNode*
      allocator = Cmark::LibCmark.cmark_get_default_mem_allocator
      parser = Cmark::LibCmark.cmark_parser_new_with_mem(Cmark::Option::None.value, allocator)
      raise Cmark::Error.new("cmark_parser_new_with_mem returned NULL") if parser.null?
      begin
        EXTENSIONS.each do |extension|
          name = extension.to_s.downcase
          extension_p = Cmark::LibCmark.cmark_find_syntax_extension(name)
          raise Cmark::Error.new("Invalid syntax extension `#{name}`.") if extension_p.null?
          if Cmark::LibCmark.cmark_parser_attach_syntax_extension(parser, extension_p).zero?
            raise Cmark::Error.new("Could not attach syntax extension `#{name}`.")
          end
        end
        fed = BurlMd::Doc.spaced_returns(source)
        Cmark::LibCmark.cmark_parser_feed(parser, fed, LibC::SizeT.new(fed.bytesize))
        root = Cmark::LibCmark.cmark_parser_finish(parser)
        raise Cmark::Error.new("cmark_parser_finish returned NULL") if root.null?
        root
      ensure
        # Freeing the parser does not free the document it produced;
        # `cmark_parser_finish` hands ownership of that to the caller.
        Cmark::LibCmark.cmark_parser_free(parser)
      end
    end

    # A node's text with markup stripped: its literals in document
    # order, softbreaks as spaces so a wrapped construct reads as the
    # one sentence it is, linebreaks kept.
    #
    # **This is why a label is the parser's answer and not the raw
    # line.** A heading inside a block quote has `> ` in front of it and
    # a heading inside a list has the bullet; stripping those at the
    # source would be a second markup rule, then a third, in a module
    # whose whole argument is that only the parser knows. `MarkdownTasks`
    # reached the same conclusion for an item's text before this moved
    # here.
    def self.text_of(p : Cmark::LibCmark::CmarkNode*) : String
      String.build { |io| append_text(io, p) }
    end

    def self.append_text(io : IO, p : Cmark::LibCmark::CmarkNode*) : Nil
      case core_type(p)
      when .text?, .code?, .code_block?
        literal = Cmark::LibCmark.cmark_node_get_literal(p)
        io << String.new(literal) unless literal.null?
      when .softbreak?
        io << ' '
      when .linebreak?
        io << '\n'
      end
      child_p = Cmark::LibCmark.cmark_node_first_child(p)
      until child_p.null?
        append_text(io, child_p)
        child_p = Cmark::LibCmark.cmark_node_next(child_p)
      end
    end

    # Core node types only — the GFM extension types are registered at
    # runtime and fall to `None` here, which is the right answer for
    # every question either caller asks.
    def self.core_type(p : Cmark::LibCmark::CmarkNode*) : Cmark::NodeType
      Cmark::NodeType.from_value?(Cmark::LibCmark.cmark_node_get_type(p).value) ||
        Cmark::NodeType::None
    end
  end
end
