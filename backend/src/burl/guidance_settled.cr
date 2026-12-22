require "./guidance"

module Burl
  class Guidance
    # How the guidance a copy carries stands to what home holds now.
    enum Carried
      # Every level's text is the one in force.
      Current
      # A change waits on some level, whose text last in force is carried.
      LastAccepted
      # Some level has no text that is known to have been in force.
      Withheld
    end

    # What governs a note, as far as this machine ever put it in force:
    # `text` as `Cascade#text` gives it, nil when nothing governs the note
    # or it is withheld. `enabled` is the file's switch, which is kept
    # beside the text because turning it off takes nothing away.
    record Settled, text : String?, carried : Carried, enabled : Bool do
      # The one phrase a log line says.
      def words : String
        case
        when carried.withheld?      then "withheld"
        when !enabled               then "off"
        when carried.last_accepted? then "last accepted"
        else                             "current"
        end
      end
    end

    # `#cascade`, for a copy that must be made whether or not a change waits
    # here (note 2912; Paul, 2026-12-22: "this shouldn't block sync"). A
    # level whose text waits gives the text last in force. One level with
    # none withholds all of it: the levels left would be different guidance,
    # not less (`Cascade`).
    def settled(note_id : Int64) : Settled
      enabled = guidance_enabled?
      carried = Carried::Current
      texts = [] of String
      line, _ = span(Notes.new(@db).ancestors(note_id))
      line.each do |note|
        object = object_for(note.id)
        if object.nil?
          next if of(note.id).empty? && !removal_waiting?(note.stable_id)
        elsif accepted?(note.stable_id, object.hash) || signed_in_force(note.stable_id, object.hash)
          texts << accepted_text(object)
          next
        end
        last = GuidanceWrites.last_in_force(@db, note.stable_id, press(note.stable_id))
        lines = last.try { |hash| lines_of(hash) }
        return Settled.new(nil, Carried::Withheld, enabled) unless lines # rule:settledwithheld
        carried = Carried::LastAccepted
        texts << lines.join("\n")
      end
      texts.reject!(&.empty?)
      Settled.new(texts.empty? ? nil : texts.join("\n\n"), carried, enabled)
    end
  end
end
