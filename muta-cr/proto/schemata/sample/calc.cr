# Original, un-instrumented source. Three mutable sites:
#   site 1: the `+` in `a + b`          (mutant m1: + -> -)   dies by ASSERTION
#   site 2: the `>` in `x > 0`          (mutant m2: > -> >=)  dies by ASSERTION
#   site 3: the index in `items[i]`     (mutant m3: i -> i+1) dies by EXCEPTION
def combine(a : Int32, b : Int32) : Int32
  a + b
end

def positive?(x : Int32) : Bool
  x > 0
end

def nth(items : Array(Int32), i : Int32) : Int32
  items[i]
end

# Demo main, guarded so this file can also be `require`d by a spec
# without printing. Run the demo with MUTA_DEMO=1.
if ENV["MUTA_DEMO"]?
  puts combine(3, 4)        # baseline => 7
  puts positive?(0)         # baseline => false
  puts nth([10, 20, 30], 2) # baseline => 30 (last element)
end
