module BurlRecipe
  class Linter
    # What `taking` takes that the list has not got: a field of another
    # kind of value, a query of something that is no note, a thing that
    # does not fit in a cell, and `or blank` where no row is ever left out.
    private def taking_problems(sig : Signature, slots : Array({Slot, Token}), line : Int32) : Nil
      return unless sig.origin.built_in? && sig.name == RowsFrom::NAME
      list = slots.find { |slot, _| slot.part.nil? } || return
      kind = list[0].kind
      item = kind.set? ? kind.pair || kind : kind
      slots.each do |slot, token|
        part = slot.part || next
        problem = if part.blank && (why = RowsFrom.never_blank(part.role))
                    why
                  elsif part.role.field?
                    Fields.problem(Fields::Ref.new(list[1].text, token.text.lchop('.')), item)
                  elsif !item.note?
                    "A query looks in a note, and #{list[1].text} holds #{Linter.a(kind)}. Take a field, as .text."
                  elsif !part.role.count? && (parts = Query.read(query_text(token)).as?(Array(Query::Part)))
                    RowsFrom.problem(Query.kind(parts))
                  end
        add(line, token.start, token.stop, problem) if problem
      end
    end
  end
end
