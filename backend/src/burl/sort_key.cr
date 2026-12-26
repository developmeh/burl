require "digest/sha256"

module Burl
  # The fractional index behind `notes.sort_key` (ADR-0016 part 4, ticket
  # #44) — the thing that replaced `(before + after) / 2` over a REAL.
  #
  # A key is an ASCII string, and sibling order is **plain
  # `ORDER BY sort_key`** under SQLite's default BINARY collation. That is
  # the whole requirement, and it is why nothing here defines a comparison
  # function: SQL's byte order and Crystal's `String#<=>` (a `memcmp` over
  # the UTF-8 bytes) already agree on ASCII, so a key sorted in a query and
  # a key sorted in `html_export.cr`'s `sort_by!` can never disagree.
  #
  # ## The shape of a key
  #
  #     <position digits><device suffix>
  #     V              1a4kQz
  #
  # `position` is base-62 over `DIGITS` — ASCII-ordered `0-9A-Za-z`, so
  # digit rank and byte order are the same thing. `suffix` is a fixed six
  # characters derived from the device id, over the same alphabet **minus
  # `0`**.
  #
  # There is no separator, and there does not need to be: nothing ever
  # parses a key back apart. A key is opaque, compared whole.
  #
  # ## Why it converges without anyone resolving anything
  #
  # `#between` is a pure function of its two neighbours, so two devices
  # inserting into the same slot while offline compute the *same* position
  # and then append *different* suffixes. The two keys are therefore
  # distinct, both lie strictly inside the slot, and their relative order
  # is decided by comparing two fixed-length suffixes — the same answer on
  # both machines, with no exchange and nothing to resolve. That is the
  # entire mechanism ticket #44 asks for.
  #
  # ## Why it never needs a renumber pass
  #
  # The strings are dense where floats were not. `#between` always returns
  # a string strictly between its arguments, at any depth, because it can
  # always spend one more character; the REAL it replaced ran out of
  # mantissa after about fifty midpoint inserts into one slot. There is
  # therefore no renumber pass to schedule, to get wrong, or to have to
  # coordinate between two devices.
  #
  # ## The one invariant, and why it is structural
  #
  # **No key ends in `0`.** Density fails at exactly one shape: nothing
  # sorts strictly between `V` and `V0`, because any string that starts
  # with `V` and is greater than `V` must continue with a digit, and every
  # digit is `>= 0`. Forbidding a trailing `0` removes that shape from the
  # space entirely.
  #
  # It is held by construction rather than by discipline: every key this
  # module returns ends in a device suffix, and the suffix alphabet does
  # not contain `0`. A hand-written key could still break it, which is why
  # schema.sql says this module is the only thing allowed to write the
  # column — and why `#before` raises `Error` rather than looping or
  # returning something out of order if it is ever handed one.
  module SortKey
    class Error < Exception
    end

    # Base 62 in ASCII order: '0'(0x30)..'9', 'A'(0x41)..'Z', 'a'(0x61)..
    # 'z'. The gaps between the three runs do not matter — only that the
    # sequence is ascending, so a digit's index and its byte compare the
    # same way.
    DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"

    MIN_DIGIT = DIGITS[0]
    MAX_DIGIT = DIGITS[-1]

    # The opening key, and the digit `#between` reaches for when it has
    # room to spare: the middle of the alphabet, so the first inserts in
    # either direction stay one character long.
    MID_DIGIT = DIGITS[DIGITS.size // 2]

    # The suffix alphabet: every digit except `0`. Excluding it is what
    # makes "no key ends in `0`" true of every key this module produces,
    # since every key ends in a suffix.
    SUFFIX_DIGITS = DIGITS[1..]

    # Six characters of base 61 is 5.15e10 distinct suffixes for a 32-bit
    # hash's 4.29e9 values, so the encoding is lossless and two devices
    # collide only if their ids collide in the low 32 bits of SHA-256.
    #
    # Fixed width is load-bearing twice over. It makes suffix comparison a
    # plain comparison — no suffix is a prefix of another, so two devices
    # always order the same way — and it keeps a key's length predictable,
    # which is what stops `demo_seed.cr`'s fixture (and therefore the
    # golden renders' file-size readout) moving when a device id changes.
    SUFFIX_SIZE = 6

    # Digit -> rank, as a flat ASCII table: `#between` asks this once per
    # character of a common prefix, which is the hot path of every insert.
    RANKS = begin
      table = Array(Int32).new(128, -1)
      DIGITS.each_char_with_index { |c, i| table[c.ord] = i }
      table
    end

    @@suffixes = {} of String => String

    # The six-character suffix for a device id.
    #
    # Hashed rather than truncated, so a `BURL_DEVICE_ID` of `device-a`
    # works exactly as well as a 32-hex UUID — the override exists for
    # testability (`Burl::DeviceId`) and a scheme that only accepted hex
    # would have made it a lie.
    def self.suffix_for(device : String) : String
      @@suffixes[device] ||= begin
        digest = Digest::SHA256.digest(device)
        value = 0_u64
        4.times { |i| value = (value << 8) | digest[i].to_u64 }
        base = SUFFIX_DIGITS.size.to_u64
        chars = Array(Char).new(SUFFIX_SIZE)
        SUFFIX_SIZE.times do
          chars.unshift(SUFFIX_DIGITS[(value % base).to_i])
          value //= base
        end
        chars.join
      end
    end

    # The longest line key taken from outside this file. Line keys are in no
    # hash and a merge matches lines by id, so a note with a longer one is
    # given `.fresh` keys.
    LINE_LIMIT = 4096

    def self.over_limit?(keys : Enumerable(String)) : Bool
      keys.any? { |key| key.size > LINE_LIMIT } # rule:linelimit
    end

    # `count` keys for `device`, ascending, as a note written at once gets.
    def self.fresh(count : Int32, device : String) : Array(String)
      previous = nil.as(String?)
      Array.new(count) { previous = key_between(previous, nil, device) }
    end

    # A key for `device` strictly between `before` and `after`, either or
    # both of which may be nil for "no bound on that side".
    #
    # The two halves are independent and both are proved in
    # `backend/spec/sort_key_spec.cr`:
    #
    # - `#between` returns a position strictly inside the interval, and —
    #   the part that matters here — one that is **never a prefix of
    #   `after`**. Every branch of it differs from `after` at some index
    #   they both have.
    # - Appending anything to a string that already differs from `after`
    #   at an index leaves it differing there, so the suffix cannot push
    #   the key past its upper bound. In the other direction any extension
    #   of a string greater than `before` is still greater than `before`,
    #   so the lower bound needs no argument at all.
    def self.key_between(before : String?, after : String?, device : String) : String
      between(before, after) + suffix_for(device)
    end

    # The position half of `#key_between` — a string strictly between its
    # bounds, with no device suffix on it.
    #
    # Split out because it is the part with the interesting proof, and
    # because a spec that wants to reason about positions should not have
    # to subtract six characters to see one.
    def self.between(before : String?, after : String?) : String
      return MID_DIGIT.to_s if before.nil? && after.nil?
      return self.before(after.not_nil!) if before.nil?
      return self.after(before) if after.nil?

      lower, upper = before, after
      unless lower < upper
        raise Error.new("sort keys out of order: #{lower.inspect} is not below #{upper.inspect}")
      end

      # Everything the two keys agree on is carried through untouched; the
      # decision happens at the first character where they differ.
      shared = 0
      while shared < lower.size && shared < upper.size && lower[shared] == upper[shared]
        shared += 1
      end
      prefix = lower[0, shared]
      low_rest = lower[shared..]
      high_rest = upper[shared..]

      # `lower` is a prefix of `upper` (`V` and `V0a1`): anything strictly
      # inside is `lower` plus something strictly below what `upper`
      # continues with, which is the unbounded-below problem again.
      return prefix + self.before(high_rest) if low_rest.empty?

      low_rank = rank(low_rest[0])
      high_rank = rank(high_rest[0])
      if high_rank - low_rank >= 2
        # Room for a digit of their own between them: one character, and
        # it differs from *both* bounds at this index.
        prefix + DIGITS[(low_rank + high_rank) // 2]
      else
        # Adjacent digits, so the answer has to keep `lower`'s digit here
        # and beat `lower` further right. Anything that does is still
        # below `upper`, which already differs at this index.
        prefix + low_rest[0] + self.after(low_rest[1..])
      end
    end

    # The shortest string strictly greater than `key` — the open end of
    # the sibling list, i.e. what appending a new last child asks for.
    #
    # Scanned from the **left**, not the right. Bumping the last digit
    # would return a key as long as the one it followed, so appending N
    # children in a row would carry every previous key's length forward;
    # bumping the leftmost digit that has room gives `V` -> `W` -> `X`,
    # one character each, and only lengthens when a whole prefix of the
    # alphabet is exhausted. That difference is the whole cost model of
    # the common case.
    def self.after(key : String?) : String
      return MID_DIGIT.to_s if key.nil? || key.empty?
      key.size.times do |i|
        r = rank(key[i])
        return key[0, i] + DIGITS[r + 1] if r + 1 < DIGITS.size
      end
      # Every digit is already the maximum, so there is nothing to bump:
      # go one character longer instead, which is greater by extension.
      key + MID_DIGIT
    end

    # The shortest string strictly less than `key`, and never a prefix of
    # it — the closed-below end, i.e. inserting before the first sibling.
    #
    # "Never a prefix" is not a nicety: it is what lets `#key_between`
    # append a device suffix without re-checking the upper bound.
    def self.before(key : String) : String
      first = (0...key.size).find { |i| key[i] != MIN_DIGIT }
      unless first
        raise Error.new(
          "sort key #{key.inspect} is all #{MIN_DIGIT.inspect} digits: nothing sorts below it. " \
          "Keys are only produced by Burl::SortKey, and every key it produces ends in a " \
          "device suffix drawn from an alphabet without #{MIN_DIGIT.inspect} in it.")
      end
      r = rank(key[first])
      if r >= 2
        # A digit below it exists at this position, so one character is
        # enough and the result differs from `key` right here.
        key[0, first] + DIGITS[r - 1]
      else
        # `key[first]` is the lowest non-zero digit, so step down into a
        # longer string: `0` here is below it, and a middle digit after
        # that keeps the result above nothing at all.
        key[0, first] + MIN_DIGIT + MID_DIGIT
      end
    end

    private def self.rank(char : Char) : Int32
      code = char.ord
      r = (0 <= code < 128) ? RANKS[code] : -1
      raise Error.new("#{char.inspect} is not a sort-key digit") if r < 0
      r
    end
  end
end
