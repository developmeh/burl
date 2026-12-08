module PlantUML::Description
  # `java.util.Random`, as far as a cloud uses it (12 S50): its 48-bit
  # linear congruential generator and `nextDouble`. `USymbolCloud` draws
  # its bubbles from one seeded with `(long) width + 7919L * (long)
  # height`, so the same outline needs the same stream, value for value.
  # The constants and the two methods are the JDK's own (`Random.java`,
  # unchanged through JDK 21).
  class JavaRandom
    MULTIPLIER = 0x5DEECE66D_u64
    ADDEND     =         0xB_u64
    MASK       = (1_u64 << 48) - 1
    # `DOUBLE_UNIT`, 2 to the -53.
    DOUBLE_UNIT = 1.0 / (1_u64 << 53)

    @seed : UInt64

    # `new Random(seed)`: the seed is scrambled with the multiplier and
    # kept to 48 bits, so seeds 2**48 apart give the same stream.
    def initialize(seed : Int64)
      @seed = (seed.to_u64! ^ MULTIPLIER) & MASK
    end

    # `next(bits)`: one step, then the top `bits` of the 48, as Java's
    # `(int)` cast reads them (signed when `bits` is 32).
    def next_bits(bits : Int32) : Int32
      @seed = (@seed &* MULTIPLIER &+ ADDEND) & MASK
      (@seed >> (48 - bits)).to_u32!.to_i32!
    end

    # `nextInt()`.
    def next_int : Int32
      next_bits(32)
    end

    # `nextDouble()`: 26 bits then 27, as one 53-bit fraction.
    def next_double : Float64
      ((next_bits(26).to_i64 << 27) + next_bits(27)) * DOUBLE_UNIT
    end
  end
end
