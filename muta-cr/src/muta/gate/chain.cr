require "./results"

module Muta
  module Gate
    # The stage counts of one run, from its results: where every attempted
    # mutant went, and how many were judged.
    class Chain
      getter rows : Int32 = 0
      getter applied : Int32 = 0
      getter killed : Int32 = 0
      getter by_assertion : Int32 = 0
      getter by_exception : Int32 = 0
      getter judged : Int32 = 0
      getter verdicts = Hash(String, Int32).new(0)

      def initialize(results : Array(Results::Row))
        no_killer = 0
        results.each do |r|
          @verdicts[r.verdict] += 1
          @rows += 1
          @applied += 1 if r.landed?
          next unless r.verdict == "KILLED-BY-AFFINE" || r.verdict == "KILLED-BY-SUITE"
          @killed += 1
          kinds = r.killers.map(&.kind)
          if kinds.includes?("failure")
            @by_assertion += 1
          elsif kinds.includes?("error")
            @by_exception += 1
          else
            no_killer += 1
          end
        end

        # Two formulas for `judged`, compared rather than trusted. One
        # subtracts the drops from `applied`, the other adds the verdicts
        # that make it up, so a verdict this code does not name appears in
        # exactly one of them. Every stage summing correctly is what a
        # wrong denominator looks like.
        by_sub = @applied - v("STILLBORN") - v("NO-AFFINE") - v("AFFINE-UNUSABLE") - v("DID-NOT-FINISH") - v("CRASHED")
        by_add = @killed + v("AFFINE-SURVIVOR") + v("SURVIVED")
        if by_sub != by_add
          raise Refusal.new("`judged` is #{by_sub} by subtraction and #{by_add} by addition.\n" \
                            "  A verdict this writer does not enumerate is in the results.", 3)
        end
        if @rows - v("NOT-APPLIED") != @applied
          raise Refusal.new("#{@rows} rows minus #{v("NOT-APPLIED")} not-applied is #{@rows - v("NOT-APPLIED")}, " \
                            "and #{@applied} rows say landed=yes.", 3)
        end
        if no_killer > 0
          raise Refusal.new("#{no_killer} killed mutant(s) carry no killing example.\n" \
                            "  A kill with no identity cannot be split by kind, and the split is not optional.", 3)
        end
        @judged = by_sub
      end

      def v(verdict : String) : Int32
        @verdicts[verdict]
      end

      # The text survivors.sh prints, byte for byte, as `#` lines.
      def to_s(io : IO) : Nil
        line = ->(label : String, n : Int32, note : String) {
          io << "#" << label << ("%5d" % n) << note << '\n'
        }
        io << "# THE CHAIN, whole. Each drop is a population statement.\n#\n"
        line.call("   rows in the results file       ", @rows, "   one per mutant ATTEMPTED")
        line.call("     - edit did not land          ", v("NOT-APPLIED"), "   no result; not a weak one")
        line.call("     = applied                    ", @applied, "")
        line.call("       - stillborn                ", v("STILLBORN"), "   the COMPILER caught it -- not the tests")
        line.call("       - no affine spec file      ", v("NO-AFFINE"), "   pays the full suite; a FLOOR term")
        line.call("       - affine file unusable     ", v("AFFINE-UNUSABLE"), "   will not compile alone; a FLOOR term")
        line.call("       - did not finish           ", v("DID-NOT-FINISH"), "   no verdict; see the row for which cause")
        line.call("       - crashed                  ", v("CRASHED"), "   the spec binary died; no verdict, see the row")
        line.call("       = judged                   ", @judged, "   <- the denominator any ratio is over")
        line.call("           killed                 ", @killed, "")
        line.call("             by assertion         ", @by_assertion, "")
        line.call("             by exception ONLY    ", @by_exception, "   died of a CRASH, not of an assertion")
        line.call("           not killed             ", v("AFFINE-SURVIVOR") + v("SURVIVED"), "   = the rows below")
        line.call("             survived BOTH suites ", v("SURVIVED"), "   the full suite ran and nothing killed it")
        line.call("             affine only          ", v("AFFINE-SURVIVOR"), "   THE FULL SUITE NEVER RAN -- budget spent")
        io << "#\n"
        io << "# `affine only` is NOT a survivor. It is a mutant the cheap pass did\n"
        io << "# not kill and the expensive pass was never asked about, and calling\n"
        io << "# it survived overstates what was measured. The rows below carry\n"
        io << "# which, in the `stage` column.\n#\n"
        io << "# NEVER QUOTE A KILL COUNT WITHOUT THE SPLIT. A criterion observing\n"
        io << "# only \"an exception was raised\" cannot kill a mutant where both\n"
        io << "# versions raise -- merkle.cr:606 is the worked instance.\n#\n"
      end
    end
  end
end
