  NR>1 {
    v[$9]++; n++
    if ($6=="yes") applied++
    if ($9=="KILLED-BY-AFFINE" || $9=="KILLED-BY-SUITE") {
      killed++
      # Each killer is `kind<TAB>example;`, so the killers run from field
      # 10 to the one before `secs`, which is always last. `$10` alone
      # is the first killer's kind and nothing more.
      k=$10; for (i=11; i<NF; i++) k=k "\t" $i
      f=0; e=0; m=split(k,parts,";")
      for (i=1;i<=m;i++) { if (parts[i] ~ /^failure/) f++; if (parts[i] ~ /^error/) e++ }
      if (f>0) byassert++; else if (e>0) byexc++; else nokiller++
    }
  }
  END {
    # Two formulas for `judged`, compared rather than trusted. They are
    # different computations -- one subtracts the drops from `applied`,
    # the other adds the verdicts that constitute it -- and a verdict
    # this awk does not enumerate appears in exactly one of them. Every
    # stage summing correctly is what a wrong denominator looks like, so
    # the check is between two derivations rather than within one.
    bysub = applied - v["STILLBORN"] - v["NO-AFFINE"] - v["AFFINE-UNUSABLE"] - v["DID-NOT-FINISH"] - v["CRASHED"]
    byadd = killed + v["AFFINE-SURVIVOR"] + v["SURVIVED"]
    if (bysub != byadd) {
      printf "survivors: REFUSING -- `judged` is %d by subtraction and %d by addition.\n", bysub, byadd > "/dev/stderr"
      printf "  A verdict this writer does not enumerate is in the results.\n" > "/dev/stderr"
      exit 3 }
    if (n - v["NOT-APPLIED"] != applied) {
      printf "survivors: REFUSING -- %d rows minus %d not-applied is %d, and %d rows say landed=yes.\n", n, v["NOT-APPLIED"]+0, n-v["NOT-APPLIED"], applied+0 > "/dev/stderr"
      exit 3 }
    if (nokiller > 0) {
      printf "survivors: REFUSING -- %d killed mutant(s) carry no killing example.\n", nokiller > "/dev/stderr"
      printf "  A kill with no identity cannot be split by kind, and the split is not optional.\n" > "/dev/stderr"
      exit 3 }

    printf "# THE CHAIN, whole. Each drop is a population statement.\n#\n"
    printf "#   rows in the results file       %5d   one per mutant ATTEMPTED\n", n
    printf "#     - edit did not land          %5d   no result; not a weak one\n", v["NOT-APPLIED"]+0
    printf "#     = applied                    %5d\n", applied+0
    printf "#       - stillborn                %5d   the COMPILER caught it -- not the tests\n", v["STILLBORN"]+0
    printf "#       - no affine spec file      %5d   pays the full suite; a FLOOR term\n", v["NO-AFFINE"]+0
    printf "#       - affine file unusable     %5d   will not compile alone; a FLOOR term\n", v["AFFINE-UNUSABLE"]+0
    printf "#       - did not finish           %5d   no verdict; see the row for which cause\n", v["DID-NOT-FINISH"]+0
    printf "#       - crashed                  %5d   the spec binary died; no verdict, see the row\n", v["CRASHED"]+0
    printf "#       = judged                   %5d   <- the denominator any ratio is over\n", bysub
    printf "#           killed                 %5d\n", killed+0
    printf "#             by assertion         %5d\n", byassert+0
    printf "#             by exception ONLY    %5d   died of a CRASH, not of an assertion\n", byexc+0
    printf "#           not killed             %5d   = the rows below\n", v["AFFINE-SURVIVOR"]+v["SURVIVED"]+0
    printf "#             survived BOTH suites %5d   the full suite ran and nothing killed it\n", v["SURVIVED"]+0
    printf "#             affine only          %5d   THE FULL SUITE NEVER RAN -- budget spent\n", v["AFFINE-SURVIVOR"]+0
    printf "#\n"
    printf "# `affine only` is NOT a survivor. It is a mutant the cheap pass did\n"
    printf "# not kill and the expensive pass was never asked about, and calling\n"
    printf "# it survived overstates what was measured. The rows below carry\n"
    printf "# which, in the `stage` column.\n#\n"
    printf "# NEVER QUOTE A KILL COUNT WITHOUT THE SPLIT. A criterion observing\n"
    printf "# only \"an exception was raised\" cannot kill a mutant where both\n"
    printf "# versions raise -- merkle.cr:606 is the worked instance.\n#\n"
  }
