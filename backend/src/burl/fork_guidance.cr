require "./attribution"
require "./file_settings"
require "./guidance"
require "./read_only"

module Burl
  module Fork
    # What a served route asks for: a phone's sync must not stop because a
    # change to home's guidance waits (note 2912; Paul, 2026-12-22).
    SERVED_CHOICES = Choices.new(last_accepted: true)

    # The one line of guidance a copy holds when home could not say which
    # text was last in force. It is guidance, and not a mark beside the
    # note, so that every burl reads the copy as not complete, one that
    # knows nothing of this included: nobody has accepted the line.
    def self.withheld_line(home : String) : String
      "Guidance from #{home} was not sent with this copy, because no accepted version of it was found there. " \
      "Accept it in burl on #{home}, then sync again."
    end

    # The guidance a fork of `note_id` carries on its top note, as one text,
    # and how it stands to home's. The fork and `/fresh`'s digest
    # (`Fresh.of_home`) both read it here, so they cannot differ.
    #
    # Without `last_accepted`, a blocked cascade is refused rather than
    # carried in part (Paul, F1 review item 2, "Refuse, with a line"): the
    # levels missing from it are where prohibitions live, so a part is
    # different guidance, not less of it (`Guidance::Cascade`). A person
    # making a fork can settle it or untick the box; a phone can do neither.
    def self.given_guidance(home : Database, note_id : Int64, choices : Choices) : Guidance::Settled
      return Guidance::Settled.new(nil, Guidance::Carried::Current, true) unless choices.guidance
      guidance = Guidance.new(home.db)
      if choices.last_accepted
        given = guidance.settled(note_id)
        return given unless given.carried.withheld?
        return given.copy_with(text: withheld_line(Attribution.host)) # rule:withheldline
      end
      cascade = guidance.cascade(note_id)
      if blocked = cascade.blocked
        raise Error.new("home's guidance for this note cannot be carried: #{blocked.reason}. " \
                        "Untick the guidance box, or settle it at home first")
      end
      Guidance::Settled.new(cascade.text, Guidance::Carried::Current, guidance.guidance_enabled?)
    end

    # The forked note's guidance in the fork is `given`'s text, under fresh
    # line ids, and the `guidance_from_home` pin names the note so
    # `ReadOnly.check!` refuses edits to it. Only this note (Paul, F1 review
    # item 1, "Top note only"): carried notes keep their own guidance,
    # editable in the fork. Home's switch comes too when it is off, or the
    # copy would put in force what home had turned off.
    private def self.write_from_home(fork : Database, note_id : Int64, stable_id : String,
                                     given : Guidance::Settled) : Nil
      WriteTransaction.open(fork.db) do |conn|
        settings = FileSettings.new(fork.db, Merkle.new(conn))
        settings.set!("guidance_enable", "false", on: conn) unless given.enabled # rule:switchcarried
        text = given.text || next
        previous = nil.as(String?)
        text.split('\n').each do |line|
          ordinal = SortKey.key_between(previous, nil, DeviceId.current)
          previous = ordinal
          Guidance.insert_plain!(conn, note_id, ordinal, line, UUID.random.hexstring)
        end
        settings.set!("guidance_from_home", stable_id, on: conn)
      end
    end
  end
end
