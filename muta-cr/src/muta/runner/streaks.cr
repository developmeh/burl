require "./refusal"
require "./outcome"

module Muta
  module Runner
    # Rows that ran no spec. They say nothing about whether a spec run
    # works, so they leave both streaks where they are.
    NO_SPEC_RAN = %w(NOT-APPLIED STILLBORN NO-AFFINE AFFINE-UNUSABLE)

    # Refuses after a streak of CRASHED rows that explain nothing.
    #
    # One such row is a mutant that died quietly. Three in a row is the
    # environment (a toolchain that cannot start, a full disk), and every
    # row after would score CRASHED for the same reason, with exit 0. A
    # row that ran no spec leaves the count alone: reset by those, a
    # broken environment hides behind every unscored mutant between two
    # quiet crashes.
    class CrashStreak
      getter count = 0

      def initialize(@max : Int32 = 3)
      end

      def record(verdict : String, crash : String?) : Nil
        return if NO_SPEC_RAN.includes?(verdict)
        if verdict == "CRASHED" && !Outcome.explained?(crash)
          @count += 1
        else
          @count = 0
        end
        return if @count < @max
        raise Refusal.new("#{@count} CRASHED rows in a row died with no signal, no crash signature and " \
                          "no testcase (last: #{crash || "no crash.txt named"}). That is the environment failing, not the mutants, " \
                          "and every row after it would score the same", 10)
      end
    end

    # A STILLBORN streak's control: after `max` STILLBORN rows in a row,
    # the unmutated tree is built once, and the run refuses if it does
    # not build either.
    #
    # A compiler error proves the compiler refused the tree, not that the
    # mutant is why: a tree that does not build unmutated scores every
    # mutant STILLBORN, out of the denominator, with exit 0. A control
    # and not a refusal, because a streak is ordinary: about one mutant in
    # five is stillborn, and a sorted sites file puts one def's
    # type-changing operators together. NOT-APPLIED built nothing and
    # leaves the count alone.
    class StillbornStreak
      getter count = 0

      def initialize(@max : Int32 = 5)
      end

      # `control` builds the restored tree and answers whether it built.
      def record(verdict : String, & : -> Bool) : Nil
        return if verdict == "NOT-APPLIED"
        @count = verdict == "STILLBORN" ? @count + 1 : 0
        return if @count < @max
        unless yield
          raise Refusal.new("#{@count} STILLBORN rows in a row, and the unmutated tree does not build " \
                            "either. The compiler is refusing the tree, not the mutants", 11)
        end
        @count = 0
      end
    end
  end
end
