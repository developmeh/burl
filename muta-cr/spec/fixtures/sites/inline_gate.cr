# A darwin branch written inline, on one line with its `{% else %}`, is
# compiled only on darwin. mask.awk recognizes the gate only when each
# control is alone on its line, so it lists the darwin side's `<`.
def limit(a : Int32, b : Int32) : Bool
  {% if flag?(:darwin) %} a < b {% else %} a > b {% end %}
end
