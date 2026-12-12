# The body of a `macro` definition is compiled only where the macro is
# called, so muta-cr lists no site inside one. mask.awk reads the body as
# code and lists its `<` and its guard.
macro clamp_low(value, floor)
  return {{floor}} if {{value}} < {{floor}}
  {{value}}
end

def low(a : Int32, b : Int32) : Bool
  a > b
end
