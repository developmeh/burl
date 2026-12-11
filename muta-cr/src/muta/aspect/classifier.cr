module Muta
  module Aspect
    # Pure structural classification of a matcher by the SHAPE of its
    # pass-set (the set of actual values that satisfy it). This is a TAG,
    # never a verdict: `should_not be_nil` can be exactly the right
    # assertion. The aspect only makes matcher looseness enumerable so a
    # human (or a later mutation pass) can decide.
    #
    #   LOOSE   : coarse partition by a property (nil-ness, truthiness,
    #             type membership); pass-set effectively unbounded and
    #             independent of any expected argument.
    #   PARTIAL : constrained structurally but not pinned -- substring,
    #             membership, prefix/suffix, emptiness, an order comparison.
    #   TIGHT   : pins the actual to one value (==), one identity (same?),
    #             or a narrow numeric band, keyed off a concrete expected
    #             argument.
    #
    # No spec dependency here on purpose, so the library core can classify
    # matcher names without pulling Crystal's Spec (and its reopened
    # structs) into an unrelated compile.
    module Classifier
      LOOSE = %w(
        Spec::BeNilExpectation
        Spec::BeTruthyExpectation
        Spec::BeFalseyExpectation
        Spec::BeAExpectation
      )
      PARTIAL = %w(
        Spec::ContainExpectation
        Spec::MatchExpectation
        Spec::StartWithExpectation
        Spec::EndWithExpectation
        Spec::BeEmptyExpectation
        Spec::Be
      )

      # A custom or unlisted matcher falls through to TIGHT until listed
      # (documented limitation; a static table cannot see a user matcher).
      def self.classify(matcher_name : String) : String
        base = matcher_name.split('(').first # strip generic args
        return "LOOSE" if LOOSE.any? { |m| base == m }
        return "PARTIAL" if PARTIAL.any? { |m| base == m }
        "TIGHT"
      end

      def self.loose?(matcher_name : String) : Bool
        classify(matcher_name) == "LOOSE"
      end
    end
  end
end
