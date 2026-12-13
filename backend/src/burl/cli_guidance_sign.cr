require "./guidance"

module Burl
  module CLI
    # `guidance` takes PATH NOTE VERB, or PATH sign-again [--list].
    private def self.guidance_args?(rest : Array(String)) : Bool
      rest.size == 3 || (rest.size == 2 && rest[1] == "sign-again")
    end

    private def self.guidance_dispatch(rest : Array(String), stdout : IO, stderr : IO) : Nil
      return guidance_verb(rest[0], rest[1], rest[2], stdout, stderr) unless rest[1] == "sign-again"
      raise BadArgument.new("guidance PATH sign-again takes --list or nothing") unless rest.size == 2 || rest[2] == "--list"
      guidance_sign_again(rest[0], rest.size == 3, stdout)
    end

    # `burl-backend guidance PATH sign-again [--list]` (plan 2610).
    private def self.guidance_sign_again(path : String, list_only : Bool, stdout : IO) : Nil
    end
  end
end
