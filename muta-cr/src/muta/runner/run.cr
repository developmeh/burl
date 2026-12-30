require "file_utils"
require "./refusal"
require "./cache"
require "./tree"
require "./entry"
require "./supervise"
require "./outcome"
require "./streaks"
require "./toolchain"
require "./affine"
require "./sites_file"
require "./reap"
require "./lock"
require "./disk"
require "./progress"
require "./kept"
require "../oracle"
require "../sites"
require "../gate/results"

module Muta
  module Runner
    # One run: a sites file against a project's working tree, one results
    # row per site.
    #
    # Each mutant is applied, built, run against the spec file named
    # after its source (its affine file), and, when that does not kill it
    # and the budget allows, against the root's whole suite. The verdicts
    # are the ones the gate reads (`Gate::Results`): NOT-APPLIED, STILLBORN,
    # NO-AFFINE, AFFINE-UNUSABLE, KILLED-BY-AFFINE, AFFINE-SURVIVOR,
    # KILLED-BY-SUITE, SURVIVED, CRASHED and DID-NOT-FINISH.
    class Run
      record Options,
        project : Project,
        sites : String,
        dest : String,
        # How many affine survivors get a whole-suite run; nil is all.
        full_budget : Int32? = nil,
        limits : Limits = Limits.new,
        # The fewest testcases a root's baseline must record.
        floor : Int32 = 100,
        env : Hash(String, String) = ENV.to_h,
        stdout : IO = STDOUT,
        stderr : IO = STDERR,
        kernel_log : Outcome::KernelLog = Outcome::JOURNAL,
        # Go on from the rows an earlier run of these sites recorded.
        resume : Bool = false,
        # Stop after this many mutants, with `CHUNK_DONE` when sites remain.
        chunk : Int32? = nil,
        # The free space asked of the tree's, the output's and the cache's
        # filesystems before each mutant; 0 asks for nothing.
        min_free_mb : Int64 = 0_i64,
        free_kb : Disk::Probe = Disk::DF,
        # A baseline taken under this key is used again by a later start
        # given the same one; nil takes a baseline at every start.
        baseline_key : String? = nil,
        now : Proc(Time) = -> { Time.utc }

      # The status of a run that stopped at its `chunk` with sites still
      # to run. Not a refusal: a supervisor starts the next chunk on it,
      # and stops on any other status but 0.
      CHUNK_DONE = 18

      NOTHING_TO_RERUN = "none of its killers is an example that can be run again"

      alias Identity = {String, String}

      @toolchains = {} of String => Toolchain
      @base_ids = {} of String => Set(Identity)
      @base_cases = {} of String => Int32
      @base_rows = {} of String => Array(String)
      @baselines = {} of String => Kept::Baseline
      @usable = {} of String => Bool
      @cache = ""
      @full_left : Int32? = nil

      def initialize(@o : Options)
        @dir = @o.project.dir
        @paths = @o.project.runner_paths
        @supervised = Supervised.new(@o.limits)
        @supervised.stderr = @o.stderr
      end

      def run : Int32
        # Before anything is written, here or in the tree.
        lock = Lock.take(@dir)
        dest = File.expand_path(@o.dest)
        sites = SitesFile.read(@o.sites, @dir)
        done = Progress.recorded(dest, sites, @o.resume)
        Dir.mkdir_p(dest)
        @cache = Cache.require_private(@o.env, @o.project.refuse_cache_dirs)
        recover(dest) if @o.resume
        Tree.assert_clean(@dir, @paths, "before the baseline")
        if done.size == sites.size && !sites.empty?
          @o.stdout.puts "muta-cr: #{done.size} of #{sites.size} mutants recorded, nothing left to run"
          return 0
        end

        located = sites.map { |s| {s, @o.project.root_for(s.path, @dir)[0]} }
        roots = located.map(&.[1]).uniq!(&.name)
        tmp = File.join(dest, "tmp")
        Dir.mkdir_p(tmp)
        begin
          roots.each do |root|
            @toolchains[root.name] = Toolchain.resolve(root, @cache, tmp, @o.env)
            prepare(root, File.join(dest, "prepare-#{root.name}.log"))
            Entry.write(root)
          end
          more = loop_over(located, dest, done)
        ensure
          # On every way out, a refusal included: a guard that refuses
          # mid-mutant would otherwise leave the mutation on disk, which
          # is the state the guards exist to prevent.
          Tree.restore(@o.project.dir)
          roots.each { |root| Entry.remove(root) }
          FileUtils.rm_rf(tmp)
        end
        if more
          @o.stdout.puts "muta-cr: stopped at its chunk with sites still to run; --resume goes on"
          return CHUNK_DONE
        end
        @o.stdout.puts "muta-cr: #{sites.size} mutants, results in #{File.join(dest, "results.tsv")}"
        0
      ensure
        lock.try &.close
      end

      # What a killed run left: its spec workers, then the one file it
      # was mutating. The workers first, because restoring under a live
      # reader is not safe to continue from. They are ended whether or
      # not a mutant is on disk, because a run killed in its baseline
      # leaves a worker too. Holding the lock means no run is live on
      # this tree.
      private def recover(dest : String) : Nil
        reap
        if path = Progress.recover(dest, @dir)
          @o.stdout.puts "resume: restored #{path}, which the earlier run was mutating when it ended"
        end
      end

      # A root's `prepare` command, run once in the clean tree. It writes
      # what the root's builds generate and its checkout lacks; the files
      # it writes must be ignored by git.
      private def prepare(root : Root, log : String) : Nil
        cmd = root.prepare
        return if cmd.empty?
        status = File.open(log, "w") do |io|
          Process.run(cmd[0], cmd[1..], env: @toolchains[root.name].env, clear_env: true, chdir: root.root,
            input: Process::Redirect::Close, output: io, error: io)
        end
        return if status.success?
        raise Refusal.new("#{root.name}'s prepare command failed (#{log}):\n" \
                          "#{File.read_lines(log).last(5).join("\n")}", 15)
      rescue ex : File::Error
        raise Refusal.new("#{root.name}'s prepare command could not run: #{ex.message}", 15)
      end

      # What a mutant needs before it is applied, got when its first one
      # comes: its root's baseline, and whether its affine file compiles
      # alone. A run that is stopped and started again pays for what the
      # mutants it reaches need, not for what the whole sites file does.
      private def ready(site : Sites::Site, root : Root, dest : String) : Nil
        baseline(root, dest) unless @baselines.has_key?(root.name)
        spec = Affine.for(root, rel_to(root, site.path)) || return
        precheck(root, spec, dest) unless @usable.has_key?(key(root, spec))
      end

      # Whether an affine file compiles alone. Some do not: a spec that
      # uses a helper another spec file defines compiles only with the
      # whole directory. Asked of the unmutated tree and named, so its
      # mutants read AFFINE-UNUSABLE and not STILLBORN or killed.
      private def precheck(root : Root, spec : String, dest : String) : Nil
        log = File.join(dest, "precheck-#{root.name}-#{spec.gsub('/', '_')}.log")
        built = begin
          @toolchains[root.name].build(spec, log).built?
        rescue Refusal
          false
        end
        @usable[key(root, spec)] = built
        return if built
        why = File.read_lines(log).find(&.starts_with?("Error:")) rescue nil
        @o.stdout.puts "affine UNUSABLE: #{File.join(root.dir, spec)} -- #{why}"
      end

      # The unmutated suite of one root: the failing identities every
      # mutant is compared against, and the testcase count every
      # whole-suite run must reach. No DID-NOT-FINISH branch: a baseline
      # that hits a limit is the box, and it must stop the run.
      #
      # A baseline in which a reporter of the suite's own failed (the leak
      # guard, a busy guard) is taken once more: such a row is in its count
      # and in its rows, and every clean run after it would refuse. The
      # first is kept beside it. If the second fails one too, the run
      # refuses with 19 and nothing is dropped from the baseline: a row
      # left out could hide a failure the tree really has.
      private def take_baseline(root : Root, dest : String) : Nil
        dir = File.join(dest, "baseline-#{root.name}")
        taken = @o.now.call
        rc = @toolchains[root.name].spec(nil, dir, @supervised)
        unless (flaky = Outcome.conditional_failures(dir)).empty?
          kept = "#{dir}-first"
          FileUtils.rm_rf(kept)
          FileUtils.mv(dir, kept)
          @o.stdout.puts "baseline #{root.name}: the suite's own reporter failed (#{flaky.join("; ")}); taking it again, the first kept in #{kept}"
          taken = @o.now.call
          rc = @toolchains[root.name].spec(nil, dir, @supervised)
          unless (again = Outcome.conditional_failures(dir)).empty?
            raise Refusal.new("the #{root.name} baseline failed the suite's own reporter twice: #{again.join("; ")}. " \
                              "A baseline holding it would refuse every clean run after it; take it on a quieter machine.", 19)
          end
        end
        read_baseline(root, dir, Kept.fresh(root.name, taken))
        @o.stdout.puts "baseline #{root.name}: exit #{rc}, #{@base_ids[root.name].size} non-passing example(s)"
        Tree.assert_clean(@dir, @paths, "after the baseline")
        return unless key = @o.baseline_key
        # A failing example in a kept baseline would be left out of every
        # comparison for as long as the key holds.
        if rc == 0 && @base_ids[root.name].empty?
          Kept.keep(dir, @baselines[root.name], @base_cases[root.name], conditions(root, key))
        else
          @o.stdout.puts "baseline #{root.name}: not kept for another start, because it is not all green"
        end
      end

      private def read_baseline(root : Root, dir : String, baseline : Kept::Baseline) : Nil
        @base_cases[root.name] = Outcome.assert_ran(dir, "the #{root.name} baseline", @o.floor)
        @base_ids[root.name] = Outcome.identities(dir)
        @base_rows[root.name] = Outcome.ids(dir)
        @baselines[root.name] = baseline
      end

      private def conditions(root : Root, key : String) : Hash(String, String)
        tc = @toolchains[root.name]
        Kept.conditions(key, Tree.head(@dir), tc.compiler, root, tc.env, @o.limits)
      end

      # The root's baseline: the one an earlier start kept, or a new one.
      # Which, and why, is printed, so the log shows a key that never
      # finds its baseline.
      private def baseline(root : Root, dest : String) : Nil
        if key = @o.baseline_key
          dir = File.join(dest, "baseline-#{root.name}")
          case found = Kept.find(dir, conditions(root, key))
          in Kept::Baseline
            read_baseline(root, dir, found)
            @o.stdout.puts "baseline #{root.name}: using #{found.id} again, #{found.age(@o.now.call)} s old"
            return
          in String
            @o.stdout.puts "baseline #{root.name}: taking a new one: #{found}"
          end
        end
        take_baseline(root, dest)
      end

      # Runs every site past the recorded ones, and answers whether it
      # stopped at the chunk with sites still to run.
      #
      # The whole-suite budget goes on from what the recorded rows spent,
      # so a resumed run gives the rows an unbroken one would. The two
      # streaks start again: they refuse and never change a verdict, and
      # a run resumed after a streak's refusal must be able to go on.
      private def loop_over(located : Array({Sites::Site, Root}), dest : String,
                            done : Array(Gate::Results::Row)) : Bool
        results = File.join(dest, "results.tsv")
        crashes = CrashStreak.new
        stillborn = StillbornStreak.new
        @full_left = budget_left(dest, done)
        flags = Sites::Flags.new(@o.project.macro_flags_set, @o.project.macro_flags_unset)
        ran = 0

        located.each_with_index(1) do |(site, root), n|
          next if n <= done.size
          return true if ran == @o.chunk
          ran += 1
          Disk.require_free([@dir, dest, @cache], @o.min_free_mb, @o.free_kb, "before mutant #{n}")
          ready(site, root, dest)
          File.open(results, "w") { |f| Gate::Results.write_header(f) } if done.empty? && ran == 1
          Progress.mark(dest, n, site.path)
          budget = @full_left
          row, crash = mutant(site, root, n, dest, flags)
          if row.verdict.starts_with?("KILLED") && @baselines[root.name].reused
            if why = doubt(row, root, n, dest)
              void(row, why, root, dest)
              @full_left = budget
              row, crash = mutant(site, root, n, dest, flags)
              row = row.copy_with(recheck: "retaken")
            else
              row = row.copy_with(recheck: "passed")
            end
          end
          File.open(results, "a") { |f| Gate::Results.write_row(f, row) }

          reap
          Tree.restore(@dir)
          Tree.assert_clean(@dir, @paths, "after restoring mutant #{n}")
          Progress.clear(dest)
          # After the row is written and the tree restored, so a refusal
          # here leaves both behind whole.
          verdict = row.verdict
          tc = @toolchains[root.name]
          crashes.record(verdict, crash)
          stillborn.record(verdict) do
            tc.build(File.join(root.spec_dir, Entry::NAME), File.join(dest, "control-#{n}.log")).built?
          end
        end
        false
      end

      # Why a kill on a reused baseline does not count, or nil when it does.
      # The examples that failed are run once more on the unchanged tree:
      # something outside it may have changed since the baseline was taken,
      # and one that fails there too was not failed by the mutant. A run
      # that ends in any other way than green has not shown that, and
      # neither has one that ran none of them (the leak guard's row is no
      # example and has no line to run).
      private def doubt(row : Gate::Results::Row, root : Root, n : Int32, dest : String) : String?
        reap
        Tree.restore(@dir)
        Tree.assert_clean(@dir, @paths, "before the recheck of mutant #{n}")
        by_affine = row.verdict == "KILLED-BY-AFFINE"
        names = row.killers.map(&.name)
        only = Outcome.locations(File.join(dest, "#{by_affine ? "affine" : "full"}-#{n}"), names)
        # With no line to run, the whole suite would.
        return NOTHING_TO_RERUN if only.empty?
        dir = File.join(dest, "recheck-#{n}")
        target = by_affine ? Affine.for(root, rel_to(root, row.file)) : nil
        rc = @toolchains[root.name].spec(target, dir, @supervised, only)
        failed = Outcome.identities(dir).map(&.[1])
        return "on the unchanged tree these fail too: #{failed.sort!.join("; ")}" unless failed.empty?
        return "the run of its examples on the unchanged tree exited #{rc}" if rc != 0
        ran = Outcome.ids(dir)
        return NOTHING_TO_RERUN if names.none? { |name| ran.includes?(name.rchop(" [busy guard]")) }
        nil
      end

      # A row that does not count: written to `void.tsv` with the reason,
      # its baseline thrown away and a new one taken in its place.
      private def void(row : Gate::Results::Row, why : String, root : Root, dest : String) : Nil
        @o.stdout.puts "mutant #{row.n}: #{row.verdict} on #{row.baseline} is void: #{why}"
        File.open(File.join(dest, "void.tsv"), "a") do |f|
          f << [row.n, row.file, row.line, row.verdict, row.baseline, row.baseline_age, Gate::Results.escape(why)].join('\t') << '\n'
        end
        reap
        take_baseline(root, dest)
      end

      # The whole-suite runs still allowed; nil is no limit. A row with no
      # affine file is of a root with `affine: false`, whose suite runs the
      # budget does not count.
      private def budget_left(dest : String, done : Array(Gate::Results::Row)) : Int32?
        budget = @o.full_budget || return nil
        spent = done.count { |row| row.affine != "none" && Dir.exists?(File.join(dest, "full-#{row.n}")) }
        {budget - spent, 0}.max
      end

      # One mutant, applied, built and run: its row, and the crash file
      # of a CRASHED one. The mutation is left on disk for the caller to
      # restore.
      private def mutant(site : Sites::Site, root : Root, n : Int32, dest : String,
                         flags : Sites::Flags) : {Gate::Results::Row, String?}
        tc = @toolchains[root.name]
        rel = rel_to(root, site.path)
        affine = Affine.for(root, rel)
        started = Time.instant
        base = @baselines[root.name]
        age = base.age(@o.now.call)
        landed = apply(site, flags)
        verdict = "NOT-APPLIED"
        killers = [] of Gate::Results::Killer
        build = "-"
        crash = nil
        full_left = @full_left

        if landed == "yes"
          built = tc.build(File.join(root.spec_dir, Entry::NAME), File.join(dest, "build-#{n}.log"))
          build = built.built? ? "0" : "1"
          if built.stillborn?
            verdict = "STILLBORN"
          elsif !root.affine?
            verdict, killers, crash = suite_run(tc, root, n, dest)
          elsif affine.nil?
            verdict = "NO-AFFINE"
          elsif @usable[key(root, affine)]? != true
            verdict = "AFFINE-UNUSABLE"
          else
            dir = File.join(dest, "affine-#{n}")
            rc = tc.spec(affine, dir, @supervised)
            verdict, killers, crash = score(root, dir, rc, nil, "mutant #{n}'s affine run (#{affine})",
              "KILLED-BY-AFFINE", "AFFINE-SURVIVOR")
            if verdict == "AFFINE-SURVIVOR" && (full_left.nil? || full_left > 0)
              @full_left = full_left - 1 if full_left
              verdict, killers, crash = suite_run(tc, root, n, dest)
            end
          end
        end

        secs = (Time.instant - started).total_seconds.to_i
        row = Gate::Results::Row.new(n.to_s, site.path, site.line, site.op, site.token, landed,
          affine ? File.join(root.dir, affine) : "none", build, verdict, killers, secs.to_s,
          base.id, age.to_s)
        {row, crash}
      end

      # Runs the root's whole suite against the mutant on disk.
      private def suite_run(tc : Toolchain, root : Root, n : Int32, dest : String)
        dir = File.join(dest, "full-#{n}")
        rc = tc.spec(nil, dir, @supervised)
        score(root, dir, rc, @base_cases[root.name], "mutant #{n}'s full-suite run", "KILLED-BY-SUITE", "SURVIVED")
      end

      # The outcome before any failure is compared: a killed run and a
      # dead one both leave no JUnit, and comparing first would read
      # "nothing failed".
      private def score(root : Root, dir : String, rc : Int32, want : Int32?, what : String,
                        killed : String, survived : String) : {String, Array(Gate::Results::Killer), String?}
        case Outcome.of(dir, rc, want, what, @o.kernel_log, @base_rows[root.name])
        in .did_not_finish?
          {"DID-NOT-FINISH", [Gate::Results::Killer.new("readings", File.join(dir, "readings.tsv"))], nil}
        in .crashed?
          crash = File.join(dir, "crash.txt")
          {"CRASHED", [Gate::Results::Killer.new("readings", crash)], crash}
        in .ran?
          fresh = (Outcome.identities(dir) - @base_ids[root.name]).to_a.sort!
          killers = fresh.map { |kind, name| Gate::Results::Killer.new(kind, name) }
          {killers.empty? ? survived : killed, killers, nil}
        end
      end

      # Applies the site to its file, and answers `yes` when the edit is
      # on the site's own line and is the tree's only change, else the
      # reason.
      private def apply(site : Sites::Site, flags : Sites::Flags) : String
        path = File.join(@dir, site.path)
        before = File.read(path)
        after = begin
          Sites::Apply.apply(before, site, flags)
        rescue Sites::NotApplied
          return "NO-notfound"
        end
        File.write(path, after)
        if why = Sites::Apply.not_landed(before, after, site)
          return why
        end
        dirty = Tree.dirt(@dir, @paths).size
        dirty == 1 ? "yes" : "NO-files:#{dirty}"
      rescue ex : Sites::Unparsable
        raise Refusal.new(ex.message || "#{site.path} does not parse", 5)
      end

      # Nothing is still running out of this tree or this run's cache.
      # A precondition of restoring the tree: Crystal delivers signals
      # through its event loop, a tight loop never yields, and restoring
      # under a live reader is not safe to continue from.
      private def reap : Nil
        Reaper.reap_or_refuse([@dir, @cache])
      end

      private def rel_to(root : Root, path : String) : String
        root.dir == "." ? path : path.lchop(root.dir + "/")
      end

      private def key(root : Root, spec : String) : String
        "#{root.name}\t#{spec}"
      end
    end
  end
end
