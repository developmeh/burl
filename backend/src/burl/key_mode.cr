module Burl
  # A private key file others can read is not used. One rule and one
  # sentence for every key burl reads from a file: an agent alias's, a
  # machine key with no passphrase, and serve's host key. The sentence is
  # the one the alias key's refusal has used since ID1-ALIAS, with `what`
  # naming the key.
  module KeyMode
    # The file's permission bits.
    def self.of(path : String) : Int32
      File.info(path).permissions.value.to_i & 0o777
    end

    # Whether a key file with these bits can be read by anyone but its owner.
    def self.wide?(mode : Int32) : Bool
      (mode & 0o077) != 0
    end

    # Whether the key file at `path` can be read by anyone but its owner; a
    # file that cannot be looked at is not called wide.
    def self.wide_file?(path : String) : Bool
      wide?(of(path))
    rescue File::Error
      false
    end

    def self.sentence(what : String, path : String, mode : Int32) : String
      "#{what} #{path} has mode 0#{mode.to_s(8)}; it needs 0600, so that no one else can read it"
    end
  end
end
