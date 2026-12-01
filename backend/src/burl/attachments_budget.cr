require "./attachments"

module Burl
  class Attachments
    # What one read of a tier-2 file may hand back, counted down as its
    # chunks are inflated. `files.size_raw` is the file's own word for its
    # length, and a deflate stream does not have to agree with it: zlib
    # reaches about 1000:1, so a few megabytes stored can inflate to
    # gigabytes in the reader's memory (security pass 4, F1). Each chunk is
    # also held to `CHUNK_BYTES`, the most `#chunk` ever writes, so one
    # chunk cannot spend the whole budget before the total is checked.
    #
    # A stored chunk is not inflated and is yielded as it is: its size is
    # the size of the row the reader already holds.
    class ChunkBudget
      def initialize(@left : Int64)
      end

      def take(data : Bytes, codec : String, & : Bytes ->) : Nil
        return yield(data) unless codec == "deflate"
        Attachments.inflate_stream(data, Math.min(CHUNK_BYTES.to_i64, @left)) do |slice|
          @left -= slice.size
          yield slice
        end
      end
    end
  end
end
