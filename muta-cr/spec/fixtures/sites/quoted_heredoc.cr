# A heredoc whose terminator is quoted (`<<-'TEXT'`) is a literal like any
# other. mask.awk recognizes only an unquoted terminator, so it reads the
# body below as code and lists its `<`, `if` and `true` (the help texts
# under backend/src/burl/mcp/help).
def help : String
  <<-'TEXT'
    a < b if true
    TEXT
end

def after(a : Int32) : Bool
  a > 1
end
