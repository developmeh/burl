# A char literal inside `#{...}` is a literal. mask.awk reads the `'"'`
# below as code, so its `"` opens a string inside the interpolation, and
# the file reads as string until the next unpaired quote: the `<` and
# `if` of `later` are lost (notes.cr's search quoting, burl.burl plan 310
# Backlog).
def phrase(text : String) : String
  text.split.map { |word|
    stem = word.rstrip('*')
    quoted = %("#{(stem.empty? ? word : stem).gsub('"', %(""))}")
    stem.empty? || stem == word ? quoted : "#{quoted}*"
  }.join(' ')
end

def later(a : Int32, b : Int32) : Bool
  return false if a < b
  true
end
