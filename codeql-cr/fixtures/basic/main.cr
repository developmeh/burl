require "./greet"
require "./math"

puts greet("crystal")

def main(argv : Array(String)) : Int32
  puts add(1, 2)
  0
end

exit main(ARGV)
