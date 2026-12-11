def f(n : Int32) : Int32
  # original literal 2 (Int32); mutant swaps to 2.0 (Float64)
  (ENV["MUTA_ACTIVE"]? == "mX" ? (2.0) : (2))
end

puts f(1)
