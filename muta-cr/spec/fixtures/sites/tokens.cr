# The qualifying rules: each occurrence of a token on a line is its own
# site (`tok#k`); `->`, `<=>` and `<<` are not comparisons; `class X < Y`
# is inheritance; `def <` names an operator; `x.if?`-style names and
# symbols are not keywords.
class Box < Reference
  def <(other : Box) : Bool
    false
  end
end

def tokens(i : Int32, j : Int32, b : Array(Int32)) : Bool
  f = ->(x : Int32) { x > 1 }
  b << i if (i <=> j) == 0
  i < b.size || j < b.size || i < j
end

LIMIT = 10
