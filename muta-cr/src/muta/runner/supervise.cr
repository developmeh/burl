require "./refusal"
require "./outcome"

module Muta
  module Runner
    # Which way the memory cap is enforced. `Scope` asks the kernel,
    # through a transient systemd scope with `MemoryMax`; `Sampled` reads
    # the group's memory every few seconds and kills over the cap, and
    # can overshoot by what the run allocates between two samples.
    enum MemArm
      Scope
      Sampled
    end

    # The limits one run is held to. A `mem_max_mb` of 0 turns the cap off.
    record Limits,
      deadline : Time::Span = 1800.seconds,
      mem_max_mb : Int64 = 8192_i64,
      mem_every : Time::Span = 2.seconds,
      arm : MemArm = MemArm::Sampled,
      grace : Time::Span = 2.seconds

    # Runs one command in a process group of its own, under a wall-clock
    # deadline and a memory cap, with its output in a log.
    #
    # `run` answers the command's exit status (128 + N for a death by
    # signal N, as a shell reports it), or DID_NOT_FINISH when a limit
    # fired. Which limit, and what the processes were doing, is in the
    # readings file; `memory.tsv` beside it holds the memory sampled
    # while the command ran, because a killed process leaves no `/proc`
    # entry to ask afterwards.
    class Supervised
      DID_NOT_FINISH = 124

      # Sets the command's OOM score before it starts anything, so every
      # process it starts inherits it and the kernel's OOM killer takes
      # the run before the rest of the box. Raising one's own score needs
      # no privilege, and a box that refuses the write still runs the
      # command.
      OOM_WRAP = ["sh", "-c", %(echo 1000 > /proc/self/oom_score_adj 2>/dev/null; exec "$@"), "sh"]

      property setsid : Array(String) = ["setsid"]
      property systemd_run : Array(String) = ["systemd-run"]
      property stderr : IO = STDERR
      # How long one pass of the watch loop waits. The deadline is read
      # off the clock, so this sets only how late a limit can be noticed.
      property tick : Time::Span = 250.milliseconds
      # Called once per pass. A spec uses it to make a pass cost more, as
      # a contended box does.
      property on_tick : Proc(Nil)? = nil
      # The file the scope arm reads the kernel's kill count from, once
      # the command has ended. nil is the scope's own `memory.events`,
      # which only the scope can name.
      property events_file : String? = nil

      def initialize(@limits : Limits)
      end

      def run(argv : Array(String), *, chdir : String, env : Hash(String, String)?, log : String,
              readings : String) : Int32
        memory = File.join(File.dirname(readings), "memory.tsv")
        started = Time.utc.to_unix
        write_memory(memory, started, 0_i64, nil, 0_i64, 0.0, [] of Int64)

        process = File.open(log, "w") do |sink|
          cmd = command(argv, readings + ".events")
          Process.new(cmd[0], cmd[1..], env: env, clear_env: !env.nil?, chdir: chdir,
            input: Process::Redirect::Close, output: sink, error: sink)
        end
        # The group is numbered by the child's pid once the child has
        # called setsid(), and until then the child is in THIS process's
        # group. So no group is ever read and signalled: every signal goes
        # to `pid` or to `-pid`, through `signal_group`.
        pid = process.pid.to_i64
        done = Channel(Process::Status).new(1)
        spawn { done.send(process.wait) }

        case fired = watch(pid, done, memory, started)
        in Process::Status then ended(shell_status(fired), readings, memory)
        in Fired           then stop(pid, done, fired, readings, memory)
        end
      end

      # A limit that fired, in the words the readings open with.
      private record Fired, why : String, capped : Bool

      # Watches the command until it ends or a limit fires, sampling the
      # group's memory every `mem_every`. The deadline is counted on the
      # clock and never in passes: a pass costs more than `tick` on a
      # contended box.
      private def watch(pid : Int64, done : Channel(Process::Status), memory : String,
                        started : Int64) : Process::Status | Fired
        t0 = Time.instant
        sampled_at = -@limits.mem_every
        peak = 0_i64
        peak_at = nil.as(Float64?)
        cap_kb = @limits.mem_max_mb * 1024
        loop do
          select
          when status = done.receive
            return status
          when timeout(@tick)
          end
          @on_tick.try &.call
          now = Time.instant - t0
          if now >= @limits.deadline
            return Fired.new("deadline #{@limits.deadline.total_seconds.to_i}s expired", false)
          end
          next unless now - sampled_at >= @limits.mem_every
          sampled_at = now
          pids = Supervised.group_pids(pid)
          kb = Supervised.memory_kb(pids)
          if kb > peak
            peak = kb
            peak_at = now.total_seconds
          end
          write_memory(memory, started, peak, peak_at, kb, now.total_seconds, pids)
          if cap_kb > 0 && kb > cap_kb
            return Fired.new("memory cap #{@limits.mem_max_mb} MiB exceeded: #{kb // 1024} MiB rss+swap " \
                             "at #{now.total_seconds.to_i}s", true)
          end
        end
      end

      # Ends the group after a limit fired, and answers DID_NOT_FINISH.
      private def stop(pid : Int64, done : Channel(Process::Status), fired : Fired, readings : String,
                       memory : String) : Int32
        if fired.capped
          # Over the cap the kill comes first. Sampling a contended box
          # before killing let a run found at 521 MiB reach 2,296 MiB
          # (lenovo-server, 2026-10, the bash runner). What the row needs
          # is already in memory.tsv.
          signal_group(Signal::KILL, pid)
          done.receive
          File.write(readings, "# #{fired.why}; killed at once, nothing sampled after\n#{Outcome.memory_line(memory)}\n")
          return DID_NOT_FINISH
        end
        # The readings come before the kill: a killed process has no
        # `/proc` entry, and its CPU use against the clock is what tells a
        # mutant that spins from a box that is merely slow.
        File.write(readings, Supervised.readings(pid, fired.why, memory))
        signal_group(Signal::TERM, pid)
        select
        when done.receive
        when timeout(@limits.grace)
          signal_group(Signal::KILL, pid)
          done.receive
        end
        # A member that ignored TERM outlives the leader; KILL is not
        # ignorable, and the group number is still this run's.
        LibC.kill(-pid, Signal::KILL.value)
        DID_NOT_FINISH
      end

      # Runs the command inside the scope and, when it has ended, copies
      # the scope's `memory.events` to the file named first. The kernel
      # kills one process of the scope, not the scope, so the command's
      # own status says only that something died; `oom_kill` in that file
      # says the cap did it. The scope is removed with its last process,
      # so the count is read from inside, before this shell exits. That
      # needs the scope's `OOMPolicy=continue`: under systemd's default,
      # `stop`, the manager answers the kernel's kill by sending TERM to
      # the whole scope, this shell included, and the run ends 143
      # before the count is copied.
      SCOPE_WRAP = ["sh", "-c", <<-SH]
        events="$1"; from="$2"; shift 2
        "$@"; rc=$?
        [ -n "$from" ] || from="/sys/fs/cgroup$(sed -n 's/^0:://p' /proc/self/cgroup)/memory.events"
        cat "$from" > "$events" 2>/dev/null
        exit "$rc"
        SH

      # The command as it is started: in a session of its own, at OOM
      # score 1000, and under the kernel's cap when the scope arm is on.
      def command(argv : Array(String), events : String = "/dev/null") : Array(String)
        inner = argv
        if scope?
          inner = @systemd_run + ["--user", "--scope", "--quiet", "--collect",
                                  "-p", "MemoryMax=#{@limits.mem_max_mb}M", "-p", "MemorySwapMax=0", "-p", "OOMPolicy=continue", "--"] +
                  SCOPE_WRAP + ["sh", events, @events_file || ""] + argv
        end
        @setsid + OOM_WRAP + inner
      end

      private def scope? : Bool
        @limits.arm.scope? && @limits.mem_max_mb > 0
      end

      # A command that ended by itself. Under the scope arm a kernel kill
      # for the cap is a limit that fired, the same answer the sampled
      # arm gives, and never a crash of the mutant's own.
      private def ended(rc : Int32, readings : String, memory : String) : Int32
        return rc unless scope?
        kills = oom_kills(readings + ".events")
        return rc if kills == 0
        File.write(readings, "# memory cap #{@limits.mem_max_mb} MiB exceeded: the kernel killed #{kills} " \
                             "process(es) in the run's scope (memory.events oom_kill); nothing sampled after\n" \
                             "#{Outcome.memory_line(memory)}\n")
        DID_NOT_FINISH
      end

      # Signals the group `run` made, and never any other. A child that
      # is not yet the leader of its own group has not called setsid(),
      # and the group it is in is the caller's. So this waits for it, at
      # most 20 reads 0.1 s apart, and past that signals the child alone
      # and says so. A child that is gone has been reaped; its group
      # outlives it while any member is alive, and the number is not
      # reused in the seconds this takes, so `-pid` is this run's group
      # or nobody's.
      def signal_group(sig : Signal, pid : Int64) : Nil
        group = Supervised.pgid(pid)
        20.times do
          break if group.nil? || group == pid
          sleep 100.milliseconds
          group = Supervised.pgid(pid)
        end
        if group.nil? || group == pid
          LibC.kill(-pid, sig.value)
        else
          @stderr.puts "muta-cr: pid #{pid} is not in its own process group after 2 s (it is in #{group}); signalling it alone, never group #{group}"
          LibC.kill(pid, sig.value)
        end
      end

      # Whether a user systemd answers a transient scope. Without one the
      # kernel arm cannot run and the sampled arm is the cap.
      def self.scope_available?(systemd_run : Array(String) = ["systemd-run"]) : Bool
        Process.run(systemd_run[0], systemd_run[1..] + ["--user", "--scope", "--quiet", "--collect", "--", "true"],
          output: Process::Redirect::Close, error: Process::Redirect::Close).success?
      rescue File::Error | IO::Error
        false
      end

      def self.pgid(pid : Int64) : Int64?
        g = LibC.getpgid(pid)
        g < 0 ? nil : g.to_i64
      end

      # Every pid in a process group, read from `/proc/*/stat` in this
      # process: no fork, so it stays cheap on a box that is out of
      # memory, which is when it runs.
      def self.group_pids(group : Int64) : Array(Int64)
        pids = [] of Int64
        Dir.each_child("/proc") do |name|
          pid = name.to_i64? || next
          fields = stat_fields(pid) || next
          pids << pid if fields[2]?.try(&.to_i64?) == group
        end
        pids.sort!
      rescue File::Error
        [] of Int64
      end

      # The fields of `/proc/<pid>/stat` after the command name, which is
      # in parentheses and may hold spaces: [0] is the state, [2] the
      # process group, [11] utime, [12] stime, [19] the start time.
      def self.stat_fields(pid : Int64) : Array(String)?
        line = File.read("/proc/#{pid}/stat")
        close = line.rindex(')') || return nil
        line[close + 2..].split(' ')
      rescue File::Error | IO::Error
        nil
      end

      # Resident plus swapped memory of the pids, in KiB. Swap counts,
      # because resident size alone reads a process being paged out as
      # one getting smaller.
      def self.memory_kb(pids : Array(Int64)) : Int64
        pids.sum(0_i64) do |pid|
          kb = 0_i64
          begin
            File.each_line("/proc/#{pid}/status") do |l|
              kb += l.split[1].to_i64 if l.starts_with?("VmRSS:") || l.starts_with?("VmSwap:")
            end
          rescue File::Error | IO::Error | IndexError | ArgumentError
          end
          kb
        end
      end

      # What each process of the group was doing when a limit fired. High
      # CPU per second of life is the mutant; low, with a kernel wait
      # channel, is the machine.
      def self.readings(group : Int64, why : String, memory : String) : String
        hz = LibC.sysconf(LibC::SC_CLK_TCK).to_f
        hz = 100.0 if hz <= 0
        uptime = File.read("/proc/uptime").split[0].to_f rescue 0.0
        String.build do |s|
          s << "# " << why << "; sampled before the kill\n"
          s << "# pid\tstate\tutime_s\tstime_s\telapsed_s\tcpu_per_s\twchan\tcomm\n"
          sampled = 0
          group_pids(group).each do |pid|
            f = stat_fields(pid) || next
            next if f.size < 20
            ut = f[11].to_f / hz
            kt = f[12].to_f / hz
            elapsed = uptime - f[19].to_f / hz
            cpu = elapsed > 0 ? (ut + kt) / elapsed : 0.0
            wchan = (File.read("/proc/#{pid}/wchan").strip rescue "?")
            comm = (File.read("/proc/#{pid}/comm").strip rescue "?")
            s << pid << '\t' << f[0] << '\t' << ut.format(decimal_places: 2) << '\t' << kt.format(decimal_places: 2)
            s << '\t' << elapsed.to_i << '\t' << cpu.format(decimal_places: 2) << '\t'
            s << (wchan.empty? ? "?" : wchan) << '\t' << comm << '\n'
            sampled += 1
          end
          # An empty sample is said, because a readings file with no rows
          # and one no sampler wrote are otherwise the same file.
          s << "# NO PIDS SAMPLED -- the limit fired with nothing in the run's process group alive.\n" if sampled == 0
          s << Outcome.memory_line(memory) << '\n'
        end
      end

      private def oom_kills(events : String) : Int64
        File.each_line(events) do |l|
          name, _, n = l.partition(' ')
          return n.to_i64? || 0_i64 if name == "oom_kill"
        end
        0_i64
      rescue File::Error | IO::Error
        0_i64
      end

      # memory.tsv is rewritten whole at each sample, so it survives the
      # death of what it describes. `started_epoch` is the window the
      # kernel log is searched in after a crash.
      private def write_memory(path : String, started : Int64, peak : Int64, peak_at : Float64?,
                               kb : Int64, at : Float64, pids : Array(Int64)) : Nil
        File.open(path, "w") do |f|
          f << "# rss+swap of the run's process group, KiB, sampled every " << @limits.mem_every.total_seconds.to_i << "s\n"
          f << "# started_epoch\t" << started << '\n'
          f << "# peak_kb\tpeak_at_s\tlast_kb\tlast_at_s\tpids\n"
          if peak_at
            f << peak << '\t' << peak_at.to_i << '\t' << kb << '\t' << at.to_i << '\t' << pids.join(' ') << '\n'
          end
        end
      end

      private def shell_status(status : Process::Status) : Int32
        return status.exit_code if status.normal_exit?
        128 + (status.exit_signal?.try(&.value) || 0)
      end
    end
  end
end
