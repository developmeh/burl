module Fixture
  class Gamma
    def clamp(n : Int32, limit : Int32) : Int32
      return 0 if n < 0
      n = limit if n > limit
      return 0 if n < 0
      n
    end
  end
end
