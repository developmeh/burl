require "./guidance"

module Burl
  class Guidance
    # The lines of the text `#accept!` records for `note_id`: its stored
    # guidance text, which is what `#cascade` gives an agent. Nil when the
    # note has no stored text this build can read. A terminal prints these
    # before it asks (`CLI.guidance_accept`), not the note's lines, which
    # a file written without burl can make differ.
    def stored_lines(note_id : Int64) : Array(String)?
      object = object_for(note_id) || return nil
      lines_of(object.hash)
    end
  end
end
