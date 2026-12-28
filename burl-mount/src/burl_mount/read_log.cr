require "json"
require "burl-backend/burl"

module Burl
  module Mount
    # Who was given what: one line of JSON for each file opened. It holds the
    # time, the note's stable id, the version's hash, the handle, and the
    # process with its start time and short name. Never a title, text, path
    # or command line.
    #
    # A file for its owner alone, with one older file beside it (`.1`). Its
    # first line says from what time it is complete. A file that is full or
    # old takes the older one's place by being renamed, so no line is ever
    # written twice. The mount only writes it: nothing it does depends on
    # what is in it.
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

      # `max_bytes` is for the file and the older one together.
      def initialize(@path : String, *, @max_bytes : Int32 = MAX_BYTES,
                     @max_age : Time::Span = MAX_AGE, @kind : String = "reads",
                     now : Time = Time.utc)
        Dir.mkdir_p(File.dirname(@path), 0o700)
        locked { age(now) }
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
        locked do
          age(now)
          size = File.info?(@path).try(&.size) || 0_i64
          rotate(now, "size") if size + line.bytesize + 1 > @max_bytes // 2 && rows?
          append(line, now)
        end
      end

      private def older : String
        "#{@path}.1"
      end

      # Two mounts may share one log. The lock is a file of its own, since
      # the log's name moves from one file to another.
      private def locked(&)
        File.open("#{@path}.lock", "a", perm: File::Permissions.new(0o600)) do |file|
          file.flock_exclusive
          yield
        end
      end

      # A file holding rows gives way at half the age limit, and the older one
      # is removed at the limit, so no line outlives it.
      private def age(now : Time) : Nil
        if (since = complete_from(@path)) && since < now - @max_age / 2
          if rows?
            rotate(now, "age")
          else
            restate(now)
          end
        end
        if (since = complete_from(older)) && since < now - @max_age
          dropped(older, "age")
          File.delete(older)
        end
        start(now) unless complete_from(@path)
      end

      # A new first line for a file with no rows, so that the next row does not
      # land in a file already old. What it said of earlier rows stays.
      private def restate(now : Time) : Nil
        earlier = File.open(@path) { |file| file.gets.try(&.includes?(%("earlier_rows":true))) }
        File.delete(@path)
        start(now, !!earlier)
      end

      private def rotate(now : Time, reason : String) : Nil
        dropped(older, reason) if File.exists?(older)
        File.rename(@path, older)
        start(now)
      end

      private def start(now : Time, earlier : Bool = false) : Nil
        head = JSON.build do |json|
          json.object do
            json.field "complete_from", now.to_rfc3339(fraction_digits: 3)
            json.field "earlier_rows", earlier || File.exists?(older)
          end
        end
        append(head, now)
      end

      # One write, taken back if it does not all go in, so that a full disk
      # leaves no part of a line.
      private def append(line : String, now : Time) : Nil
        File.open(@path, "a", perm: File::Permissions.new(0o600)) do |file|
          file.chmod(0o600) if file.info.file?
          file.sync = true
          before = file.info.size
          begin
            file.write("#{line}\n".to_slice)
          rescue ex : IO::Error
            truncate(file, before)
            raise ex
          end
        end
      end

      private def truncate(file : File, size : Int) : Nil
        file.truncate(size)
      rescue File::Error
        # A device has no length to cut; the write's own error stands.
      end

      private def rows? : Bool
        File.open(@path) { |file| !!(file.gets && file.gets) }
      end

      # The time a file's first line names, nil for no file, an empty one or
      # one this class did not start. Only a regular file is read.
      private def complete_from(path : String) : Time?
        info = File.info?(path)
        return nil unless info && info.file? && info.size > 0
        head = File.open(path) { |file| file.gets(limit: 200) }
        return nil unless head
        since = JSON.parse(head)["complete_from"]?.try(&.as_s?)
        since && Time.parse_rfc3339(since)
      rescue ex : JSON::ParseException | Time::Format::Error
        nil
      end

      # What the size and age limits cost: how many lines, never which.
      private def dropped(path : String, reason : String) : Nil
        lines = File.read_lines(path).size - 1
        bytes = File.size(path)
        Trace.tracer.span("burl.mount.log_prune", parent: Trace.parent) do |span|
          span.attributes["burl.mount.log"] = @kind
          span.attributes["burl.mount.reason"] = reason
          span.attributes["burl.mount.lines_dropped"] = lines.to_s
          span.attributes["burl.mount.log_bytes_before"] = bytes.to_s
        end
      end
    end

    # The two read logs, with a line for every open in one or the other. A
    # program's first few opens go to `mount-reads.log`; what a search opens
    # after them goes to `mount-search-reads.log`, so that it can only push
    # out older searches.
    class ReadLogs
      FIRST_BYTES  = ReadLog::MAX_BYTES
      SEARCH_BYTES = 32 * 1024 * 1024
      # In each window: so many for one process, and so many for all.
      PER_PROCESS =  16
      PER_ALL     = 200
      WINDOW      = 60.seconds

      private record Count, since : Time, opens : Int32

      @all : Count?
      @processes = {} of {UInt32, UInt64} => Count

      def initialize(dir : String, now : Time = Time.utc)
        @first = ReadLog.new(File.join(dir, "mount-reads.log"), max_bytes: FIRST_BYTES, now: now)
        @searches = ReadLog.new(File.join(dir, "mount-search-reads.log"), max_bytes: SEARCH_BYTES,
          kind: "search", now: now)
      end

      def add(stable_id : String, version : String, handle : UInt64, caller : ReadLog::Caller,
              now : Time = Time.utc) : Nil
        log = first?(caller, now) ? @first : @searches
        log.add(stable_id, version, handle, caller, now)
      end

      # Counts an open, and whether it is one of the first. Only processes
      # within the limit for all are remembered, which bounds the table.
      private def first?(caller : ReadLog::Caller, now : Time) : Bool
        all = @all
        unless all && within?(all, now)
          all = Count.new(now, 0)
          @processes.reject! { |_, count| !within?(count, now) }
        end
        key = {caller.pid, caller.start}
        own = @processes[key]?
        own = Count.new(now, 0) unless own && within?(own, now)
        return false if own.opens >= PER_PROCESS || all.opens >= PER_ALL
        @processes[key] = Count.new(own.since, own.opens + 1)
        @all = Count.new(all.since, all.opens + 1)
        true
      end

      private def within?(count : Count, now : Time) : Bool
        count.since <= now < count.since + WINDOW
      end
    end
  end
end
