# A branch the flags decide through `unless`, `!` or `&&` is decided the
# same way. mask.awk recognizes only `if flag?(:darwin)` and
# `if flag?(:linux)`, each alone on its line, so it lists both branches
# below, which a Linux build never compiles.
def pick(a : Int32, b : Int32) : Bool
  {% unless flag?(:linux) %}
    return a <= b
  {% end %}
  {% if flag?(:darwin) && !flag?(:linux) %}
    return a >= b
  {% end %}
  a == b
end
