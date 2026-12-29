require "socket"

# recvmsg and its structs are the standard library's own.
lib LibBurlMount
  fun getgid : UInt32
end

module Burl
  module Mount
    # A mounted `/dev/fuse`. Mounting is the system's `fusermount3`, which
    # runs setuid, opens the device and hands it back over a socket.
    #
    # `auto_unmount` keeps that helper waiting on the socket, so a mount
    # whose program died, however it died, is taken down.
    class FuseDevice
      class Failed < Exception
      end

      # Nothing run from it, and read-only without `--write`. Never `allow_other` or
      # `allow_root`: without them the kernel lets only the mounting user in.
      OPTIONS = "nosuid,nodev,noexec,default_permissions,auto_unmount," \
                "fsname=burl,subtype=burl-mount"

      # The requests' largest, with room: none this filesystem takes carries
      # more than a name.
      BUFFER = 128 * 1024

      getter point : String

      private def initialize(@point : String, @device : IO::FileDescriptor, @socket : UNIXSocket)
      end

      def self.fusermount : String
        {"/run/wrappers/bin/fusermount3", "/usr/bin/fusermount3", "/bin/fusermount3"}
          .find { |path| File.exists?(path) } ||
          Process.find_executable("fusermount3") ||
          raise Failed.new("fusermount3 is not installed; it is part of FUSE 3. On NixOS set " \
                           "`programs.fuse.enable = true;`, on other systems install the fuse3 package")
      end

      # Refuses a mount point that is not an empty folder of the user's own.
      def self.check_point!(point : String) : Nil
        info = File.info?(point, follow_symlinks: false)
        raise Failed.new("#{point} does not exist") unless info
        raise Failed.new("#{point} is a link") if info.symlink?
        raise Failed.new("#{point} is not a folder") unless info.directory?
        raise Failed.new("#{point} is not yours") unless info.owner_id == LibC.getuid.to_s
        raise Failed.new("#{point} is not empty") unless Dir.empty?(point)
      end

      def self.mount(point : String, *, write : Bool = false) : FuseDevice
        check_point!(point)
        ours, theirs = UNIXSocket.pair
        # The helper waits on its end with a blocking read, and inherits it.
        Socket.set_blocking(theirs.fd, true)
        LibC.fcntl(theirs.fd, LibC::F_SETFD, 0)
        options = "#{write ? "rw" : "ro"},#{OPTIONS}"
        Process.new(fusermount, ["-o", options, "--", point],
          env: {"_FUSE_COMMFD" => theirs.fd.to_s}, error: :inherit)
        theirs.close
        Socket.set_blocking(ours.fd, true)
        fd = receive_descriptor(ours.fd) || raise Failed.new("could not mount on #{point}")
        device = IO::FileDescriptor.new(fd)
        device.read_buffering = false
        device.sync = true
        new(point, device, ours)
      end

      private def self.receive_descriptor(socket : Int32) : Int32?
        byte = 0_u8
        iov = LibC::Iovec.new
        iov.iov_base = pointerof(byte).as(Void*)
        iov.iov_len = 1
        control = StaticArray(UInt64, 8).new(0_u64)
        message = LibC::Msghdr.new
        message.msg_iov = pointerof(iov)
        message.msg_iovlen = 1
        message.msg_control = control.to_unsafe.as(Void*)
        message.msg_controllen = sizeof(typeof(control))
        got = LibC.recvmsg(socket, pointerof(message), 0)
        # A control message header is 16 bytes: length, level and type.
        return nil unless got > 0 && message.msg_controllen >= 20
        (control.to_unsafe.as(UInt8*) + 16).as(Int32*).value
      end

      # Hands each request to the block and writes back what it returns,
      # until the folder is unmounted.
      def serve(& : Bytes -> Bytes?) : Nil
        buffer = Bytes.new(BUFFER)
        loop do
          size = begin
            @device.read(buffer)
          rescue ex : IO::Error
            break if ex.os_error == Errno::ENODEV
            # A request interrupted before it was read.
            next if ex.os_error.in?(Errno::ENOENT, Errno::EINTR, Errno::EAGAIN)
            raise ex
          end
          break if size == 0
          next unless reply = yield buffer[0, size]
          begin
            @device.write(reply)
          rescue ex : IO::Error
            # The caller gave up, or the folder is going.
            raise ex unless ex.os_error.in?(Errno::ENOENT, Errno::ENODEV)
          end
        end
      end

      # Takes the folder down, at once even with files still open.
      def unmount : Nil
        Process.run(self.class.fusermount, ["-u", "-z", "-q", "--", @point])
      end
    end
  end
end
