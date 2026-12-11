module Fixture
  class Beta
    def clamp(n : Int32, hi : Int32) : Int32
      return hi if n >= hi
      n
    end

    def any?(a : Bool, b : Bool) : Bool
      a || b
    end

    def differs?(a : String, b : String) : Bool
      a != b
    end

    def flag : Bool
      true
    end
  end
end
