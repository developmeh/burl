# A `{{ ... }}` over several lines, where what follows it on its last line
# belongs to the same expression: a call's dot, an operator, a comma. Its
# value stands in one place, so the lines after its first hold no name of
# their own.
NAMES = %w[a b]

def counts(n : Int32) : Array(Int32 | Bool)
  [
    n.clamp(0, {{ NAMES
                    .size }}.abs),
    {{ NAMES
         .size }} + n,
    {{ (NAMES + %w[c])
         .map(&.size)
         .size }} > n,
    {{ NAMES
         .size }},
  ]
end

TOTAL = Math.max({{ NAMES.size }} + 1 +
                 {{ (NAMES + %w[c])
                      .size }}, 3)

def under(n : Int32) : Bool
  n < {{ NAMES
           .size }}
end
