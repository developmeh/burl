module RaylibCompose
  # A bounded memo that evicts by generation, not all at once (plan 1509).
  #
  # Two hashes: this generation and the last. A lookup that finds a key in
  # the last generation moves it into this one; when this generation
  # fills, it becomes the last and a new, empty one starts, so the old
  # last is dropped. What is in use survives a fill (it is promoted the
  # next time it is asked for), and what has not been asked for in two
  # generations is gone. Bounded at twice `generation_size`.
  #
  # This replaced `MeasureCache`'s wholesale clear. With one hash cleared
  # when it reached 16,384 entries, a notebook whose measured strings
  # numbered more than that emptied the cache over and over, and every
  # visible string was measured again glyph by glyph: typing into note
  # 281 ran 144-216 ms a frame, and 43-50 ms with the bound alone raised
  # (2026-11-18). A wholesale clear has the right bound and the wrong
  # victim: it throws away the strings drawn every frame along with the
  # one-off ones.
  class GenerationalCache(K, V)
    getter hits : Int64 = 0_i64
    getter misses : Int64 = 0_i64
    # How many times a generation has filled and been retired.
    getter turns : Int64 = 0_i64

    def initialize(@generation_size : Int32)
      raise ArgumentError.new("generation_size must be positive") unless @generation_size > 0
      @current = Hash(K, V).new
      @previous = Hash(K, V).new
    end

    # The value for `key`, computed by the block only when neither
    # generation has it.
    def fetch(key : K, & : -> V) : V
      if value = @current[key]?
        @hits += 1
        return value
      end
      if @previous.has_key?(key)
        @hits += 1
        value = @previous[key]
        store(key, value)
        return value
      end
      @misses += 1
      value = yield
      store(key, value)
      value
    end

    # Both generations dropped: for a change that makes every value wrong
    # (a different font), not for growth.
    def clear : Nil
      @current.clear
      @previous.clear
    end

    def size : Int32
      @current.size + @previous.size
    end

    private def store(key : K, value : V) : Nil
      if @current.size >= @generation_size
        @previous = @current
        @current = Hash(K, V).new
        @turns += 1
      end
      @current[key] = value
    end
  end
end
