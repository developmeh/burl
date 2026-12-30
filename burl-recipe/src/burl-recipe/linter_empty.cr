module BurlRecipe
  class Linter
    # An empty text written where a step needs something, which the run
    # would stop at: marked while typing (note 3194). A column's name is not
    # one, since a table may have a column with a blank header.
    private def empty_problems(sig : Signature, slots : Array({Slot, Token}), line : Int32) : Nil
      slots.each do |slot, token|
        next unless token.kind.quoted? && token.closed && token.text.blank?
        takes = needs(sig, slot, token.text) ||
                @vocabulary.handed(sig, slot.name).each.compact_map { |to| needs(to.signature, to.slot, token.text) }.first?
        next unless takes.is_a?(String)
        add(line, token.start, token.stop, "#{sig.label} takes #{takes} here; \"#{token.text}\" is empty.")
      end
    end

    # What burl's step `sig` takes in `slot`, when it stops at `text`, which
    # is blank.
    private def needs(sig : Signature, slot : Slot, text : String) : String?
      part = slot.part
      if sig.name.starts_with?("tasks.move_")
        return nil unless part && part.role.words? && text.empty?
        return sig.name.starts_with?("tasks.move_before") ? "a task's words" : "a heading's words"
      end
      case {sig.name, slot.name}
      when {"task.set_priority", "v"}                                           then "a letter from A to Z"
      when {"task.set_status", "v"}                                             then %("done" or "open")
      when {"note.retitle", "title"}                                            then "a title"
      when {"note.from_template", "title"}, {"note.from_template_one", "title"} then "a title"
      when {"attachment.rename", "name"}                                        then "a name"
      when {"table.add", "name"}                                                then "a table's name"
      when {"table.add", "c"}                                                   then "a column's name"
      else
        "a title" if sig.name.starts_with?("note.make_") && slot.name == "title"
      end
    end
  end
end
