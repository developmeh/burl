module Burl
  module UI
    # The line under a person's two levels (plan 2542, WORDS): what Allow,
    # or Add in Add a person's key, records at the level chosen. Verified
    # records that the key is theirs; only Trusted says you trust them.
    module TrustWords
      # `allow` for the two pairing cards (P2, P4), whose line starts
      # "Allow records"; false for T2, whose line starts "Records" and says
      # the record travels with every copy.
      def self.record_line(level : String, signer : String, name : String, file : String, *, allow : Bool) : String
        what = level == "trusted" ? "that you trust #{name}" : "that this key is #{name}'s"
        line = "#{allow ? "Allow records" : "Records"}, signed with #{signer}'s key, #{what} in #{file}."
        allow ? line : "#{line} It travels with every copy."
      end

      # Both sides allowed. Said at every level: this side does not know
      # which level the other side chose.
      def self.both_allowed(name : String) : String
        "You and #{name} both allowed."
      end
    end
  end
end
