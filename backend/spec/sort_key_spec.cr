require "./spec_helper"

# Two device ids, used throughout as "two machines". They are deliberately
# not hex: `BURL_DEVICE_ID` accepts any string and `SortKey` hashes rather
# than parses, and a spec that only ever fed it UUIDs would not say so.
DEVICE_A = "device-a"
DEVICE_B = "device-b"

private def key(before : String?, after : String?, device : String = DEVICE_A) : String
  Burl::SortKey.key_between(before, after, device)
end

describe Burl::SortKey do
  describe ".suffix_for" do
    it "is deterministic, fixed width, and never contains the lowest digit" do
      Burl::SortKey.suffix_for(DEVICE_A).should eq(Burl::SortKey.suffix_for(DEVICE_A))
      Burl::SortKey.suffix_for(DEVICE_A).should_not eq(Burl::SortKey.suffix_for(DEVICE_B))
      Burl::SortKey.suffix_for(DEVICE_A).size.should eq(Burl::SortKey::SUFFIX_SIZE)
      Burl::SortKey.suffix_for(DEVICE_B).size.should eq(Burl::SortKey::SUFFIX_SIZE)
      # The invariant the whole encoding rests on: no key ends in '0',
      # and it holds because no *suffix* contains one.
      Burl::SortKey.suffix_for(DEVICE_A).should_not contain(Burl::SortKey::MIN_DIGIT)
      Burl::SortKey.suffix_for(DEVICE_B).should_not contain(Burl::SortKey::MIN_DIGIT)
    end

    it "accepts a 32-hex device id as readily as a human-written one" do
      hex = "0189d4a2c3b74e5f8a1b2c3d4e5f6071"
      Burl::SortKey.suffix_for(hex).size.should eq(Burl::SortKey::SUFFIX_SIZE)
      Burl::SortKey.suffix_for(hex).should_not eq(Burl::SortKey.suffix_for(DEVICE_A))
    end
  end

  describe ".key_between" do
    it "is total: both ends unbounded, one end unbounded, neither" do
      first = key(nil, nil)
      after_first = key(first, nil)
      before_first = key(nil, first)
      middle = key(before_first, first)

      before_first.should be < first
      first.should be < after_first
      before_first.should be < middle
      middle.should be < first
    end

    it "keeps appended-at-the-end keys short, which is the common case" do
      # Every new note is a last child, so this is the path that runs
      # thousands of times. Bumping the *leftmost* digit with room is what
      # keeps it flat instead of growing one character per note.
      current = key(nil, nil)
      20.times { current = key(current, nil) }
      current.size.should eq(1 + Burl::SortKey::SUFFIX_SIZE)
    end

    it "never needs a renumber pass: a thousand inserts into one slot" do
      # The REAL this replaced exhausted its mantissa after roughly fifty
      # of these and needed the renumber pass schema.sql used to flag.
      low = key(nil, nil)
      high = key(low, nil)
      1000.times do
        middle = key(low, high)
        middle.should be > low
        middle.should be < high
        low = middle
      end
    end

    it "never produces a key ending in the lowest digit" do
      keys = [key(nil, nil)]
      200.times do |i|
        a = keys[i % keys.size]
        b = keys[(i * 7 + 3) % keys.size]
        a, b = b, a if a > b
        keys << (a == b ? key(a, nil) : key(a, b))
      end
      keys.each { |k| k.chars.last.should_not eq(Burl::SortKey::MIN_DIGIT) }
    end

    it "refuses bounds that are not in order" do
      a = key(nil, nil)
      b = key(a, nil)
      # Equal keys are refused as out of order. Let past that check, they
      # still raise, from `.before` of an empty rest, with a sentence
      # about '0' digits that names the wrong problem.
      expect_raises(Burl::SortKey::Error, "out of order") { key(b, a) }
      expect_raises(Burl::SortKey::Error, "out of order") { key(a, a) }
    end
  end

  describe "the device tiebreaker" do
    it "gives two devices different keys in the same slot, ordered the same way on both" do
      low = key(nil, nil)
      high = key(low, nil)

      from_a = Burl::SortKey.key_between(low, high, DEVICE_A)
      from_b = Burl::SortKey.key_between(low, high, DEVICE_B)

      from_a.should_not eq(from_b)
      [from_a, from_b].each do |k|
        k.should be > low
        k.should be < high
      end
      # Nothing was exchanged to decide this: both machines computed the
      # same position and appended their own suffix, so both compute the
      # same answer to "which comes first" by comparing the strings they
      # already have.
      ((from_a < from_b) == (Burl::SortKey.suffix_for(DEVICE_A) < Burl::SortKey.suffix_for(DEVICE_B)))
        .should be_true
    end

    it "still separates two devices after the same slot is contested repeatedly" do
      low = key(nil, nil)
      high = key(low, nil)
      10.times do
        a = Burl::SortKey.key_between(low, high, DEVICE_A)
        b = Burl::SortKey.key_between(low, high, DEVICE_B)
        a.should_not eq(b)
        low, high = ({a, b}.min), high
      end
    end
  end

  # The property test ticket #44 asks for: many random interleaved inserts
  # from two simulated devices, asserting the resulting order is identical
  # on both and matches insertion intent.
  #
  # "Identical on both" is not asserted by sorting twice — that would
  # prove nothing but that `sort` is a function. It is asserted the way it
  # actually matters: each device inserts against **its own** view, which
  # does not contain the other's concurrent work, and the union is then
  # sorted once. If the encoding were wrong, that union would order a
  # device's own inserts differently from how that device saw them.
  describe "convergence under concurrent offline editing" do
    it "preserves every device's local intent in the merged order" do
      random = Random.new(20260815)

      # A shared starting point, as if both devices had synced yesterday.
      base = [] of String
      6.times { base << key(base.last?, nil) }

      # Each device's own view: the base plus only its own inserts.
      views = {DEVICE_A => base.dup, DEVICE_B => base.dup}
      # Every insert, recorded as the neighbours it was placed between.
      intents = [] of {String, String?, String?}

      300.times do
        device = random.next_bool ? DEVICE_A : DEVICE_B
        view = views[device]
        slot = random.rand(view.size + 1)
        before = slot > 0 ? view[slot - 1] : nil
        after = slot < view.size ? view[slot] : nil
        inserted = Burl::SortKey.key_between(before, after, device)
        view.insert(slot, inserted)
        intents << {inserted, before, after}
      end

      merged = (views[DEVICE_A] + views[DEVICE_B]).uniq.sort

      # No two notes anywhere ended up with the same key, which is what
      # makes "sorted" a total order rather than a partial one.
      merged.size.should eq(base.size + 300)

      positions = {} of String => Int32
      merged.each_with_index { |k, i| positions[k] = i }

      # Intent: every insert is still between the two notes it was placed
      # between, however much concurrent work landed in the same gap.
      intents.each do |(inserted, before, after)|
        positions[inserted].should be > positions[before] if before
        positions[inserted].should be < positions[after] if after
      end

      # And the base order — the part both devices agreed on before they
      # diverged — is untouched.
      base.each_cons(2) { |pair| positions[pair[0]].should be < positions[pair[1]] }
    end
  end

  # The requirement is stated in terms of SQL, not Crystal: "plain
  # `ORDER BY sort_key` under SQLite's default BINARY collation must give
  # sibling order". Everything above compares strings in Crystal, so this
  # is the spec that says the two agree — the failure it guards against is
  # a collation or an encoding difference that would make the tree draw in
  # one order and the database report another.
  describe "SQLite agreement" do
    it "orders a sibling group the same way SQLite's BINARY collation does" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db, DEVICE_A)
        other = Burl::Notes.new(db.db, DEVICE_B)
        root = notes.create(nil, "Root")

        random = Random.new(11)
        60.times do |i|
          siblings = notes.children(root.id)
          slot = random.rand(siblings.size + 1)
          before = slot > 0 ? siblings[slot - 1].sort_key : nil
          after = slot < siblings.size ? siblings[slot].sort_key : nil
          writer = random.next_bool ? notes : other
          writer.create(root.id, "n#{i}", sort_key: writer.sort_key_between(before, after, under: root.id))
        end

        from_sql = notes.children(root.id).map(&.sort_key)
        from_sql.should eq(from_sql.sort)
        from_sql.uniq.size.should eq(from_sql.size)
      end
    end
  end
end
