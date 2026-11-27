module Burl
  module UI
    # A GIF's frame delays (plan 1857 STAMPS S1d, ADR-0062; Paul, 2026-11-26:
    # a GIF plays its own frames). raylib 6.0 decodes the frames and throws
    # the delays away (`rtextures.c` lines 353 and 393 free them with "Frames
    # delays are discarded"), so burl reads them itself, from the file's
    # blocks, in a pass that decodes no pixels.
    #
    # **Pure, with no raylib in it**, so every shape of file is specced on
    # the host with hand-made bytes.
    #
    # A frame's delay is in the Graphic Control Extension before its image
    # (`21 F9 04 <flags> <delay lo> <delay hi> <transparent> 00`), in
    # hundredths of a second. The extension is optional, and so is a delay:
    # a frame with none, and a delay of 0 or 1, play at a tenth of a second,
    # which is what browsers do because many encoders write 0. The loop count
    # in the `NETSCAPE2.0` extension is read past and ignored: the stamp's own
    # once-or-keeps-going decides.
    module GifDelays
      DEFAULT_SECONDS = 0.1
      # A delay at or under this many hundredths plays as the default.
      TOO_FAST = 1

      # What the file holds: how many frames, and each one's delay in seconds.
      record Result, delays : Array(Float64) do
        def frames : Int32
          delays.size
        end

        def total : Float64
          delays.sum
        end
      end

      # The frames of `bytes` and their delays, or nil when it is not a GIF.
      # A file cut short yields the frames that were whole before the cut.
      def self.read(bytes : Bytes) : Result?
        return unless bytes.size >= 13
        return unless String.new(bytes[0, 3]) == "GIF"
        return unless {"87a", "89a"}.includes?(String.new(bytes[3, 3]))
        packed = bytes[10]
        pos = 13
        pos += color_table_size(packed) if packed & 0x80 != 0
        delays = [] of Float64
        pending = nil.as(Int32?)
        while pos < bytes.size
          case bytes[pos]
          when 0x21 # an extension
            label = bytes[pos + 1]? || break
            if label == 0xF9 && (bytes[pos + 2]? == 4) && pos + 7 < bytes.size
              pending = bytes[pos + 4].to_i | (bytes[pos + 5].to_i << 8)
            end
            pos = skip_sub_blocks(bytes, pos + 2) || break
          when 0x2C # an image
            return Result.new(delays) if pos + 10 >= bytes.size
            local = bytes[pos + 9]
            pos += 10
            pos += color_table_size(local) if local & 0x80 != 0
            pos += 1 # the LZW minimum code size
            ended = skip_sub_blocks(bytes, pos) || break
            delays << seconds(pending)
            pending = nil
            pos = ended
          when 0x3B # the trailer
            break
          else
            break # not a block this reader knows: stop with what is whole
          end
        end
        Result.new(delays)
      end

      # The delays to play `frames` frames with: the file's, or a tenth of a
      # second each when the file and the decoder disagree about how many
      # frames there are (an odd file, not an error).
      def self.for_frames(bytes : Bytes, frames : Int32) : Array(Float64)
        found = read(bytes)
        return found.delays if found && found.frames == frames
        Array.new(frames, DEFAULT_SECONDS)
      end

      private def self.seconds(hundredths : Int32?) : Float64
        return DEFAULT_SECONDS if hundredths.nil? || hundredths <= TOO_FAST
        hundredths / 100.0
      end

      private def self.color_table_size(packed : UInt8) : Int32
        3 * (1 << ((packed & 7) + 1))
      end

      # The position after the chain of sub-blocks that starts at `pos`
      # (each a length byte and that many bytes, ended by a zero length), or
      # nil when the file ends first.
      private def self.skip_sub_blocks(bytes : Bytes, pos : Int32) : Int32?
        loop do
          len = bytes[pos]? || return nil
          pos += 1
          return pos if len == 0
          pos += len
          return nil if pos > bytes.size
        end
      end
    end
  end
end
