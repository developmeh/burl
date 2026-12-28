require "html"
require "../oracle"
require "./suite_text"
require "./refusal"
require "./supervise"

module Muta
  module Runner
    # What a spec run amounts to, decided before any failure is compared.
    # A run that was killed and a run that died both leave no JUnit, and
    # an empty JUnit reads as "nothing failed", which is the answer a
    # green run gives.
    module Outcome
      enum Kind
        Ran
        Crashed
        DidNotFinish
      end

      # How many testcases the JUnit files in `dir` record.
      def self.testcases(dir : String) : Int32
        Dir.glob(File.join(dir, "*.xml")).sum { |f| SuiteText.read(f).scan("<testcase").size }
      end

      # `want` is the baseline's testcase count for a full-suite run, and
      # nil for a run of one spec file, which has no baseline of its own.
      # `baseline` is every testcase the baseline recorded, as
      # `classname.name`, one entry per row.
      #
      # A full-suite run records exactly the baseline's count, or it
      # crashed (a non-zero exit and fewer), or it is refused: fewer with
      # exit 0 is something no mutant explains. Crystal writes a partial
      # JUnit when an exception escapes the examples, so a floor would
      # score a run of 100 of 1,711 testcases over the examples that
      # happened to run.
      #
      # More than the baseline's count ran only when the extras are
      # failures a suite adds when something is wrong, on top of every
      # testcase the baseline recorded, and the run exited non-zero. burl
      # has two such reporters: the ui leak guard
      # (`spec/support/leak_guard.cr`), whose row is a file of its own, and
      # the backend busy guard (`spec/support/busy.cr`), whose row carries
      # the example's own file and line and ` [busy guard]` after its
      # name. Each extra is then a killer.
      #
      # A one-file run with no testcase at all is a crash whatever its
      # exit status: nothing ran to a result, so it is neither a kill nor
      # a survivor.
      def self.of(dir : String, rc : Int32, want : Int32?, what : String,
                  kernel_log : KernelLog = JOURNAL, baseline : Array(String) = [] of String) : Kind
        return Kind::DidNotFinish if rc == Supervised::DID_NOT_FINISH
        n = testcases(dir)
        if want
          return Kind::Ran if n == want
          return Kind::Ran if rc != 0 && n > want && only_failures_added?(dir, baseline)
          if rc != 0 && n < want
            write_crash(dir, rc, n, want.to_s, kernel_log)
            return Kind::Crashed
          end
        else
          return Kind::Ran if n >= 1
          write_crash(dir, rc, n, "-", kernel_log)
          return Kind::Crashed
        end
        tail = File.exists?(log = File.join(dir, "stdout.log")) ? SuiteText.lines(log).last(5).join("\n") : ""
        raise Refusal.new("#{what} exited #{rc} and recorded #{n} testcase(s) against a baseline count of #{want}. " \
                          "Neither a finished run, a failing report added to it, nor a crash explains it.\n#{tail}", 5)
      end

      # Each testcase row in `dir`'s JUnit files, as its `classname.name`
      # and whether it failed (a `<failure>` or an `<error>`).
      def self.rows(dir : String) : Array({String, Bool})
        found = [] of {String, Bool}
        each_row(dir) do |id, _tag, body|
          found << {id, !body.nil? && (body.includes?("<failure") || body.includes?("<error"))}
        end
        found
      end

      # Each row as its `classname.name`, the rest of its opening tag and
      # its body.
      private def self.each_row(dir : String, &) : Nil
        Dir.glob(File.join(dir, "*.xml")).sort!.each do |f|
          Oracle.each_testcase(SuiteText.read(f)) do |tag, body|
            classname = tag[/\bclassname="([^"]*)"/, 1]? || ""
            name = tag[/\bname="([^"]*)"/, 1]? || ""
            yield "#{classname}.#{name}", tag, body
          end
        end
      end

      # Every testcase the baseline recorded, as `classname.name`.
      def self.ids(dir : String) : Array(String)
        rows(dir).map(&.[0])
      end

      # The examples in `dir`'s JUnit files that did not pass, each as its
      # kind (`failure` for an assertion, `error` for an exception) and
      # `classname.name`. Identities and never a count: a baseline with
      # one red example makes a count read every mutant of that root as
      # killed.
      def self.identities(dir : String) : Set({String, String})
        ids = Set({String, String}).new
        Dir.glob(File.join(dir, "*.xml")).each do |file|
          Oracle.parse(SuiteText.read(file)).each do |e|
            next unless e.failing?
            ids << {e.outcome.failure? ? "failure" : "error", "#{e.classname}.#{e.name}"}
          end
        end
        ids
      end

      # Where the examples named in `names` are, as `file:line`, for a run of
      # only those. A busy-guard row carries its example's own file and line.
      def self.locations(dir : String, names : Array(String)) : Array(String)
        found = [] of String
        each_row(dir) do |id, tag, _body|
          next unless names.includes?(id)
          file = tag[/\bfile="([^"]*)"/, 1]? || next
          line = tag[/\bline="(\d+)"/, 1]? || next
          found << "#{HTML.unescape(file)}:#{line}"
        end
        found.uniq!
      end

      # The rows a reporter of the suite's own adds, as `classname.name`:
      # the ui leak guard's, under `spec/support/leak_guard.cr`, and the
      # backend busy guard's, an example's name with ` [busy guard]` after
      # it. Either can fail under load with nothing wrong in the tree.
      CONDITIONAL = /(^|\.)support\.leak_guard\.|\[busy guard\]$/

      # The failing rows in `dir`'s JUnit that a reporter of the suite's
      # own added. A baseline holding one would count it, so every clean
      # run after it would read as short.
      def self.conditional_failures(dir : String) : Array(String)
        rows(dir).compact_map { |id, failed| id if failed && id.matches?(CONDITIONAL) }
      end

      # Whether `dir`'s JUnit holds every row of `baseline`, and past them
      # only failing rows under names the baseline does not use. A name
      # the baseline used, recorded once more, is no extra: a report the
      # baseline already failed is counted in it, and reporting it twice
      # names no new killer.
      def self.only_failures_added?(dir : String, baseline : Array(String)) : Bool
        left = baseline.tally
        extra = [] of {String, Bool}
        rows(dir).each do |row|
          c = left[row[0]]? || 0
          if c > 0
            left[row[0]] = c - 1
          else
            extra << row
          end
        end
        return false unless left.values.all?(&.zero?)
        extra.all? { |id, failed| failed && !left.has_key?(id) }
      end

      # The baselines' floor. A baseline runs the unmutated tree, so it
      # has no crash to score: one that recorded too little is the box or
      # the harness, and every later comparison is against it.
      def self.assert_ran(dir : String, what : String, floor : Int32) : Int32
        n = testcases(dir)
        return n if n >= floor
        tail = File.exists?(log = File.join(dir, "stdout.log")) ? SuiteText.lines(log).last(5).join("\n") : ""
        raise Refusal.new("#{what} recorded #{n} testcase(s), fewer than the #{floor} this run must see. " \
                          "An empty or missing JUnit file reads as 'nothing failed', which is the same answer a green run gives.\n#{tail}", 5)
      end

      # What a spec binary that died prints on its way out. Crystal's
      # runtime prints the first three, the spec runner prints `Aborted!`
      # when an exception escapes the examples, and `Killed` is a shell's
      # word for a SIGKILL. A toolchain that fails to start prints none.
      SIGNATURES = /Invalid memory access|Stack overflow|Unhandled exception|Aborted!|Segmentation fault|Killed/

      # The sentences `crystal spec`'s driver prints for a spec binary
      # killed by a signal, with the signals each stands for (Crystal
      # 1.21.0, `Process::Status#description`). The driver then exits 1
      # whatever the signal was, so the sentence is the only trace of it.
      DRIVER_SAYS = /^Process (terminated abnormally$|was interrupted|hit a breakpoint|terminated because of|received and didn.t handle signal)/

      def self.driver_signal(log : String) : {String, String}?
        line = log.each_line.find(&.matches?(DRIVER_SAYS)) || return nil
        sig = case line
              when "Process terminated abnormally"                             then "ABRT|HUP|KILL|QUIT|TERM"
              when "Process was interrupted"                                   then "INT"
              when .starts_with?("Process hit a breakpoint")                   then "TRAP"
              when .ends_with?("invalid memory access")                        then "BUS|SEGV"
              when .ends_with?("invalid instruction")                          then "ILL"
              when .ends_with?("floating-point system exception")              then "FPE"
              when .starts_with?("Process received and didn't handle signal ") then line.split.last
              else                                                                  "?"
              end
        {sig, line}
      end

      # A crash's readings, in `crash.txt` beside the run. The process is
      # gone, so what is left is the exit status, the signal, how far the
      # run got, the memory sampled while it ran, the kernel's record and
      # the log's last lines.
      #
      # The signal is read from three places in turn. A death by signal N
      # reaches a shell as status 128+N. Crystal's own SIGSEGV handler
      # prints `Invalid memory access (signal 11)` and exits 11. And the
      # spec binary is a child of `crystal spec`'s driver, which reports a
      # signal as a sentence and exits 1.
      def self.write_crash(dir : String, rc : Int32, n : Int32, want : String, kernel_log : KernelLog) : Nil
        log = File.exists?(path = File.join(dir, "stdout.log")) ? SuiteText.read(path) : ""
        sig = "-"
        from = "-"
        if rc > 128
          sig = signal_name(rc - 128)
          from = "exit status"
        elsif m = log.match(/\(signal (\d+)\)/)
          sig = signal_name(m[1].to_i)
          from = "the log's (signal N)"
        elsif said = driver_signal(log)
          sig = said[0]
          from = "crystal's driver: #{said[1]}"
        end
        memory = File.join(dir, "memory.tsv")
        File.open(File.join(dir, "crash.txt"), "w") do |f|
          f << "# crashed: exit " << rc << ", signal " << sig << '\n'
          f << "# signal read from: " << from << '\n'
          f << "# testcases recorded " << n << ", baseline " << want << '\n'
          f << "# signature: " << (log.match(SIGNATURES).try(&.[0]) || "none") << '\n'
          f << memory_line(memory) << '\n'
          f << oom_line(memory, kernel_log) << '\n'
          f << "# last 20 lines of stdout.log:\n"
          f << log.lines.last(20).join("\n") << '\n'
        end
      end

      def self.signal_name(n : Int32) : String
        Signal.from_value?(n).try(&.to_s) || "?"
      end

      # Whether a crash.txt explains itself: a signal, a signature, or a
      # testcase recorded before it died. One with none of the three
      # cannot be told from the toolchain failing to start, which is not
      # the mutant at all.
      #
      # Each has to be found, not merely fail to say "none": a full disk
      # leaves the file empty or missing, and that explains nothing.
      def self.explained?(crash : String?) : Bool
        return false unless crash
        text = File.read(crash) rescue ""
        text.matches?(/^# crashed: exit \d+, signal [^-\n]/m) ||
          text.matches?(/^# signature: #{SIGNATURES}/m) ||
          text.matches?(/^# testcases recorded [1-9]/m)
      end

      # `# memory: ...` from a memory.tsv, or a line saying there was none.
      def self.memory_line(memory : String) : String
        row = File.exists?(memory) ? File.read_lines(memory).find { |l| !l.starts_with?('#') && !l.empty? } : nil
        return "# memory: not sampled (the run ended before the first sample)" unless row
        peak, at, last, last_at = row.split('\t')
        "# memory: peak #{peak.to_i64 // 1024} MiB rss+swap at #{at}s; last sample #{last.to_i64 // 1024} MiB at #{last_at}s"
      end

      # Reads the kernel log from a moment on, one line per record with a
      # unix timestamp first, or answers nil where this user may not read
      # it.
      alias KernelLog = Proc(Int64, String?)

      JOURNAL = KernelLog.new do |since|
        readable = Process.run("journalctl", ["-k", "-q", "--no-pager", "-n", "1"],
          output: Process::Redirect::Close, error: Process::Redirect::Close).success? rescue false
        if readable
          text = IO::Memory.new
          Process.run("journalctl", ["-k", "-q", "--no-pager", "-o", "short-unix", "--since=@#{since}"],
            output: text, error: Process::Redirect::Close)
          text.to_s
        end
      end

      # `# kernel: ...` -- whether the kernel log holds an OOM kill of
      # this run. Four answers, kept apart because "not this run's", "none
      # at all" and "could not look" are different findings.
      #
      # A kill counts only inside the run's window, from its start to
      # now: matching a pid over hours hands the run a neighbour's kill
      # whenever its pid number has been used before. It is this run's if
      # its pid was sampled, or if it is a `crystal-run-*` at
      # oom_score_adj 1000, which `Supervised` set: a victim that started
      # after the last sample is the fast allocator the score is for.
      def self.oom_line(memory : String, kernel_log : KernelLog, now : Int64 = Time.utc.to_unix) : String
        lines = File.exists?(memory) ? File.read_lines(memory) : [] of String
        started = lines.find(&.starts_with?("# started_epoch\t")).try(&.split('\t')[1].to_i64?)
        return "# kernel: no run window recorded; OOM not checked" unless started
        pids = lines.reject(&.starts_with?('#')).flat_map { |l| (l.split('\t')[4]? || "").split }
        log = kernel_log.call(started)
        return "# kernel: log not readable here (journalctl -k); OOM not checked" unless log
        kills = 0
        hit = nil
        log.each_line do |line|
          at = line.split(' ', 2)[0].to_f? || next
          next if at < started || at > now + 5
          m = line.match(/Killed process (\d+) \(([^)]*)\)/) || next
          kills += 1
          adj = line.match(/oom_score_adj:(-?\d+)/).try(&.[1])
          if hit.nil? && (pids.includes?(m[1]) || (m[2].starts_with?("crystal-run-") && adj == "1000"))
            hit = line.sub(/^.*kernel: /, "")
          end
        end
        if hit
          "# kernel: #{hit}"
        elsif kills > 0
          "# kernel: #{kills} OOM kill(s) in the run's window, none of this run's (not among sampled pids " \
          "#{pids.empty? ? "-" : pids.join(" ")}, and no crystal-run-* at oom_score_adj 1000)"
        else
          "# kernel: no OOM kill in the run's window"
        end
      end
    end
  end
end
