module Burl
  class Guidance
    # Sign guidance again (plan 2610).
    module SignAgain
      enum Kind
        Own
        Other
        Pressed
        Counted
        Unaccepted
      end

      record Entry, note_id : Int64, stable_id : String, title : String, first_line : String,
        hash : String, kind : Kind, signer : String?

      class Refused < Exception
      end
    end

    def sign_again_list : Array(SignAgain::Entry)
      [] of SignAgain::Entry
    end

    def sign_again_blocker(writer : Attribution::Writer) : String?
      nil
    end

    def sign_again!(entries : Array(SignAgain::Entry), writer : Attribution::Writer, & : SignAgain::Entry, Bool ->) : String?
      nil
    end
  end
end
