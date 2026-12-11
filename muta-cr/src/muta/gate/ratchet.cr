require "./results"
require "./git"
require "../operator_set"

module Muta
  module Gate
    # The survivors file's questions: is it about this tree (`fresh`), may
    # this tree be tagged (`tag`), is every survivor ruled (`audit`), and
    # what moved between two files (`compare`). Every refusal is a
    # Refusal with status 1.
    module Ratchet
      # What a release may change after its measurement, and the line its
      # notes carry when it ships unmeasured. `marker` holds `{box}` and
      # `{sha}`.
      record Policy,
        release_files : Array(Regex),
        marker : String

      def self.header(text : String, name : String) : String?
        text.each_line { |l| return l[(name.size + 3)..] if l.starts_with?("# #{name}\t") }
        nil
      end

      def self.headers(text : String, name : String) : Int32
        text.each_line.count(&.starts_with?("# #{name}\t"))
      end

      def self.fresh(survivors : String, worktree : String, policy : Policy) : String
        unless File.file?(survivors) && File.size(survivors) > 0
          raise Refusal.new("no survivors file at #{survivors}.\n" \
                            "  The mutation run is a pre-release gate; a tag without one names a tree nobody measured.")
        end
        text = File.file?(survivors) ? File.read(survivors) : ""
        rec = header(text, "commit") || ""
        want = Git.commit(worktree, "HEAD", real: true) || raise Refusal.new("#{worktree} has no HEAD")
        # A blank line is not a survivor.
        rows = text.each_line.count { |l| !l.starts_with?('#') && !l.empty? }
        # A header and no rows is the shape a broken run makes, and the
        # flattering one: zero survivors reads as a clean tree.
        if rows == 0
          raise Refusal.new("#{survivors} records ZERO survivors.\n" \
                            "  Every known failure mode of this oracle produces fewer survivors, so\n" \
                            "  an empty file is the shape a broken run makes. Confirm the run's\n" \
                            "  testcase counts and its baseline before tagging on it.")
        end
        if (n = headers(text, "commit")) != 1
          raise Refusal.new("#{survivors} has #{n} commit lines; it must have exactly one.")
        end
        # A commit resolves to its full lowercase sha, so the header equals
        # what it resolves to only when it is that sha. `HEAD`, a tag or a
        # branch resolves to whatever is being tagged and would pass every
        # check below.
        if Git.commit(worktree, rec, real: true) != rec
          raise Refusal.new("#{survivors} names '#{rec}' as its commit, which is not a full commit sha in this repository.\n" \
                            "  A name or an abbreviation resolves to whatever is there now, not to what was measured.")
        end
        p = header(text, "population") || ""
        if headers(text, "population") != 1 || !(p == "whole" || p =~ /\Asample .+/)
          raise Refusal.new("#{survivors} must carry exactly one population line, 'whole' or 'sample ...'; " \
                            "it has #{headers(text, "population")} ('#{p}').\n" \
                            "  A file that does not say what it measured cannot say what its number is about.")
        end
        # Committing the file makes a new HEAD, so HEAD may be the measured
        # commit plus the release's own files, and nothing else.
        release_only(survivors, rec, want, worktree, policy)
        opset = header(text, "operator-set")
        if opset != OPERATOR_SET
          raise Refusal.new("#{survivors} was recorded under operator set '#{opset}' and muta-cr's is '#{OPERATOR_SET}'.\n" \
                            "  A different operator set is a different population; the survivors are not comparable.")
        end
        "survivors file is about this tree (#{rec[0, 8]} measured, #{want[0, 8]} tagged), " \
        "operator set #{opset}, population #{p}, #{rows} survivor(s)."
      end

      # Whether `want` is the commit `rec` plus the release's own files and
      # nothing else. Read with replace objects off: a `git replace` of the
      # measured commit by one carrying a later tree hides that change.
      def self.release_only(label : String, rec : String, want : String, worktree : String, policy : Policy) : Nil
        return if rec == want
        unless Git.run(worktree, ["merge-base", "--is-ancestor", rec, want], real: true).ok
          raise Refusal.new("#{label} was recorded against #{rec[0, 8]},\n" \
                            "  and you are tagging #{want[0, 8]}, which does not descend from it.\n" \
                            "  The number is about a different tree.")
        end
        # --no-renames: a source renamed into the allowlist is reported by
        # its new path alone otherwise. --ignore-submodules=none: a repo
        # configured to ignore submodules hides an added gitlink.
        diff = Git.run(worktree, ["diff", "--no-renames", "--ignore-submodules=none", "--name-status", rec, want], real: true)
        unless diff.ok
          raise Refusal.new("could not diff #{rec[0, 8]}..#{want[0, 8]}, so what changed since the measurement is unknown.")
        end
        changes = diff.text.lines.reject(&.empty?).map { |l| l.split('\t', 2) }
        gone = changes.select { |c| c[0] == "D" }.map { |c| c[1]? || "" }
        unless gone.empty?
          raise Refusal.new("#{want[0, 8]} has deleted files since #{label} was measured at #{rec[0, 8]}:\n" +
                            gone.map { |g| "    #{g}\n" }.join +
                            "  A release never deletes anything. The number is about a different tree.")
        end
        extra = changes.map { |c| c[1]? || "" }.reject { |f| policy.release_files.any? { |re| f.matches?(re) } }
        unless extra.empty?
          raise Refusal.new("#{label} was recorded against #{rec[0, 8]}, and since then\n" \
                            "  #{want[0, 8]} has changed more than the release's own files:\n" +
                            extra.map { |f| "    #{f}\n" }.join +
                            "  Only the files the config's gate.release_files names may change\n" \
                            "  after a measurement. The number is about a different tree.")
        end
      end

      # May this tree be tagged? Yes when the survivors file is fresh.
      # Otherwise only when the committed release notes declare the release
      # unmeasured on exactly one line, in the policy's marker, naming the
      # full sha of the commit the follow-up run measures, and HEAD is that
      # commit plus the release's own files.
      def self.tag(survivors : String, notes : String, worktree : String, policy : Policy) : String
        why = begin
          return fresh(survivors, worktree, policy)
        rescue ex : Refusal
          ex.message || ""
        end
        rp = notes.starts_with?('/') ? relative(notes, worktree) : notes
        shown = Git.run(worktree, ["show", "HEAD:#{rp}"], real: true)
        unless shown.ok && Git.run(worktree, ["diff", "--quiet", "HEAD", "--", rp], real: true).ok
          raise Refusal.new("#{rp} is not committed as it stands, so it cannot declare anything about the tag.")
        end
        prefix = policy.marker.partition(':')[0] + ":"
        declared = shown.text.lines.select(&.starts_with?(prefix))
        if declared.empty?
          raise Refusal.new("this tree is neither measured nor declared unmeasured.\n" +
                            why.lines.map { |l| "  #{l}\n" }.join +
                            "  Record a run against this commit, or declare the release unmeasured in\n" \
                            "  #{rp}, on one line:\n" \
                            "    #{policy.marker.sub("{box}", "<box>").sub("{sha}", "<full sha>")}")
        end
        if declared.size != 1
          raise Refusal.new("#{rp} has #{declared.size} #{prefix} lines; it must have exactly one.")
        end
        m = declared[0].match(marker_regex(policy.marker))
        unless m
          raise Refusal.new("#{rp}'s #{prefix} line is not the exact marker:\n" \
                            "    #{declared[0]}\n" \
                            "  It must read: #{policy.marker.sub("{box}", "<box>").sub("{sha}", "<full sha>")}")
        end
        box, sha = m["box"], m["sha"]
        if Git.commit(worktree, sha, real: true) != sha
          raise Refusal.new("#{rp} declares '#{sha}', which is not a full commit sha in this repository.")
        end
        head = Git.commit(worktree, "HEAD", real: true) || ""
        release_only("#{rp}'s declared commit", sha, head, worktree, policy)
        "UNMEASURED, as #{rp} declares: the run follows on #{box} against #{sha[0, 8]}; " \
        "the tagged tree is that commit plus the release's own files."
      end

      def self.marker_regex(marker : String) : Regex
        parts = marker.split(/(\{box\}|\{sha\})/).map do |part|
          case part
          when "{box}" then "(?<box>[^ ]+)"
          when "{sha}" then "(?<sha>[0-9a-f]+)"
          else              Regex.escape(part)
          end
        end
        Regex.new("\\A#{parts.join}\\z")
      end

      private def self.relative(path : String, worktree : String) : String
        real = ->(p : String) { File.exists?(p) ? File.realpath(p) : File.join(File.realpath(File.dirname(p)), File.basename(p)) }
        Path[real.call(path)].relative_to(File.realpath(worktree)).to_s
      rescue File::Error
        path
      end

      # Every survivor's key with no row in the decisions file. A survivor
      # with no verb is an open question, not a decision.
      def self.audit(survivors : String, decisions : String, io : IO) : String
        ruled = File.read_lines(decisions).reject(&.starts_with?('#')).compact_map { |l| l.split('\t')[1]? }.to_set
        open = File.read_lines(survivors).compact_map do |l|
          key = l.split('\t', 2)[0]
          key unless key.empty? || key.starts_with?('#') || ruled.includes?(key)
        end
        open.each { |k| io << "  ?  " << k << '\n' }
        unless open.empty?
          raise Refusal.new("#{open.size} surviving mutant(s) nobody has ruled on.\n" \
                            "  A survivor with no verb is not a finding and not a decision -- it is\n" \
                            "  an open question, and the list stops being readable once they\n" \
                            "  accumulate.")
        end
        "every surviving mutant is ruled."
      end

      # The keys killed since the old file and the new survivors. Both must
      # be whole-tree runs: a sample lacks every key it did not draw, and a
      # missing key reads as killed.
      def self.compare(old : String, new : String, io : IO) : Nil
        sets = {old, new}.map do |f|
          text = File.read(f)
          if (n = headers(text, "population")) != 1
            raise Refusal.new("#{f} has #{n} population lines; compare needs exactly one, saying whole.\n" \
                              "  A file that does not say what it measured may be a sample, and compare would\n" \
                              "  read every key a sample did not draw as killed.")
          end
          if (p = header(text, "population")) != "whole"
            raise Refusal.new("#{f} is not a whole-tree run (#{p}).\n" \
                              "  compare reads every key a sample did not draw as killed, so it would\n" \
                              "  report progress nobody made. Compare a sample per key, over the sites it drew.")
          end
          text.lines.reject(&.starts_with?('#')).map(&.split('\t', 2)[0]).to_set
        end
        was, now = sets
        io << "killed since the last record (progress):\n"
        (was - now).to_a.sort!.each { |k| io << "  - " << k << '\n' }
        io << "new survivors (findings):\n"
        (now - was).to_a.sort!.each { |k| io << "  + " << k << '\n' }
        io << "unchanged: " << (was & now).count { |k| !k.empty? } << '\n'
      end
    end
  end
end
