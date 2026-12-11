# A darwin branch and the else of a linux branch, each control alone on
# its line, are not code on Linux; both tools agree. The `{% if %}` lines
# are code: inverting one changes what Linux compiles. A control nested
# inside a dead branch is dead with it.
{% if flag?(:darwin) %}
  {% if flag?(:x86_64) %}
    DARWIN_X86 = 1
  {% end %}
  def gated(a : Int32) : Bool
    a < 1
  end
{% else %}
  def gated(a : Int32) : Bool
    a <= 1
  end
{% end %}

{% if flag?(:linux) %}
  LINUX_ONLY = 1
{% else %}
  LINUX_ONLY = 2
{% end %}

def after(a : Int32) : Bool
  a > 2
end
