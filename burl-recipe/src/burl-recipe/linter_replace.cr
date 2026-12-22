module BurlRecipe
  class Linter
    # burl's own steps that put text where a place is, and inside it. Each
    # has a second name for `with literal`.
    REPLACE_PLACE = "text.replace_place"
    REPLACE_TEXT  = "text.replace_text"

    # `Replace [[Plan]] with ...`: a note is no thing in a note, and what is
    # meant is its text (SPEC 4; note 2877). Nil for any other step.
    private def note_replaced(sig : Signature, token : Token) : String?
      return nil unless sig.origin.built_in? && sig.name.starts_with?(REPLACE_PLACE) && token.kind.link?
      "#{note_words(token)} is a note, not a thing in one. To replace its text, write Replace text of #{token.text} with."
    end

    # `Replace text of table ...`: what is inside a table is its rows.
    private def table_text(sig : Signature, slots : Array({Slot, Token}), line : Int32) : Nil
      return unless sig.origin.built_in? && sig.name.starts_with?(REPLACE_TEXT)
      written = Places.of(slots, "p")
      first = written.words || written.query || written.source || return
      return unless asked_kind(written).rows?
      add(line, first[1].start, (written.source || first)[1].stop,
        "A table holds rows, not text. Write Replace rows of table named \"...\" in a note, with the rows.")
    end
  end
end
