# The control for PartUses.ql. Lines marked ROW must be rows; no other line
# may be one.
annotation Part
end

module Burl
  @[Part("identity")]
  class App
    @trust : String = "verified"

    def trust_word : String
      @trust
    end

    def reset_trust : Nil
      @trust = "none"
      @mode = 1 # ROW: identity writes the window's state
      redraw    # ROW: identity calls a window method
    end

    def trusted(&) : Nil
    end

    def shared_name : Nil
    end
  end

  @[Part("window")]
  class App
    @mode : Int32 = 0

    def redraw : Nil
      @mode += 1
    end

    def status : String
      @trust # ROW: window reads identity's state
    end

    def forget : Nil
      @trust = "" # ROW: window writes identity's state
    end

    def ask : String
      self.trust_word # ROW: window calls an identity method
    end

    def other(peer : Peer) : String
      peer.trust_word
    end

    def shapes : Nil
      trusted { redraw }      # ROW: window calls an identity method with a block
      [1].each { trust_word } # ROW: a call inside a block
      -> { trust_word }       # ROW: a call inside a proc literal
      ->trust_word            # ROW: a proc pointer
      ->self.trust_word       # ROW: a proc pointer on self
      run(&->trust_word)      # ROW: a proc pointer as a block
    end

    # A name both parts define belongs to each: no row.
    def shared_name : Nil
    end

    def use_shared : Nil
      shared_name
    end

    # A nested type's state is its own: no row.
    class Peer
      @trust : String = ""

      def trust_word : String
        @trust
      end
    end
  end
end
