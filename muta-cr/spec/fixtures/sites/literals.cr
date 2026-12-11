# Literals both tools read the same way: no site inside a string, a char,
# a percent literal, a regex, a heredoc body or a comment, and every site
# in the code around them.
def literals(a : Int32, b : Int32, s : String) : Bool
  x = "a < b if \"c > d\"" if a < b
  c = '\'' == s[0] && '\\' != s[1]
  d = '<' == s[0]
  y = %(a < b #{a > b}) || a <= b
  z = s =~ /a<b|c>d/ && a >= b
  w = s.split(%r{<}) == [s] # a < b in a comment
  t = <<-TEXT
    a < b
    TEXT
  u = "line one < two
       line two > three" != t
  a / 2 < b || x == y
end
