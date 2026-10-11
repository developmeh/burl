module PlantUML
  module Txt
    class Classic
      # `/ note ...`: `SequenceDiagram.addNote` with `tryMerge` folds a note
      # into the note event just before it (a `Note` becomes `Notes`, a
      # `Notes` grows), and `prepareNotes` lays the lot out as one
      # `NotesBoxes`: every note on the same row, as tall as the tallest.
      class NotesEv
        getter notes : Array(NoteEv)
        property y = 0.0

        def initialize(@notes)
        end
      end

      private def merge_note(last : NoteEv | NotesEv, ne : NoteEv) : Nil
        if last.is_a?(NotesEv)
          last.notes << ne
        else
          @events[-1] = NotesEv.new([last, ne])
        end
      end

      # `prepareNotes` and `NotesBoxes.ensureConstraints`: unlike a note on
      # its own row, which sets none, each note asks half its width before
      # its first participant and after its last, as written, and half of
      # its width and a later note's between its last and that note's
      # first, unless they are the same column.
      private def layout_notes(e : NotesEv) : Nil
        e.notes.each { |n| n.y = @free_y.to_f }
        @free_y += e.notes.max_of(&.height)
        written = e.notes.map { |n| n.written || raise NotDrawn.new("a note across, merged with the note before it") }
        e.notes.each_with_index do |n, i|
          w = note_width(n)
          p1, p2 = written[i]
          constrain(slot(p1) - 1, slot(p1), w / 2)
          constrain(slot(p2), slot(p2) + 1, w / 2)
          e.notes.each_with_index do |n2, j|
            next unless j > i
            q1 = written[j][0]
            constrain(slot(p2), slot(q1), (w + note_width(n2)) / 2) unless p2 == q1
          end
        end
      end

      # `NotesBoxes.getStartingX` and `getPreferredWidth`: from the
      # leftmost note's left to the rightmost one's right.
      private def notes_reach(e : NotesEv) : {Float64, Float64}
        lo = e.notes.min_of { |n| start_x(n) }
        hi = e.notes.max_of { |n| start_x(n) + note_width(n) }
        {lo, hi - lo}
      end
    end
  end
end
