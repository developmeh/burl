require "./terminal_text"

module Burl
  module Identity
    # A record's signature. A refusal to sign is said on stderr and raised
    # again, so the write that asked rolls back.
    def self.sign_or_say(signer : Signs, bytes : Bytes) : Bytes
      signer.sign(bytes)
    rescue ex : SignRefused
      TerminalText::ERROR.puts "burl: not saved: #{ex.message}"
      raise ex
    end
  end
end
