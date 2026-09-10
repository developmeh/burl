require "./footer"

module Burl
  module UI
    # **What one SEARCHES row says** (#497, note 81 §11 item 6 as decided
    # by §14 Q4).
    #
    #     "invoice" in Examp..  2 x
    #
    # The query, an optional kind glyph, the scope truncated, the hit
    # count right-aligned, and the `x` that removes the reference.
    #
    # Paul decided §14 Q4 **against the recommendation**: the
    # recommendation was query + glyph + count + `x` with the scope
    # living only in FILTERS, and the scope came into the row. Kinds
    # stayed in FILTERS. So this file's whole job is fitting one more
    # elastic string into a column that is 220 by default and 170 at its
    # minimum, and note 81 §14 Q1 is explicit that **every width from
    # 170 up must draw everything** -- 170 is a squeezed window, never a
    # second design.
    #
    # ## Why this is not in `app_searches.cr`
    #
    # Its own raylib-free file on the `regions.cr` / `context_section.cr`
    # precedent, and #497 has a sharper reason than either of those.
    # `checks.burl-ui-spec` compiles no `app_*.cr` file at all -- **`App`
    # is never constructed in `ui/spec/` and no spec requires any of
    # them** -- so a layout rule written inside the drawing is not merely
    # unspecced, it is not type-checked either until the `burl-ui` binary
    # reaches it from `main`. Every text decision here is a pure function
    # of a string and a measuring block, which puts it in the suite that
    # does run, and leaves the drawing with nothing to decide but where.
    #
    # ## What gets sacrificed, and why it is the scope
    #
    # `app_attachments.cr` states the rule this follows: truncate the
    # part the reader can recover. A reader who has lost characters off
    # the *scope* can select the row and read it in full in FILTERS,
    # which is exactly what §14 Q4 keeps FILTERS for. A reader who has
    # lost the *query* has lost the row's identity and has nowhere to get
    # it back. So the scope is elastic and the query is not, which is
    # also what Paul's own `"invoice" in Examp...` shows.
    #
    # Below that, `Footer.truncate_keeping` degrades to truncating the
    # whole string, so a 170px column with a long query still draws
    # something honest rather than nothing.
    module ReferenceRow
      # `"invoice" in Examples` -- spaced so the scope reads as a phrase
      # rather than as a second field.
      SCOPE_JOIN = " in "

      # The remove affordance, ASCII for #260's reason -- the same
      # substitution `ContextSection`'s `v `/`> ` chevron and its
      # `... N more` already make, and the one `CONTEXT_HEADER_LABEL`
      # documents. Note 81 writes `×`; burl-ui cannot draw one.
      REMOVE = "x"

      # The whole right-hand side: the hit count and the `x`, which are
      # drawn together and right-aligned as one string.
      #
      # One string rather than two draws because they are one *block* --
      # the count is what the `x` is about, and a layout that measured
      # them separately would have to keep the gap between them in a
      # third place.
      def self.tail(count : Int32) : String
        "#{count} #{REMOVE}"
      end

      # The left-hand side, fitted to `max_width`.
      #
      # `glyph` is `Source#kind_glyph` -- `.re` for a regexp search, nil
      # for everything else -- and rides directly after the query
      # because it is *about* the query: it says how the text left of it
      # is being matched, and a glyph at the far end of the row would
      # read as a property of the scope.
      #
      # `scope` is `Source#scope_label(notes)`, already joined and
      # untruncated by the source. **Nil means the whole notebook**, and
      # the row then draws no `in ...` at all rather than `in (all)`:
      # there is no third state, an empty scope and a cleared one are
      # the same array, and a row that said `in everything` would be
      # spending 158 pixels on a tautology.
      def self.head(query : String, scope : String?, glyph : String?,
                    max_width : Int32, & : String -> Int32) : String
        stem = glyph ? "#{query} #{glyph}" : query
        if scope.nil?
          return Footer.truncate(stem, max_width) { |s| yield s }
        end
        Footer.truncate_keeping("#{stem}#{SCOPE_JOIN}", scope, "", max_width) do |s|
          yield s
        end
      end
    end
  end
end
