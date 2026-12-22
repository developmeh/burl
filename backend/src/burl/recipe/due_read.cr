module Burl
  module Recipe
    # A due recipe as it is when it runs: its note and every verb note, from
    # one read of the notebook. What was accepted is compared with these
    # texts, and the run is planned from them, so the text that is checked is
    # the text that runs, whatever is written meanwhile.
    class DueRead
      # The recipe's note now, or as the due list had it when it is gone.
      getter note : Note

      # The hash of the recipe's text, which the run's record carries.
      getter hash : String

      # The verb notes of the same read.
      getter vocabulary : Vocabulary

      # What this machine had accepted when this was read: the recipe's hash,
      # and each verb note's it reaches. With `held` nil, the texts read are
      # these.
      getter accepted : {String, Hash(String, String)?}?

      # Why the recipe is not to run, in the words a todo.txt line's mark
      # uses (`TodoLint`), or nil when it may.
      getter held : String?

      # `due` is the recipe as the due list read it.
      def initialize(notes : Notes, acceptance : Acceptance, due : Note)
        all = notes.all
        # A link that has found its note keeps it, so the note that was
        # compared is the one the steps write to. One that finds none is
        # looked for again: an earlier step may make it.
        found = {} of {String, String?} => Int64
        resolve = ->(ref : WikiLinks::Ref) do
          key = {ref.target, ref.id}
          found[key]? || notes.resolve_ref(ref).tap { |id| found[key] = id if id }
        end
        @vocabulary = Vocabulary.of(notes, all: all, resolve: resolve)
        by_id = all.to_h { |note| {note.id, note} }
        now = by_id[due.id]?
        @note = now || due
        @hash = acceptance.hash_of(@note.body, resolve)
        @accepted = acceptance.stored(@note)
        @held = if now.nil?
                  "#{due.title} is gone"
                elsif now.read_only?
                  "#{now.title} is #{now.read_only_word}"
                elsif now.format != FORMAT || !acceptance.accepted_as_read?(now, @hash, @vocabulary, by_id)
                  "#{now.title} is not accepted on this machine"
                end
      end
    end
  end
end
