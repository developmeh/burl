module Fixture
  class Alpha
    MAX_ROWS = 40

    def keep?(n : Int32) : Bool
      return false if n < 0
      return true unless n > MAX_ROWS
      false
    end

    def both(a : Bool, b : Bool) : Bool
      a && b
    end

    def same?(a : Int32, b : Int32) : Bool
      a == b
    end
  end
end
