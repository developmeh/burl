require "./guidance"

module Burl
  module CLI
    # `burl-backend guidance PATH sign-again [--list]` (plan 2610).
    #
    # Prints every note that holds guidance and what the run would do with
    # it, then waits for `yes` typed at the terminal itself, through the
    # reader `trust add` uses (`.trust_tty`), never stdin: a signature here
    # puts text in force on every machine that counts this key, so a script
    # or a session with no terminal signs nothing. `--list` stops after the
    # list: it asks nothing, reaches no key and writes no row.
    #
    # Every run of this binary writes as a person (`Attribution.person!`),
    # so the terminal is the only thing here that asks who is typing. It
    # does not stop a process that makes its own terminal.
    private def self.guidance_sign_again(path : String, list_only : Bool, stdout : IO, stderr : IO) : Nil
      with_guidance_db(path, list_only ? "show" : "sign-again") do |db|
        guidance = Guidance.new(db.db)
        entries = guidance.sign_again_list
        entries.each { |entry| sign_again_lines(entry).each { |line| stdout.puts line } }
        own = entries.count(&.kind.own?)
        stdout.puts "#{sign_again_count(own, "note")}, #{sign_again_count(own, "signature")}."
        next if list_only
        signed = own.zero? ? 0 : sign_again_run(db, guidance, entries, own, stdout, stderr)
        stdout.puts sign_again_total(signed, entries)
      end
    end

    # Asks, signs, and answers how many notes were signed.
    private def self.sign_again_run(db : Database, guidance : Guidance, entries : Array(Guidance::SignAgain::Entry),
                                    own : Int32, stdout : IO, stderr : IO) : Int32
      writer = Attribution.process || raise Guidance::SignAgain::Refused.new("only a person signs guidance again.")
      guidance.sign_again_blocker(writer).try { |why| raise Guidance::SignAgain::Refused.new(why) }
      stdout.flush
      answer = trust_tty.call("Type yes to sign: ") ||
               raise Guidance::SignAgain::Refused.new("sign-again needs a terminal to ask before it signs.")
      raise Guidance::SignAgain::Refused.new("nothing was signed.") unless answer.strip == "yes" # rule:signagainyes
      signed = 0
      stopped = guidance.sign_again!(entries, writer) do |entry, done|
        signed += 1 if done
        stdout.puts done ? "signed #{sign_again_title(entry)}" : "left #{sign_again_title(entry)}: it changed after it was listed"
      end
      save_written(db, stderr)
      return signed unless stopped
      stdout.puts "Signed #{signed} of #{own}. Run it again to sign the rest."
      raise Guidance::SignAgain::Refused.new(stopped)
    end

    private def self.sign_again_lines(entry : Guidance::SignAgain::Entry) : Array(String)
      why = case entry.kind
            in .own?        then "#{sign_again_signer(entry)}'s signature from before the update"
            in .other?      then "#{sign_again_signer(entry)}'s signature from before the update. Sign again on that machine."
            in .pressed?    then "accepted on this machine, with no signature"
            in .counted?    then "already signed since the update"
            in .unaccepted? then "not accepted on this machine"
            in .unreadable? then "its guidance is stored in a form this burl cannot read"
            end
      head = "#{entry.kind.own? ? "will sign " : "not signed"} #{sign_again_title(entry)}"
      head += ": #{sign_again_text(entry.first_line)}" unless entry.kind.unreadable?
      [head, "           #{why}"]
    end

    SIGN_AGAIN_TEXT_MAX = 80

    # Text from the file, as the list may print it. A title, a guidance
    # line and a signer's name can each have arrived from another copy,
    # and the list is what the person says yes to, so none of them may
    # move the cursor or draw over another line. Cut first, then control,
    # format (bidi overrides among them) and line or paragraph separator
    # characters become spaces: `Identity::Link.display_name`'s rule, with
    # this list's length.
    private def self.sign_again_text(text : String) : String
      text = text.scrub
      cut = text.size > SIGN_AGAIN_TEXT_MAX ? text[0, SIGN_AGAIN_TEXT_MAX - 3] + "..." : text
      cut.gsub(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/, " ").strip # rule:signagainclean
    end

    private def self.sign_again_title(entry : Guidance::SignAgain::Entry) : String
      "\"#{sign_again_text(entry.title).gsub(/[\\"]/) { |char| "\\#{char}" }}\"" # rule:signagainquote
    end

    private def self.sign_again_signer(entry : Guidance::SignAgain::Entry) : String
      Identity::Link.display_name(entry.signer || "")
    end

    private def self.sign_again_total(signed : Int32, entries : Array(Guidance::SignAgain::Entry)) : String
      other, pressed = entries.count(&.kind.other?), entries.count(&.kind.pressed?)
      line = "#{signed} signed. #{other} #{other == 1 ? "waits" : "wait"} for another signer."
      pressed.zero? ? line : "#{line} #{pressed} accepted on this machine only."
    end

    private def self.sign_again_count(n : Int32, word : String) : String
      "#{n} #{word}#{"s" unless n == 1}"
    end
  end
end
