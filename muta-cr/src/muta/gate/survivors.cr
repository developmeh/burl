require "digest/md5"
require "./results"
require "./chain"
require "./git"
require "../operator_set"

module Muta
  module Gate
    # Writes the survivors file from a run's results: the header, the
    # chain, then one row per mutant nothing killed.
    #
    # A survivor's key is `file|operator|token|def|line-hash`, never a
    # line number: a line number churns on every edit above it, so a
    # survivor would vanish as progress and reappear as a finding one line
    # down. A line whose text changes is a different site, which is right,
    # since the code it names is not the code that survived.
    module Survivors
      HEADER = "# muta-cr survivors"

      record Options,
        results : String,
        worktree : String,
        at : String,
        population : String,
        header : String = HEADER,
        runner_paths : Array(String) = [] of String,
        recorded : Time = Time.utc

      def self.write(o : Options, io : IO) : Nil
        unless o.population == "whole" || o.population =~ /\Asample .+/
          raise Refusal.new("name the population: 'whole', or 'sample <what was drawn>' (got '#{o.population}').\n" \
                            "  A sample's file lacks every key that was not drawn, and compare reads a missing key as killed.", 2)
        end
        rows = Results.read(o.results)
        raise Refusal.new("#{o.results} has a header and no rows", 2) if rows.empty?

        # Exact equality, not a diff over the sources: a commit in between
        # can add a spec that kills a survivor, and the file would record
        # as surviving a mutant that no longer does.
        head = Git.commit(o.worktree, "HEAD")
        at = Git.commit(o.worktree, o.at)
        if head.nil? || at != head
          raise Refusal.new("results produced at #{at.try(&.[0, 8]) || o.at}, this tree is #{head.try(&.[0, 8]) || "unreadable"}.\n" \
                            "  A commit in between can add a spec that kills a survivor, so this file\n" \
                            "  would record as surviving a mutant that no longer does.", 2)
        end
        if dirt = dirty(o.worktree, o.runner_paths)
          raise Refusal.new("#{o.worktree} is dirty (#{dirt}), so the commit this file records is not the tree that was measured", 2)
        end

        chain = Chain.new(rows)
        survivors = rows.select { |r| r.verdict == "SURVIVED" || r.verdict == "AFFINE-SURVIVOR" }
        # The bash writer's order: file, then line, then the whole row,
        # byte for byte.
        survivors.sort_by! { |r| {r.file, r.line, "#{r.file}\t#{r.line}\t#{r.op}\t#{r.token}\t#{r.verdict}"} }
        sources = Hash(String, Array(String)).new { |h, f| h[f] = lines_of(File.join(o.worktree, f)) }
        lines = survivors.map do |r|
          text = sources[r.file]
          unless token_present?(text, r.line, r.op, r.token)
            raise Refusal.new("#{r.file}:#{r.line} does not hold a #{r.op} token '#{r.token}'.\n" \
                              "  The results name a site this tree does not have. A sites file and a\n" \
                              "  worktree that disagree put the edit on the wrong line, and the row is\n" \
                              "  then recorded under the intended line's name.\n" \
                              "  line reads: #{(text[r.line - 1]? || "").lstrip(" \t")}", 4)
          end
          d = enclosing(text, r.line)
          h = key_hash(text, r.line)
          stage = r.verdict == "SURVIVED" ? "both-suites" : "affine-only"
          "#{r.file}|#{r.op}|#{r.token}|#{d}|#{h}\t#{r.file}\t#{r.op}\t#{r.token}\t#{d}\t#{h}\t#{stage}\t#{r.line}\n"
        end

        io << o.header << "\n#\n"
        io << "# commit\t" << head << "\n# operator-set\t" << OPERATOR_SET << "\n# population\t" << o.population
        io << "\n# recorded\t" << o.recorded.to_utc.to_s("%Y-%m-%dT%H:%M:%SZ") << "\n#\n"
        io << PREAMBLE << '\n'
        chain.to_s(io)
        io << "# key\tfile\toperator\ttoken\tdef\tline-hash\tstage\tlast-seen-line\n"
        lines.each { |l| io << l }
      end

      # The first changed path git reports, ignoring untracked paths the
      # runner writes itself; nil for a clean tree.
      def self.dirty(worktree : String, runner_paths : Array(String)) : String?
        r = Git.run(worktree, ["status", "--porcelain"])
        raise Refusal.new("could not read git status in #{worktree}", 2) unless r.ok
        r.text.each_line do |l|
          next if l.empty?
          path = l[3..]
          next if l.starts_with?("?? ") && runner_paths.any? { |p| runner_path?(p, path) }
          return path
        end
        nil
      end

      # A runner path ending in `/` names a directory and everything under
      # it; any other is a glob over the path.
      def self.runner_path?(pattern : String, path : String) : Bool
        pattern.ends_with?('/') ? path.starts_with?(pattern) : File.match?(pattern, path)
      end

      # A file's lines as `sed -n Np` numbers them.
      def self.lines_of(path : String) : Array(String)
        return [] of String unless File.file?(path)
        lines = File.read(path).split('\n')
        lines.pop if lines.last? == ""
        lines
      end

      private def self.trimmed(text : Array(String), line : Int32) : String?
        text[line - 1]?.try(&.strip(" \t"))
      end

      # Does the named line still hold the token the row claims? A drifted
      # site lands its edit on the wrong line and is then recorded under
      # the intended line's name. This cannot catch a drift onto a line
      # with the same token; it makes the common case loud.
      #
      # A token `tok#k` is the k-th occurrence on its line: the line is
      # checked for `tok`, and `#k` stays in the key.
      def self.token_present?(text : Array(String), line : Int32, op : String, token : String) : Bool
        t = trimmed(text, line) || ""
        tok = (i = token.rindex('#')) ? token[0, i] : token
        case op
        when "EARLY_EXIT"  then t.matches?(/\A(return|next|break)([ \t]|$)/)
        when "NUM_LITERAL" then t.matches?(/\A[A-Z][A-Z0-9_]*[ \t]*=[ \t]*-?[0-9]/)
        when "COND_INVERT", "BOOL_LITERAL"
          t.matches?(/(^|[^A-Za-z0-9_])#{Regex.escape(tok)}([^A-Za-z0-9_?!]|$)/)
        else t.includes?(tok)
        end
      end

      DEF_LINE   = /\A[ \t]*(private +)?(def|macro) +/
      DEF_PREFIX = /\A[ \t]*(private +)?(def|macro) +(self\.)?/
      DEF_END    = /[^A-Za-z0-9_?!=<>\[\]+*\/\-].*$/

      # The name of the last `def` or `macro` at or above the line, and the
      # line it is on (0 at top level).
      def self.enclosing_at(text : Array(String), line : Int32) : {String, Int32}
        name = ""
        at = 0
        text.each_with_index do |l, i|
          break if i + 1 > line
          next unless l.matches?(DEF_LINE)
          name = l.sub(DEF_PREFIX, "").sub(DEF_END, "")
          at = i + 1
        end
        {name.empty? ? "(top-level)" : name, at}
      end

      def self.enclosing(text : Array(String), line : Int32) : String
        enclosing_at(text, line)[0]
      end

      # The first 8 hex digits of the md5 of the line's trimmed text and
      # its newline, or of nothing past the end of the file.
      def self.line_hash(text : Array(String), line : Int32) : String
        t = trimmed(text, line)
        Digest::MD5.hexdigest(t ? "#{t}\n" : "")[0, 8]
      end

      # The line hash, with `#k` added when the same trimmed text appears
      # k-1 times earlier in the same def. Identical lines in one def with
      # the same token otherwise share a key and their survivors fold into
      # one row: 1,120 survivor rows gave 1,096 keys over the e2962e7c
      # run. The first occurrence keeps the bare hash, so every key that
      # was already unique is unchanged.
      def self.key_hash(text : Array(String), line : Int32) : String
        h = line_hash(text, line)
        t = trimmed(text, line)
        return h if t.nil?
        from = {enclosing_at(text, line)[1], 1}.max
        k = (from..line).count { |i| trimmed(text, i) == t }
        k > 1 ? "#{h}##{k}" : h
      end

      PREAMBLE = <<-TEXT
        # A SHORT SURVIVORS FILE IS NEVER SELF-EVIDENTLY GOOD NEWS.
        # Every known failure mode of this oracle produces FEWER survivors --
        # an unrestored tree, a baseline whose run never happened, a baseline
        # missing a failure it should hold. Three mechanisms, one direction,
        # exit status 0 in all three. A run with suspiciously few survivors is
        # a SUSPECT run, not a good result. The reverse needs no such
        # suspicion: nothing here is known to invent a survivor.
        #
        # EVERY ROW IS AN ADDRESS, AND AN ADDRESS IS A PROMISE.
        # A rate over strata survives a drifted site -- a mutant applied to a
        # different line of the same file with the same operator is still a
        # legitimate member of that stratum. A SURVIVORS FILE DOES NOT: its
        # whole content is a file:line pointing a reader at code to go and
        # look at, and a drifted one is internally consistent, sums correctly,
        # and sends every reader to the wrong line.
        #
        # So this file rests on TWO guarantees and names both:
        #   1. the runner asserting the sites file and the worktree agree --
        #      identity, not shape. Shape is one-file-dirty plus one-added
        #      one-deleted, and a DRIFTED SITE SATISFIES ALL OF IT.
        #   2. this writer checking, at record time, that each named line
        #      still holds its operator token.
        #
        # (2) is a BACKSTOP and not a substitute: it cannot catch a drift that
        # lands on a line carrying the same token. A survivors file produced by
        # a runner without (1) is not recoverable afterwards, which is why the
        # dependency is written here rather than assumed.
        #
        TEXT
    end
  end
end
