require "json"
require "./shader_trust"

module Burl
  module UI
    # The first-draw mark (plan 411, REVIEW 2247 item 4 A). ADR-0023 §5's
    # reason for asking first is a shader that never finishes, which hangs
    # the GPU and the desktop with it. Trusting a person skips the
    # question, so it is what makes a repeated freeze possible: a trusted
    # person's broken shader would freeze burl on every open.
    #
    # So, before burl draws a shader whose source has never finished a
    # frame on this machine, it writes a mark naming it, beside the trust
    # store, and clears the mark once the frame is done (`#settle!`). A
    # mark still there when burl starts means burl died while drawing that
    # shader: `.recover!` stops it in the store (`Store#stop!`), and the
    # strip says so. A bad shader costs one crash, not one per open.
    #
    # It covers every shader, signed or allowed with Enable. It cannot
    # catch a shader that hangs only later, after it has finished a frame
    # once (accepted, item 4). Burl's own built-in stickers are not
    # marked: they are burl's code, not the file's.
    class FirstDraw
      # One shader being drawn for the first time: the file, the source's
      # content hash, and its name for the strip.
      record Mark, file : String, hash : String, name : String do
        include JSON::Serializable
      end

      getter path : String

      # `trust_path` is the store's; the mark lives beside it, so a
      # harness that isolates one isolates both.
      def initialize(trust_path : String)
        @path = "#{trust_path}.drawing"
        @pending = [] of Mark
      end

      # Whether a mark is waiting to be cleared this frame.
      def pending? : Bool
        !@pending.empty?
      end

      # Called as a shader's program is handed to a draw. Writes the mark
      # unless this source has finished a frame here before, or is
      # already marked this frame. Written through and synced, so it is on
      # disk before the GPU is asked: the hang it is for may never return.
      def mark!(store : ShaderTrust::Store, file : String, hash : String, name : String) : Nil
        return if store.drawn?(hash)
        return if @pending.any? { |m| m.hash == hash && m.file == file }
        @pending << Mark.new(file, hash, name)
        write!
      rescue ex : File::Error | IO::Error
        # A mark that cannot be written guards nothing, and saying so every
        # frame helps no one; the draw goes on, as it did before the mark.
        STDERR.puts "burl: could not write the first-draw mark #{@path} (#{ex.message})"
      end

      # The frame finished: every shader marked in it has drawn once, so it
      # is recorded as drawn and the mark is cleared.
      def settle!(store : ShaderTrust::Store, trust_path : String) : Nil
        return if @pending.empty?
        store.drawn!(@pending.map(&.hash))
        begin
          store.save(trust_path)
        rescue ex : File::Error | IO::Error
          STDERR.puts "burl: could not record drawn shaders (#{ex.message})"
        end
        @pending.clear
        File.delete?(@path)
      rescue ex : File::Error
        STDERR.puts "burl: could not clear the first-draw mark #{@path} (#{ex.message})"
      end

      # At start: a mark left behind names the shaders burl was drawing
      # when it died. Each is stopped in its file, and the mark is
      # removed so the next start does not stop them again. A mark that
      # cannot be read stops nothing.
      def self.recover!(store : ShaderTrust::Store, trust_path : String) : Array(Mark)
        path = "#{trust_path}.drawing"
        return [] of Mark unless File.exists?(path)
        marks = begin
          Array(Mark).from_json(File.read(path))
        rescue JSON::ParseException | File::Error | IO::Error
          [] of Mark
        end
        marks.each { |m| store.stop!(m.file, m.hash) }
        unless marks.empty?
          begin
            store.save(trust_path)
          rescue ex : File::Error | IO::Error
            STDERR.puts "burl: could not record a stopped shader (#{ex.message})"
          end
        end
        File.delete?(path)
        marks
      end

      private def write! : Nil
        dir = File.dirname(@path)
        Dir.mkdir_p(dir) unless Dir.exists?(dir)
        File.open(@path, "w") do |io|
          io.print(@pending.to_json)
          io.flush
          io.fsync
        end
      end
    end
  end
end
