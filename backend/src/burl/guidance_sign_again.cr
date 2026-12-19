module Burl
  class Guidance
    # Sign guidance again (plan 2610; Paul, REVIEW 2592 item 2 and REVIEW
    # 2609).
    #
    # A note whose signed rows are all from before format v45 has no count,
    # and reads as it did before v45: any text one of those rows names is
    # in force (`GuidanceWrites.in_force`). One run on a machine that holds
    # the key gives each such note a counted row for the text it holds now,
    # so from then on only that text, or a later signed one, is in force.
    #
    # It signs only where this machine's own key already signed the text
    # the note holds ("A only: notes whose old signature is this key's
    # own"). A signature puts the text in force on every machine that
    # counts the key, so it never vouches for text another key signed, or
    # text only a press on this machine accepted.
    #
    # The row is one a save makes (`GuidanceWrites.record!`). No line
    # changes, so no note's hash moves.
    module SignAgain
      # What a note that holds guidance is to a run.
      enum Kind
        Own        # in force by this key's signature from before the count: signed
        Other      # in force by another key's signature from before the count
        Pressed    # in force by this machine's press alone
        Counted    # already has a counted signature
        Unaccepted # not in force on this machine
        Unreadable # holds a stored text whose lines this build cannot read: never signed
      end

      # One note that holds guidance: its text's hash when it was listed,
      # and for `Own` and `Other` the signer as the bar names it.
      record Entry, note_id : Int64, stable_id : String, title : String, first_line : String,
        hash : String, kind : Kind, signer : String?

      # Why a run signed nothing, as a sentence for the person.
      class Refused < Exception
      end
    end

    # Every note that holds guidance, by id, with what a run would do.
    # Reads only.
    def sign_again_list : Array(SignAgain::Entry)
      rows = @db.query_all(<<-SQL, as: {Int64, String, String})
        SELECT n.id, n.stable_id, n.title FROM notes n
         WHERE EXISTS (SELECT 1 FROM guidance_blocks g WHERE g.note_id = n.id)
         ORDER BY n.id
        SQL
      rows.compact_map { |(id, stable_id, title)| sign_again_entry(id, stable_id, title) }
    end

    # `protected`: `#sign_again_one!` asks it of a handle on the write
    # window's own connection.
    protected def sign_again_entry(id : Int64, stable_id : String, title : String) : SignAgain::Entry?
      hash = object_for(id).try(&.hash) || return nil
      # A text this build cannot read is listed and never signed: a
      # signature would put in force what the list could not show.
      lines = stored_lines(id) || # rule:signagainunreadable
              return SignAgain::Entry.new(id, stable_id, title, "", hash, SignAgain::Kind::Unreadable, nil)
      kind, signer = sign_again_kind(stable_id, hash)
      SignAgain::Entry.new(id, stable_id, title, lines.first? || "", hash, kind, signer)
    end

    private def sign_again_kind(stable_id : String, hash : String) : {SignAgain::Kind, String?}
      return {SignAgain::Kind::Counted, nil} if GuidanceWrites.top_counter(@db, stable_id) > 0 # rule:signagaincounted
      if signed = signed_in_force(stable_id, hash)
        return {signed.how == "yours" ? SignAgain::Kind::Own : SignAgain::Kind::Other, signed.name} # rule:signagainown
      end
      {accepted?(stable_id, hash) ? SignAgain::Kind::Pressed : SignAgain::Kind::Unaccepted, nil}
    end

    # Why `writer` cannot sign guidance again in this file, or nil when it
    # can: only a person's write is signed, with the key this machine uses
    # for the file, and the file must have the notebook id a counted
    # signature names.
    def sign_again_blocker(writer : Attribution::Writer) : String?
      return "only a person signs guidance again." unless Attribution::SIGNED_CLIENTS.includes?(writer.client)
      home = Attribution.home_root(@db)
      root = Attribution.device_signer.try(&.root) || home
      return "identity is off for this file. Turn it on in Settings > Identity first." unless root && home
      return "this machine's key for this file is not the one that would sign." unless root.fingerprint == home.fingerprint
      return "this file has no notebook id, so nothing in it can be signed." unless Identity::Link.notebook_of(@db)
      nil
    end

    # Signs each `Own` entry of `entries` (from `#sign_again_list`) as
    # `writer`, one write window per note, and yields each with whether it
    # was signed. A note whose text or class changed since it was listed is
    # yielded unsigned.
    #
    # Answers nil when it reached the end, or the refusal's words when a
    # signature was refused: that note wrote nothing, the ones before it
    # are signed, and a later run takes the rest, since a signed note is
    # `Counted` from then on. Raises `SignAgain::Refused` when `writer`
    # cannot sign at all.
    def sign_again!(entries : Array(SignAgain::Entry), writer : Attribution::Writer,
                    & : SignAgain::Entry, Bool ->) : String?
      sign_again_blocker(writer).try { |why| raise SignAgain::Refused.new(why) }
      entries.each do |entry|
        next unless entry.kind.own?
        yield entry, sign_again_one!(entry, writer)
      end
      nil
    rescue ex : Identity::SignRefused
      ex.message || "the signature was not given."
    end

    # The note is read again on the window's own connection, so the check
    # and the row are one window: nothing can change the text between
    # them.
    private def sign_again_one!(entry : SignAgain::Entry, writer : Attribution::Writer) : Bool
      WriteTransaction.open(@db) do |conn|
        now = Guidance.new(conn, @device_id, writer: nil).sign_again_entry(entry.note_id, entry.stable_id, entry.title)
        next false unless now && now.hash == entry.hash && now.kind.own? # rule:signagainsame
        GuidanceWrites.record!(conn, writer, entry.stable_id, entry.hash)
        true
      end
    end
  end
end
