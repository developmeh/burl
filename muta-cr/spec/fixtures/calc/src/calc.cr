module Calc
  # Each mutable site below is a UNIQUE code substring, so the
  # exact-string / once-only transformer can find it unambiguously.

  def self.combine(a : Int32, b : Int32) : Int32
    a + b
  end

  def self.positive?(x : Int32) : Bool
    x > 0
  end

  def self.nth(items : Array(Int32), i : Int32) : Int32
    items[i]
  end

  def self.inc(x : Int32) : Int32
    x + 1
  end

  # Exercised by NO spec on purpose: its mutant SURVIVES because nothing
  # asserts it. `x + 1` also appears above, so this site is `x * 2`.
  def self.scale(x : Int32) : Int32
    x * 2
  end
end
