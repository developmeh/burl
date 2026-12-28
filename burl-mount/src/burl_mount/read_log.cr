require "json"
require "burl-backend/burl"

module Burl
  module Mount
    # Who was given what: one line of JSON for each file opened. It holds the
    # time, the note's stable id, the version's hash, the handle, and the
    # process with its start time and short name. Never a title, text, path
    # or command line.
    #
    # A file for its owner alone, kept under a size and an age. The mount
    # only writes it: nothing it does depends on what is in it.
    class ReadLog
      MAX_BYTES = 4 * 1024 * 1024
      MAX_AGE   = 30.days

      # The process behind a request. The kernel names a thread; `pid` is its
      # process, and `start` that process's start time in clock ticks since
      # boot, which tells it from a later one with the same number.
      record Caller, pid : UInt32, start : UInt64, program : String do
        def self.of(tid : UInt32, proc : String = "/proc") : Caller
          return Caller.new(0_u32, 0_u64, "") if tid == 0
          status = File.read("#{proc}/#{tid}/status")
          pid = status[/^Tgid:\s*(\d+)/m, 1].to_u32
          stat = File.read("#{proc}/#{pid}/stat")
          # The fields after the parenthesised name, which may hold anything:
          # the state is the third field, the start time the twenty-second.
          start = stat[(stat.rindex!(')') + 1)..].split[19].to_u64
          name = File.read("#{proc}/#{pid}/comm").chomp.scrub
          Caller.new(pid, start, name.gsub { |c| c.control? ? '?' : c })
        rescue ex : IO::Error | KeyError | IndexError | ArgumentError | Enumerable::NotFoundError
          Caller.new(tid, 0_u64, "")
        end
      end

      def initialize(@path : String, @max_bytes : Int32 = MAX_BYTES,
                     @max_age : Time::Span = MAX_AGE)
        Dir.mkdir_p(File.dirname(@path), 0o700)
        locked { |file| prune(file, Time.utc) }
      end

      def add(stable_id : String, version : String, handle : UInt64, caller : Caller,
              now : Time = Time.utc) : Nil
        line = JSON.build do |json|
          json.object do
            json.field "t", now.to_rfc3339(fraction_digits: 3)
            json.field "note", stable_id
            json.field "version", version
            json.field "handle", handle
            json.field "pid", caller.pid
            json.field "start", caller.start
            json.field "program", caller.program
          end
        end
        locked do |file|
          prune(file, now) if file.size + line.bytesize + 1 > @max_bytes
          file.seek(0, IO::Seek::End)
          file << line << '\n'
          file.flush
        end
      end

      # Two mounts may share one log.
      private def locked(&)
        File.open(@path, "a+", perm: File::Permissions.new(0o600)) do |file|
          file.chmod(0o600)
          file.flock_exclusive
          yield file
        end
      end

      # Drops the lines past their age, then the oldest until half the room
      # is free.
      private def prune(file : File, now : Time) : Nil
        file.rewind
        lines = file.gets_to_end.lines
        kept = lines.reject { |line| older?(line, now - @max_age) }
        size = kept.sum(0) { |line| line.bytesize + 1 }
        room = size > @max_bytes // 2 ? @max_bytes // 2 : @max_bytes
        first = 0
        while size > room && first < kept.size
          size -= kept[first].bytesize + 1
          first += 1
        end
        kept = kept[first..]
        return if kept.size == lines.size
        # What the size and age limits cost: how many lines, never which.
        Trace.tracer.span("burl.mount.log_prune", parent: Trace.parent) do |span|
          span.attributes["burl.mount.lines_kept"] = kept.size.to_s
          span.attributes["burl.mount.lines_dropped"] = (lines.size - kept.size).to_s
          span.attributes["burl.mount.log_bytes_before"] = file.size.to_s
        end
        file.truncate(0)
        kept.each { |line| file << line << '\n' }
        file.flush
      end

      private def older?(line : String, than : Time) : Bool
        time = JSON.parse(line)["t"]?.try(&.as_s?)
        !time || Time.parse_rfc3339(time) < than
      rescue ex : JSON::ParseException | Time::Format::Error
        true
      end
    end
  end
end
