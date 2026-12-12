require "./refusal"

module Muta
  module Runner
    # Room to write, asked before each mutant.
    #
    # A write to a full disk leaves the file cut short. The file a run
    # writes most is the mutated source, and a truncated source reads as
    # a mutant the compiler refused (burl's lenovo-server baseline,
    # 2026-10: 181 GB of store growth filled the disk mid-run).
    module Disk
      # Reads the free space of the filesystem holding a path, in KiB, or
      # nil when it cannot be read.
      alias Probe = Proc(String, Int64?)

      # `df -Pk`, the one form POSIX fixes the columns of.
      DF = Probe.new do |path|
        captured = IO::Memory.new
        status = Process.run("df", ["-Pk", path], output: captured, error: Process::Redirect::Close)
        status.success? ? captured.to_s.lines.last?.try(&.split[3]?).try(&.to_i64?) : nil
      rescue File::Error
        nil
      end

      # Refuses with 17 unless each path's filesystem has `min_mb` free.
      # A size that cannot be read refuses too: a guard that cannot see
      # must not pass. `min_mb` 0 asks for nothing.
      def self.require_free(paths : Array(String), min_mb : Int64, probe : Probe, at : String) : Nil
        return if min_mb <= 0
        paths.uniq.each do |path|
          kb = probe.call(path) || unreadable(path, at)
          next if kb >= min_mb * 1024
          raise Refusal.new("#{kb // 1024} MB free on the filesystem of #{path} #{at}, under the " \
                            "#{min_mb} MB this run asks for (--min-free-mb). A write to a full disk " \
                            "leaves the file cut short", 17)
        end
      end

      private def self.unreadable(path : String, at : String) : NoReturn
        raise Refusal.new("cannot read the free space of #{path} #{at} (`df -Pk`), so nothing says " \
                          "the next write would be whole", 17)
      end
    end
  end
end
