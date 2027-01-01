require "./guidance"
require "./guidance_writes"
require "./file_settings"
require "./ssh_agent"

module Burl
  module CLI
    # The six guidance verbs that write, `accept`, `unaccept`, `stop`,
    # `unstop`, `enable` and `disable` (plan 411 GUIDE-CLI; Paul, REVIEW
    # 2187 items 5 to 7; frame cli-c2-guidance-accept; plan 2542).
    #
    # Each says what it will do, then waits for its own name typed at the
    # terminal itself, through the reader `trust add` uses (`.trust_tty`),
    # never stdin, and then has this machine's key for the file sign a
    # statement of the act. The signature is checked and not kept: it
    # shows the key is held and unlocked, and the row each verb writes is
    # the one it wrote before. `accept` prints every line of the text it
    # is about to accept above the question, read from the stored text
    # (`Guidance#stored_lines`), since that is what the press records.
    #
    # The note's state is read before any of this, so a note with nothing
    # to accept says so whoever asks.
    class GuidanceRefused < Exception
    end

    GUIDANCE_DOING = {
      "accept" => "accepting", "unaccept" => "withdrawing", "stop" => "stopping",
      "unstop" => "unstopping", "enable" => "enabling", "disable" => "disabling",
    }

    # Where else a person can do `verb`, as the refusals name it.
    private def self.guidance_app_way(verb : String) : String?
      case verb
      when "accept"            then "accept in the app"
      when "enable", "disable" then "change it in Settings in the app"
      end
    end

    # This machine's root for the file. Every one of the six verbs needs
    # identity on (REVIEW 2187, item 7; Paul on note 2664 for `unaccept`,
    # `stop` and `unstop`: "Not allowed with identity off, the same as
    # accept"), so with it off this raises before anything is asked.
    private def self.guidance_root(db : Database, verb : String) : Identity::Root
      root = Attribution.home_root(db.db) # rule:guidecliidentity
      return root if root
      way = guidance_app_way(verb).try { |text| ", or #{text}" }
      raise GuidanceRefused.new("#{GUIDANCE_DOING[verb]} from here needs identity on. Turn it on in Settings > Identity#{way}.")
    end

    # Asks for `verb` at the terminal, and raises unless it was typed.
    private def self.guidance_word!(verb : String, prompt : String, stdout : IO) : Nil
      stdout.flush
      unless answer = trust_tty.call(prompt)
        way = guidance_app_way(verb).try { |text| " #{text[0].upcase}#{text[1..]} instead." }
        raise GuidanceRefused.new("#{GUIDANCE_DOING[verb]} from here needs a terminal to type into.#{way}")
      end
      return if answer.strip == verb # rule:guidecliword
      raise GuidanceRefused.new(verb == "accept" ? "nothing was accepted." : "nothing was changed.")
    end

    # Has `root`'s key sign a statement of the act and checks the
    # signature, and answers the words the result line ends with.
    private def self.guidance_prove!(db : Database, root : Identity::Root, verb : String, subject : String) : String
      statement = SshAgent::Writer.build do |w|
        w.string("burl-guidance-cli-v1")
        w.string(Identity::Link.notebook_of(db.db) || "")
        w.string(verb)
        w.string(subject)
      end
      signature = begin
        (Attribution.device_signer || Attribution.identity.not_nil!.signer(root)).sign(statement)
      rescue Identity::KeyNotInAgent
        raise GuidanceRefused.new("#{root.name}'s key is locked in ssh-agent. Run ssh-add, then retry.")
      rescue ex : Identity::SignRefused
        raise GuidanceRefused.new(ex.message.to_s)
      end
      unless Identity.verify?(root.public_key, statement, signature) # rule:guidecliverify
        raise GuidanceRefused.new("#{root.name}'s key gave a signature that does not check, so nothing was written.")
      end
      ", signed with #{root.name}'s key"
    end

    # Text from the file, as a terminal may print it: control, format
    # (bidi overrides among them) and line or paragraph separator
    # characters become spaces, `.sign_again_text`'s rule without its cut.
    private def self.guidance_clean(text : String) : String
      text.scrub.gsub(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/, " ").rstrip # rule:guidecliclean
    end

    private def self.guidance_print_lines(lines : Array(String), stdout : IO) : Nil
      lines.each do |line|
        text = guidance_clean(line)
        stdout.puts text.empty? ? "  |" : "  | #{text}"
      end
    end

    # ` (verified)` or ` (trusted)` when this machine trusts the key that
    # signed the text at that level in this file, as frame cli-c2 draws
    # it; nothing for an unsigned writer, one of your own machines or
    # agents, or a key with no standing.
    private def self.guidance_level(db : Database, root : Identity::Root, writer : GuidanceWrites::Writer) : String?
      return nil unless fingerprint = writer.fingerprint
      level = Identity::Trust.level_of(db.db, fingerprint, root.fingerprint)
      " (#{level})" if level.in?("verified", "trusted") # rule:guideclilevel
    end

    private def self.guidance_accept(db : Database, guidance : Guidance, note : Note, stdout : IO, stderr : IO) : Nil
      title = guidance_clean(note.title)
      if object = guidance.object_for(note.id)
        guidance_accept_text(db, guidance, note, object.hash, stdout, stderr)
        return
      end
      # Raises for a note this build cannot read; records nothing here,
      # since there is no stored text.
      guidance.accept!(note.id)
      if removed = guidance.removed(note.id)
        guidance_accept_removal(db, guidance, note, removed, stdout, stderr)
      elsif guidance.of(note.id).empty?
        stdout.puts "#{note.title.inspect} carries no guidance; nothing to accept"
      else
        raise GuidanceRefused.new("#{title}'s guidance is not in force and has no text to accept. Open it in burl and save it.")
      end
    end

    private def self.guidance_accept_text(db : Database, guidance : Guidance, note : Note, hash : String,
                                          stdout : IO, stderr : IO) : Nil
      title = guidance_clean(note.title)
      # A stored text whose lines cannot be read is not accepted: the press
      # would record text the terminal could not print.
      lines = guidance.stored_lines(note.id) || # rule:guidecliunreadable
              raise GuidanceRefused.new("#{title}'s guidance is stored in a form this burl cannot read. Nothing was accepted.")
      root = guidance_root(db, "accept")
      short = "#{hash[0, 8]}..."
      by = GuidanceWrites.writer(db.db, note.stable_id, hash).try do |w|
        " was last changed by #{guidance_clean(w.name)}#{guidance_level(db, root, w)}"
      end
      stdout.puts "#{title}'s guidance (#{short})#{by}."
      guidance_print_lines(lines, stdout)
      guidance_word!("accept", "Type accept to accept it on #{root.name}: ", stdout)
      suffix = guidance_prove!(db, root, "accept", "#{note.stable_id} #{hash}")
      # The text is read again on a new handle: the press records what the
      # note holds now, and that must be what was printed.
      unless Guidance.new(db.db).object_for(note.id).try(&.hash) == hash # rule:guideclisame
        raise GuidanceRefused.new("#{title}'s guidance changed while it was on screen, so nothing was accepted. Run it again.")
      end
      guidance.accept!(note.id)
      save_written(db, stderr)
      stdout.puts "accepted #{note.title.inspect}'s guidance (#{short})#{suffix}"
    end

    private def self.guidance_accept_removal(db : Database, guidance : Guidance, note : Note,
                                             removed : Guidance::Removed, stdout : IO, stderr : IO) : Nil
      root = guidance_root(db, "accept")
      by = removed.writer.try { |w| " by #{guidance_clean(w.name)}" }
      lines = removed.lines
      stdout.puts "#{guidance_clean(note.title)}'s guidance was removed#{by}.#{" It was:" if lines}"
      guidance_print_lines(lines, stdout) if lines
      guidance_word!("accept", "Type accept to accept the removal on #{root.name}: ", stdout)
      suffix = guidance_prove!(db, root, "accept", "#{note.stable_id} removed")
      raise GuidanceRefused.new("nothing was accepted.") unless guidance.accept_removal!(note.id)
      save_written(db, stderr)
      stdout.puts "accepted the removal of #{note.title.inspect}'s guidance#{suffix}"
    end

    # What `verb` says it will do, and its question.
    private def self.guidance_change_words(verb : String, title : String, machine : String) : {String, String}
      case verb
      when "unaccept"
        {"#{machine}'s acceptance of #{title}'s guidance will be withdrawn.", "Type unaccept to withdraw it on #{machine}: "}
      when "stop"
        {"The cascade will stop at #{title}: notes under it will inherit nothing above it.", "Type stop to stop it at #{title}: "}
      when "unstop"
        {"#{title} will no longer stop the cascade.", "Type unstop to lift the stop at #{title}: "}
      when "disable"
        {"This file's guidance will stay in the file and will not instruct an assistant.", "Type disable to turn it off: "}
      else
        {"This file's guidance will be able to instruct an assistant.", "Type enable to turn it on: "}
      end
    end

    # Does `verb` and answers its result line. `enable` and `disable` set
    # the file's `guidance_enable` pin through `FileSettings#set!`, so it
    # passes the allowlist, moves the merkle root and drains as any file
    # setting does (#525). They take a NOTE and do not use it, as before.
    private def self.guidance_change_write(db : Database, guidance : Guidance, note : Note, verb : String) : String
      case verb
      when "unaccept"
        guidance.unaccept!(note.id)
        "withdrew acceptance of #{note.title.inspect}'s guidance"
      when "stop"
        guidance.stop!(note.id)
        "the cascade now stops at #{note.title.inspect}: its subtree inherits nothing above it"
      when "unstop"
        guidance.unstop!(note.id)
        "#{note.title.inspect} no longer stops the cascade"
      else
        FileSettings.new(db.db, Merkle.new(db.db)).set!("guidance_enable", verb == "enable" ? "true" : "false")
        verb == "enable" ? "this file's guidance may instruct an agent" : "this file's guidance is present and will not instruct an agent"
      end
    end

    private def self.guidance_change(db : Database, guidance : Guidance, note : Note, verb : String,
                                     stdout : IO, stderr : IO) : Nil
      root = guidance_root(db, verb)
      first, prompt = guidance_change_words(verb, guidance_clean(note.title), root.name)
      stdout.puts first
      guidance_word!(verb, prompt, stdout)
      suffix = guidance_prove!(db, root, verb, note.stable_id)
      said = guidance_change_write(db, guidance, note, verb)
      save_written(db, stderr)
      stdout.puts "#{said}#{suffix}"
    end
  end
end
