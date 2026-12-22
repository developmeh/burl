module BurlRecipe
  class Run
    # The lines a step will add to a note that line `made_on` makes: the text
    # is known before the note is (REVIEW 2859, frame textblock-04). `title`
    # is the new note's, or nil when that line is not known yet either.
    record Adds, added : Array(String), title : String?, made_on : Int32

    # What an earlier step of this compile makes, by the name it binds: the
    # note's title, and its format when the step's words say it.
    record Maker, title : String?, format : String?

    # `Add text` to the end of a note, in each of its wordings.
    ADD_TO_NOTE = "text.add_note"

    # The formats `Add text` writes into.
    TEXT_FORMATS = {"markdown", "todotxt", "plain", "code"}

    @makers = {} of String => Maker

    private def maker(step : Step, node : Plan::Node) : Maker
      made = node.is_a?(Plan::Write) ? node.changes.find(&.field.== "created") : nil
      Maker.new(made.try(&.before).try(&.split(" > ").last), step.signature.name.lchop?("note.make_"))
    end

    # What `step`, which waits on `name`, will add to the note `name` holds.
    # Nil for any other step, and when its text waits on a line too.
    private def adds(step : Step, name : String, waiting : Hash(String, Int32)) : Adds?
      return nil unless step.signature.origin.built_in? && step.signature.name.starts_with?(ADD_TO_NOTE)
      maker = @makers[name]? || return nil
      return nil if maker.format.try { |format| !TEXT_FORMATS.includes?(format) }
      note = step.slots.find { |slot, token| slot.note? && token.text == name }
      text = step.slots.find { |slot, _| !slot.note? }
      return nil unless note && text
      return nil if words_read(*text).any? { |word| waits?(word, waiting) }
      fence = maker.format == "code" ? nil : text[1].block.try { |block| block.written if block.fence }
      written = fence || slot_value(*text).as?(String) || return nil
      written.empty? ? nil : Adds.new(written.split('\n'), maker.title, waiting[name])
    rescue Refused | PathMissing
      nil
    end

    private def waits?(word : String, waiting : Hash(String, Int32)) : Bool
      [word, Fields.ref(word).try(&.name)].any? { |name| !name.nil? && waiting.has_key?(name) && !@bindings.has_key?(name) }
    end
  end
end
