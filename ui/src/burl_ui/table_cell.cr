require "./markdown"
require "burl-md/table_source"

module Burl
  module UI
    # #213's identity and write-back, with no raylib in it.
    #
    # `app_table_cell.cr` is the surface -- focus state, the keyboard,
    # the flush -- and needs a window to exist at all. Everything that
    # can be *decided* rather than drawn lives here instead, which is
    # this shard's own convention for anything worth a spec: every file
    # under `ui/spec/` targets a module like this one, and not one of
    # them requires `app.cr`.
    #
    # What that buys is the assertion the ticket actually asks for.
    # "Click a cell, type, and the note's markdown source is correct
    # afterwards" is `.apply` returning a string, so
    # `ui/spec/table_cell_spec.cr` checks the *source text* rather than
    # a photograph of a render that might be wrong in the same direction
    # as the code that produced it.
    #
    # ## A cell's identity
    #
    # The ticket's triple -- the nth table in the body, the row within
    # it, the column -- is `Ref`. What travels on a `StyledSpan` and
    # through `App#build_actions` is that triple flattened to one
    # number, because a named action needs a *bound* (`MAX_TODO_TOGGLES`
    # is where that argument is written down) and three bounds multiply.
    # `.ref` is the single function that turns the number back into the
    # triple, so nothing else ever has to know the flattening exists.
    #
    # The numbering is: tables in `Markdown.tables` order (depth-first,
    # document order -- the order `App#append_block` reaches them, which
    # is what makes the renderer and the click agree), each contributing
    # `rows * Markdown.table_grid_columns` cells, row-major, header row
    # first.
    #
    # ## What is addressable and what is only drawn
    #
    # The grid above counts cells **as rendered**, padded cells
    # included: GFM pads a short body row out to the declared column
    # count and cmark really does hand back three cells for `| 1 |`
    # under a three-column header. Numbering against the rendered grid
    # is what keeps an ordinal stable -- it is what the renderer laid
    # out -- and `.source` is what says whether a given ordinal is
    # *editable*, by returning nil for a cell the source line does not
    # have. Nothing here ever adds a cell to a row; that is a structural
    # edit and #213 does not do them.
    module TableCell
      # One cell, as the ticket names one, plus the 0-based source line
      # its row was parsed from.
      #
      # `line` is carried rather than recomputed because knowing it took
      # a change to the parser (`Markdown::Node#table_row_line`), and a
      # second walk to recover it would be a second chance to disagree
      # with the first.
      record Ref, table : Int32, row : Int32, column : Int32, line : Int32

      # Which surface a Tab keypress belongs to.
      #
      # #187 wants Tab in the body to indent and outdent a selection;
      # `App#update_tree` has bound Tab to indent/outdent the *selected
      # note* since long before either ticket; and #213 wants it to walk
      # table cells. Three claims on one key, and the ticket is explicit
      # that the resolution has to be decided and asserted rather than
      # left to whichever handler is polled first.
      enum TabOwner
        # #213: the caret is in a table cell, and Tab means next cell.
        Cell
        # Whatever the surface underneath binds Tab to -- the tree's
        # indent/outdent, #187's body indent/outdent, `Find`'s scope
        # chip, `Tasks`' filter chip.
        Surface
      end

      # The rule, as a function, consulted at runtime by
      # `App#update_table_cell_keys` and asserted in
      # `ui/spec/table_cell_spec.cr`.
      #
      # **Tab belongs to a cell exactly when a cell has the caret and
      # the body does not.** Both halves are load-bearing:
      #
      #   * `cell_focused` alone is what keeps the tree's Tab: with no
      #     cell focused nothing changes, which is why this feature
      #     costs the existing keyboard model nothing at all.
      #   * `editing_body` is #187's half, and it is belt and braces
      #     rather than dead code. A cell can only be focused while the
      #     body pane is the read-only structural view
      #     (`App#structured_body_lines` returns nil while editing, so
      #     there is no table on screen and no span to click), but "the
      #     two states are disjoint" is a fact about three other
      #     methods, and this is the one place that has to be true. When
      #     #187 lands, its Tab reads this the other way round and gets
      #     `Surface` for free.
      def self.tab_owner(cell_focused : Bool, editing_body : Bool) : TabOwner
        cell_focused && !editing_body ? TabOwner::Cell : TabOwner::Surface
      end

      # How many cells `body`'s tables occupy on the rendered grid.
      # Padded cells counted, for the reason the module comment gives.
      def self.count(body : String) : Int32
        count(Markdown.parse(body))
      end

      # :ditto:
      def self.count(document : Markdown::Node) : Int32
        Markdown.tables(document).sum do |table|
          rows = table.children.count { |row| Markdown.table_row?(row) }
          rows * Markdown.table_grid_columns(table)
        end
      end

      # `ordinal` as a `Ref`, or nil when the body has no such cell.
      def self.ref(body : String, ordinal : Int32) : Ref?
        ref(Markdown.parse(body), ordinal)
      end

      # :ditto:
      def self.ref(document : Markdown::Node, ordinal : Int32) : Ref?
        return nil if ordinal < 0
        seen = 0
        Markdown.tables(document).each_with_index do |table, index|
          rows = table.children.select { |row| Markdown.table_row?(row) }
          columns = Markdown.table_grid_columns(table)
          next if rows.empty? || columns.zero?
          count = rows.size * columns
          if ordinal < seen + count
            local = ordinal - seen
            row = local // columns
            line = Markdown.table_row_line(rows[row])
            return nil unless line
            return Ref.new(index, row, local % columns, line - 1)
          end
          seen += count
        end
        nil
      end

      # The ordinal of table *index*'s first cell: every cell of the
      # tables before it, counted as `.count` counts them.
      def self.base(document : Markdown::Node, index : Int32) : Int32
        Markdown.tables(document).first(index).sum do |table|
          rows = table.children.count { |row| Markdown.table_row?(row) }
          rows * Markdown.table_grid_columns(table)
        end
      end

      # The 0-based line of table *index*'s header row, or nil when the
      # body has no such table. Plan 1009 matches a drawn table to
      # `BurlMd.tables`' by this line, since burl-md reads only top-level
      # tables and this numbering counts every table.
      def self.header_line(body : String, index : Int32) : Int32?
        table = Markdown.tables(Markdown.parse(body))[index]?
        head = table.try &.children.find { |row| Markdown.table_row?(row) }
        line = head.try { |row| Markdown.table_row_line(row) }
        line ? line - 1 : nil
      end

      # The ordinal of column *column* in table *index*'s row on 0-based
      # source line *line*, or nil when that table has no row there.
      # `.ref`'s inverse, for a row known by its line: the one `[ + row ]`
      # just wrote (plan 1009).
      def self.ordinal_at(body : String, index : Int32, line : Int32, column : Int32) : Int32?
        document = Markdown.parse(body)
        table = Markdown.tables(document)[index]?
        return nil unless table
        columns = Markdown.table_grid_columns(table)
        return nil unless 0 <= column < columns
        rows = table.children.select { |row| Markdown.table_row?(row) }
        r = rows.index { |row| Markdown.table_row_line(row) == line + 1 }
        r ? base(document, index) + r * columns + column : nil
      end

      # The `ordinal`-th cell's **source** text, or nil when the source
      # has no such cell.
      #
      # Nil is the out-of-range answer and the ragged-row answer at
      # once, which is right: both mean "the render shows a cell the
      # file does not have", and both must refuse a caret rather than
      # invent a pipe.
      #
      # Source and not render, which is #213's central decision. A cell
      # holding `**bold**` draws as one bold word and *is* nine
      # characters; one holding `[[Getting started]]` draws as a blue
      # link and is a wiki link's worth of brackets. Editing what is
      # drawn would mean re-deriving the markup from the styling on
      # commit -- a markdown *writer*, much larger than this ticket, and
      # with no correct answer at all for a link whose target was
      # renamed. So a focused cell shows its raw source and the rest of
      # the table stays rendered.
      def self.source(body : String, ordinal : Int32) : String?
        reference = ref(body, ordinal)
        return nil unless reference
        lines = body.split('\n')
        line = lines[reference.line]?
        return nil unless line
        BurlMd::TableSource.cell(line, reference.column)
      end

      # The one line of `body` that has to change to put `text` in the
      # `ordinal`-th cell: `{0-based line index, the new line}`, or nil
      # when there is no such cell in the source.
      #
      # A line rather than a whole body, because the caller is editing a
      # `TextEditor` buffer and replacing one row of it is what keeps
      # the undo history, the block ids and the rich-text offsets
      # honest. `.apply` next door is the whole-body version, for specs
      # and for anything that has a string rather than a buffer.
      #
      # `text` is escaped here (`BurlMd::TableSource.escape`) and stripped
      # first: a bare `|` typed into a cell would end it early and shift
      # every column after it, and leading or trailing spaces are
      # something the parser discards anyway.
      def self.rewrite(body : String, ordinal : Int32, text : String) : {Int32, String}?
        reference = ref(body, ordinal)
        return nil unless reference
        lines = body.split('\n')
        line = lines[reference.line]?
        return nil unless line
        replaced = BurlMd::TableSource.replace(line, reference.column, BurlMd::TableSource.escape(text.strip))
        return nil unless replaced
        {reference.line, replaced}
      end

      # `body` with the `ordinal`-th cell set to `text`, or nil when
      # there is no such cell.
      #
      # The shape a spec wants: what the note's markdown says
      # afterwards, which is #213's own definition of the feature
      # working.
      def self.apply(body : String, ordinal : Int32, text : String) : String?
        change = rewrite(body, ordinal, text)
        return nil unless change
        lines = body.split('\n')
        lines[change[0]] = change[1]
        lines.join('\n')
      end
    end
  end
end
