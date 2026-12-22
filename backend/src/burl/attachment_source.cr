require "c/fcntl"

# Reading the file a person or an assistant attaches (`Attachments#add_file`).
module Burl
  class Attachments
    # The bytes of the regular file at `path`, or nil, unread, when it is
    # larger than `limit`. A file that says it is no larger and then gives
    # more is refused: some under /proc say 0 and have gigabytes to give.
    def self.regular_file_bytes(path : String, limit : Int64) : Bytes?
      # `O_NONBLOCK`, because opening a pipe nobody writes to would wait for
      # a writer. It changes nothing for a regular file. `File.open` cannot
      # ask for it on every platform.
      fd = LibC.open(path.check_no_null_byte, LibC::O_RDONLY | LibC::O_NONBLOCK | LibC::O_CLOEXEC)
      raise File::Error.from_errno("Error opening file", file: path) if fd == -1
      file = IO::FileDescriptor.new(handle: fd)
      begin
        info = file.info
        raise Refused.new("#{path} is not a regular file, so it cannot be attached") unless info.file?
        return nil if info.size > limit
        held = IO::Memory.new
        if IO.copy(file, held, limit + 1) > limit
          raise Refused.new("#{path} gives more bytes than the size it states, so it was not attached")
        end
        held.to_slice
      ensure
        file.close
      end
    end
  end
end
