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

      # `due` is the recipe as the due list read it. `list` is every note as
      # that list read them, when nothing but the list's own runs has written
      # since (`DueList`): then only the recipe and the verb notes are read
      # again, by id, and not the whole notebook.
      def initialize(notes : Notes, acceptance : Acceptance, due : Note, list : Array(Note)? = nil)
        all = list ? DueRead.again(notes, list, due.id) : notes.all
        # Every link in these texts keeps the answer it was compared with: the
        # note it found, or none, so a note made later under a missing name is
        # not taken for it. A link looked up only as the run goes, such as a
        # condition's [[{today}]] with its date filled in, is not in them.
        found = {} of {String, String?} => Int64?
        reading = true
        resolve = ->(ref : WikiLinks::Ref) do
          key = {ref.target, ref.id}
          if found.has_key?(key)
            found[key]
          else
            id = notes.resolve_ref(ref)
            found[key] = id if id || reading
            id
          end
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
        reading = false
      end

      # `list` with recipe `id` and every verb note as they are now.
      def self.again(notes : Notes, list : Array(Note), id : Int64) : Array(Note)
        list.compact_map do |note|
          next note unless note.id == id || (note.format == FORMAT && Recipe.verb_body?(note.body))
          notes.find(note.id)
        end
      end
    end
  end
end
