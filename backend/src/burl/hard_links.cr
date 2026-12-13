module Burl
  # How link(2) says a filesystem has no hard links. Linux uses EPERM or
  # EOPNOTSUPP (95), and some FUSE mounts ENOSYS. macOS says ENOTSUP
  # (45), a different number from its EOPNOTSUPP (102), and Crystal's
  # `Errno` has no member for it, so it is built from `LibC` there
  # (read off Crystal 1.21.0's `lib_c` darwin errno.cr). The darwin arm
  # is type-checked by cross-compiling to aarch64-apple-darwin, which
  # burl-support ran on 2026-10-30. No spec runs it, and nothing here
  # has measured what macOS's link(2) returns.
  module HardLinks
    MISSING = {% if flag?(:darwin) %}
                [Errno::EPERM, Errno::EOPNOTSUPP, Errno::ENOSYS, Errno.new(LibC::ENOTSUP)]
              {% else %}
                [Errno::EPERM, Errno::EOPNOTSUPP, Errno::ENOSYS]
              {% end %}

    # Whether `ex`, raised by `File.link`, says the filesystem has none.
    def self.missing?(ex : File::Error) : Bool
      ex.os_error.in?(MISSING)
    end
  end
end
