require "digest/sha256"

module Burl
  module Mount
    # The text of saves that neither the notebook nor its write log took, one
    # file each, outside the notebook. A file is named by the note's id and the
    # time, never by a title, and only its owner can read it.
    class NotSaved
      MAX_BYTES = 16 * 1024 * 1024
      MAX_AGE   = 30.days

      STAMP = "%Y%m%dT%H%M%S%LZ"

      private record Kept, path : String, at : Time, size : Int64

      # One kept text: in a file at `path`, or in memory.
      record Text, note : String, at : Time, size : Int32, path : String?, held : Bytes? do
        def content : Bytes
          held || File.open(path.not_nil!, &.getb_to_end)
        end
      end

      # What could not be written, until the program ends.
      @held = [] of Text

      # The folder for this notebook, made when first needed.
      getter folder : String

      def initialize(dir : String, notebook : String, @said : String ->,
                     @max_bytes : Int32 = MAX_BYTES, @max_age : Time::Span = MAX_AGE)
        name = Digest::SHA256.hexdigest(notebook)[0, 16]
        @folder = File.join(dir, "mount-unsaved", name)
      end

      # Keeps `bytes` and answers their file, or nil when there was no text to
      # keep or it could not be written, which is said.
      def keep(note : String, bytes : Bytes, reason : String, now : Time = Time.utc) : String?
        return nil if bytes.all?(&.unsafe_chr.ascii_whitespace?)
        Dir.mkdir_p(@folder, 0o700)
        path = same(note, bytes) || write(note, bytes, now)
        @said.call("note #{note} was not saved: #{reason}. The text is in #{path}")
        prune(path, now)
        path
      rescue File::Error | IO::Error
        hold(note, bytes, now)
        @said.call("note #{note} was not saved: #{reason}. The text could not be written, " \
                   "and is held until unmount")
        nil
      end

      # What is kept, for the mount to show.
      def texts : Array(Text)
        written = entries.compact_map do |kept|
          next if kept.size > MAX_BYTES
          note = File.basename(kept.path)[/\A([0-9a-f]{32})-/, 1]?
          note && Text.new(note, kept.at, kept.size.to_i, kept.path, nil)
        end
        written + @held
      rescue File::Error | IO::Error
        @held.dup
      end

      # The oldest go past the ceiling, and the newest stays.
      private def hold(note : String, bytes : Bytes, now : Time) : Nil
        return if @held.any? { |text| text.note == note && text.content == bytes }
        @held << Text.new(note, now, bytes.size, nil, bytes.dup)
        while @held.size > 1 && @held.sum(&.size) > @max_bytes
          gone = @held.shift
          @said.call("a text of note #{gone.note} held in memory was dropped to make room")
        end
      end

      # Removes what is past its age, though nothing new is kept.
      def sweep(now : Time = Time.utc) : Nil
        prune("", now)
      rescue File::Error | IO::Error
      end

      private def same(note : String, bytes : Bytes) : String?
        entries.find do |kept|
          File.basename(kept.path).starts_with?("#{note}-") && kept.size == bytes.size &&
            File.open(kept.path) { |file| file.getb_to_end == bytes }
        end.try(&.path)
      end

      private def write(note : String, bytes : Bytes, now : Time) : String
        path = File.join(@folder, "#{note}-#{now.to_utc.to_s(STAMP)}.txt")
        File.open(path, "w", perm: File::Permissions.new(0o600)) do |file|
          file.chmod(0o600)
          file.write(bytes)
        end
        File.utime(now, now, path)
        path
      end

      private def entries : Array(Kept)
        return [] of Kept unless Dir.exists?(@folder)
        Dir.children(@folder).compact_map do |name|
          path = File.join(@folder, name)
          info = File.info?(path, follow_symlinks: false)
          Kept.new(path, info.modification_time, info.size.to_i64) if info && info.file?
        end.sort_by!(&.at)
      end

      # Removes what is past the age, then the oldest past the ceiling. The
      # file just answered stays whatever its size.
      private def prune(newest : String, now : Time) : Nil
        kept = entries.reject { |entry| entry.path == newest }
        total = entries.sum(&.size)
        kept.each do |entry|
          next unless entry.at < now - @max_age || total > @max_bytes
          File.delete(entry.path)
          total -= entry.size
          @said.call("removed the kept text #{entry.path}")
        end
      end
    end
  end
end
