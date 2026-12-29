require "digest/sha256"
require "json"

module Burl
  module Mount
    # What each program was given of each note, kept over a restart so that a
    # save can be compared with what that program has on its screen.
    #
    # A version is named by its hash and a digest of its text. Text is stored
    # in one case: a save that the note merged differently, whose text is then
    # in no version of the note.
    #
    # One file for a notebook, for its owner alone, appended to at each change
    # and rewritten now and then. A missing file means nothing was recorded. A
    # file that cannot be trusted means that processes already running are not
    # known, which is not the same: they may have been given something.
    #
    # Unlike the read log, this file is read back to decide what a save does.
    class Given
      CAP        = 8 * 1024 * 1024
      SAVED_KEPT = 7.days
      # A record file is rewritten once it has grown by this much.
      SLACK = 512 * 1024

      STABLE_ID = /\A[0-9a-f]{32}\z/
      HASH      = /\A[0-9a-f]{64}\z/

      # A process: its id and its start time in clock ticks since boot, which
      # tells it from a later one with the same number.
      record Owner, pid : UInt32, start : UInt64

      # One line of a text, under the note line's id or nil for a new one.
      alias Line = {String?, String}

      # One version of a note. `seq` orders what a process was given.
      record Version, hash : String, digest : String, seq : Int64

      # Text a program saved that no version of the note holds.
      record Apart, lines : Array(Line), seq : Int64, at : Time

      # What one process was given of one note since its last save. `lost`
      # means part of it is gone, so it cannot all be compared.
      record Seen, versions : Array(Version), apart : Apart?, lost : Bool do
        def self.empty : Seen
          new(([] of Version), nil, false)
        end
      end

      # Nothing was given to this process.
      record Nothing
      # What this process was given cannot be known.
      record Unknown

      class Unreadable < Exception
      end

      def self.digest(text : String) : String
        Digest::SHA256.hexdigest(text)
      end

      # The file for the notebook at `notebook`, in `dir`.
      def self.path(dir : String, notebook : String) : String
        File.join(dir, "mount-given-#{digest(File.realpath(notebook))[0, 16]}.jsonl")
      end

      # Ticks since boot, in the unit of a process's start time.
      def self.ticks_now : UInt64
        uptime = File.read("/proc/uptime").split[0].to_f
        (uptime * LibC.sysconf(LibC::SC_CLK_TCK)).to_u64
      end

      @seen = {} of {UInt32, UInt64, String} => Seen
      @unknown_before = 0_u64
      @seq = 0_i64
      @size = 0_i64
      @rewritten_size = 0_i64

      def initialize(@path : String, *, @boot : String, @alive : Owner -> Bool,
                     @cap : Int32 = CAP, ticks : UInt64 = Given.ticks_now,
                     now : Time = Time.utc)
        Dir.mkdir_p(File.dirname(@path), 0o700)
        begin
          load
        rescue
          @seen.clear
          @unknown_before = ticks
        end
        rewrite(now)
      end

      def of(owner : Owner, note : String) : Seen | Nothing | Unknown
        return Unknown.new if owner.pid == 0 || owner.start == 0
        @seen[{owner.pid, owner.start, note}]? ||
          (owner.start <= @unknown_before ? Unknown.new : Nothing.new)
      end

      # The process opened this version for reading.
      def given(owner : Owner, note : String, hash : String, digest : String, now : Time = Time.utc) : Nil
        record(owner, note, "given", now) { |json| pair(json, hash, digest) }
      end

      # The process saved, and its text is this version of the note: all it
      # was given before is behind it.
      def saved(owner : Owner, note : String, hash : String, digest : String, now : Time = Time.utc) : Nil
        record(owner, note, "clean", now) { |json| pair(json, hash, digest) }
      end

      # The process saved, and the note merged it differently, so its text is
      # kept here.
      def saved_apart(owner : Owner, note : String, lines : Array(Line), now : Time = Time.utc) : Nil
        record(owner, note, "apart", now) do |json|
          json.array do
            lines.each { |(id, text)| json.array { id ? json.string(id) : json.null; json.string(text) } }
          end
        end
      end

      def lost(owner : Owner, note : String, now : Time = Time.utc) : Nil
        record(owner, note, "lost", now, &.bool(true))
      end

      # A save was written and could not be recorded: what the process holds is
      # not known from now on. The file is cut inside its last line, which a full
      # disk allows, so a later mount trusts none of it for a running process.
      def forget(owner : Owner, note : String) : Nil
        return if owner.pid == 0 || owner.start == 0
        key = {owner.pid, owner.start, note}
        held = @seen[key]? || Seen.empty
        @seen[key] = Seen.new(held.versions, nil, true)
        File.open(@path, "r+") do |file|
          size = file.info.size
          file.truncate(size - 1) if size > 0
        end
      rescue File::Error | IO::Error
      end

      private def pair(json : JSON::Builder, hash : String, digest : String) : Nil
        json.array { json.string(hash); json.string(digest) }
      end

      # Appends one change and applies it. The line is written whole or not at
      # all, and a failure raises, so an open that cannot be recorded can be
      # refused.
      private def record(owner : Owner, note : String, kind : String, now : Time, & : JSON::Builder ->) : Nil
        # A process that cannot be named is Unknown whatever it was given.
        return if owner.pid == 0 || owner.start == 0
        line = JSON.build do |json|
          json.object do
            json.field "pid", owner.pid
            json.field "start", owner.start
            json.field "note", note
            json.field "at", now.to_rfc3339
            json.field(kind) { yield json }
          end
        end
        append(line)
        apply(JSON.parse(line))
        rewrite(now) if @size > @cap || @size > @rewritten_size * 2 + SLACK
      end

      private def append(line : String) : Nil
        File.open(@path, "a", perm: File::Permissions.new(0o600)) do |file|
          file.sync = true
          before = file.info.size
          begin
            file.write("#{line}\n".to_slice)
          rescue ex : IO::Error
            file.truncate(before)
            raise ex
          end
          @size = before.to_i64 + line.bytesize + 1
        end
      end

      private def load : Nil
        return unless File.exists?(@path)
        text = File.read(@path)
        raise Unreadable.new("cut short") unless text.ends_with?('\n') && text.valid_encoding?
        lines = text.split('\n')
        lines.pop
        head = JSON.parse(lines.shift)
        raise Unreadable.new("another format") unless head["format"].as_i == 1
        # Another boot's processes are all gone.
        return unless head["boot"].as_s == @boot
        @unknown_before = head["unknown_before"].as_i64.to_u64
        lines.each { |line| apply(JSON.parse(line)) }
      end

      private def apply(row : JSON::Any) : Nil
        pid = row["pid"].as_i64.to_u32
        start = row["start"].as_i64.to_u64
        note = row["note"].as_s
        at = Time.parse_rfc3339(row["at"].as_s)
        raise Unreadable.new("not a process or a note") unless pid > 0 && start > 0 && note.matches?(STABLE_ID)
        key = {pid, start, note}
        held = @seen[key]? || Seen.empty
        seq = (@seq += 1)
        @seen[key] =
          if value = row["given"]?
            version = version_of(value, seq)
            kept = held.versions.reject { |v| v.hash == version.hash && v.digest == version.digest }
            Seen.new(kept + [version], held.apart, held.lost)
          elsif value = row["clean"]?
            Seen.new([version_of(value, seq)], nil, false)
          elsif value = row["apart"]?
            Seen.new(([] of Version), Apart.new(lines_of(value), seq, at), false)
          elsif row["lost"]?
            Seen.new(held.versions, nil, true)
          else
            raise Unreadable.new("not a change burl-mount writes")
          end
      end

      private def version_of(value : JSON::Any, seq : Int64) : Version
        hash = value[0].as_s
        digest = value[1].as_s
        raise Unreadable.new("not a version") unless hash.matches?(HASH) && digest.matches?(HASH)
        Version.new(hash, digest, seq)
      end

      private def lines_of(value : JSON::Any) : Array(Line)
        value.as_a.map do |row|
          id = row[0].as_s?
          raise Unreadable.new("not a line id") if id && !id.matches?(STABLE_ID)
          {id, row[1].as_s}
        end
      end

      # The file again from memory: without ended processes, without saved
      # text past its time, and under the ceiling. The oldest records go
      # first, and a process that lost one is not known from then on.
      private def rewrite(now : Time) : Nil
        @seen.reject! { |(pid, start, _), _| !@alive.call(Owner.new(pid, start)) }
        @seen.each do |key, seen|
          apart = seen.apart
          @seen[key] = Seen.new(seen.versions, nil, true) if apart && apart.at < now - SAVED_KEPT
        end
        entries = @seen.to_a.sort_by { |(_, seen)| newest(seen) }
        blocks = entries.map { |(key, seen)| {key, rows(key, seen, now)} }
        total = blocks.sum { |(_, rows)| rows.bytesize }
        # Past the ceiling the file is cut to half, so the next open does not
        # write all of it again. The newest record stays if it fits at all.
        if total > @cap
          while total > @cap || (total > @cap // 2 && blocks.size > 1)
            key, rows = blocks.shift
            total -= rows.bytesize
            @seen.delete(key)
            @unknown_before = {@unknown_before, key[1]}.max
          end
        end
        head = JSON.build do |json|
          json.object do
            json.field "format", 1
            json.field "boot", @boot
            json.field "unknown_before", @unknown_before
          end
        end
        temp = "#{@path}.new"
        File.open(temp, "w", perm: File::Permissions.new(0o600)) do |file|
          file.chmod(0o600)
          file << head << '\n'
          blocks.each { |(_, rows)| file << rows }
        end
        File.rename(temp, @path)
        @size = File.size(@path).to_i64
        @rewritten_size = @size
      end

      private def newest(seen : Seen) : Int64
        {seen.versions.last?.try(&.seq) || 0_i64, seen.apart.try(&.seq) || 0_i64}.max
      end

      # One record as the changes that make it again, oldest first.
      private def rows(key : {UInt32, UInt64, String}, seen : Seen, now : Time) : String
        pid, start, note = key
        row = ->(kind : String, at : Time, value : JSON::Builder ->) do
          JSON.build do |json|
            json.object do
              json.field "pid", pid
              json.field "start", start
              json.field "note", note
              json.field "at", at.to_rfc3339
              json.field(kind) { value.call(json) }
            end
          end + "\n"
        end
        String.build do |io|
          if apart = seen.apart
            io << row.call("apart", apart.at, ->(json : JSON::Builder) do
              json.array do
                said = apart.lines
                said.each { |(id, text)| json.array { id ? json.string(id) : json.null; json.string(text) } }
              end
            end)
          end
          seen.versions.each do |version|
            io << row.call("given", now, ->(json : JSON::Builder) { pair(json, version.hash, version.digest) })
          end
          io << row.call("lost", now, ->(json : JSON::Builder) { json.bool(true) }) if seen.lost
        end
      end
    end
  end
end
