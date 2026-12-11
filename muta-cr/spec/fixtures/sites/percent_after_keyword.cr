# A percent literal after a keyword is a literal. mask.awk reads the `%`
# after `return` as modulo, because the word before it ends a value, so
# the `<` inside `%w(...)` reads as a comparison.
def words(full : Bool) : Array(String)
  return %w(a<b c) if full
  [] of String
end
