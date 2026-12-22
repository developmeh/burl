require "random/secure"
require "../hard_links"

module Burl
  module Serve
    # Creates a host key file whole, or not at all, and never over a file
    # already at its name (plan 2622, HK1b). The content goes to a temp
    # name beside `path`, 0600 and synced, and is linked to `path`.
    # link(2) fails when the name exists, so of two processes creating
    # the same key at once the first link wins and the other's temp file
    # is removed. The caller then reads back what is at `path`, winner and
    # loser alike. A creator that stops before its link leaves nothing at
    # `path`.
    #
    # On a filesystem without hard links it checks for `path` and renames
    # instead, as `Fork.place` does there.
    module HostKeyFile
      # `before_link` runs with the temp file's path once it is written and
      # before it is linked. Specs put a second creator there.
      def self.create(path : String, content : String, before_link : Proc(String, Nil)? = nil) : Nil
        dir = File.dirname(path)
        Dir.mkdir_p(dir)
        temp = File.join(dir, ".#{File.basename(path)}.#{Random::Secure.hex(8)}")
        begin
          # 0600 at creation rather than a chmod afterwards, so nobody else
          # can open it in between.
          File.open(temp, "w", perm: File::Permissions.new(0o600)) do |file|
            file.print(content)
            file.fsync
          end
          before_link.try { |hook| hook.call(temp) }
          place(temp, path)
        ensure
          File.delete?(temp)
        end
      end

      # Writes `content` over the file at `path` whole: a temp file beside
      # it, 0600 and synced, renamed onto it. For a file whose content is
      # replaced on purpose, never for a key: the signed statement, the pins
      # and a phone's pairing records. `before_rename` runs once the temp
      # file is written. Specs stop there, or write the same file again.
      def self.replace(path : String, content : String, before_rename : Proc(Nil)? = nil) : Nil
        temp = File.join(File.dirname(path), ".#{File.basename(path)}.#{Random::Secure.hex(8)}")
        begin
          File.open(temp, "w", perm: File::Permissions.new(0o600)) do |file|
            file.print(content)
            file.fsync
          end
          before_rename.try(&.call)
          File.rename(temp, path)
          sync_folder(File.dirname(path))
        ensure
          File.delete?(temp)
        end
      end

      # Makes the new name itself survive a loss of power. A filesystem that
      # cannot sync a folder has the file's bytes synced all the same.
      private def self.sync_folder(dir : String) : Nil
        File.open(dir, &.fsync)
      rescue IO::Error
        nil
      end

      private def self.place(temp : String, path : String) : Nil
        File.link(temp, path)
      rescue File::AlreadyExistsError
        # Another creator's file is at `path`, and it stands.
      rescue ex : File::Error
        raise ex unless HardLinks.missing?(ex)
        File.rename(temp, path) unless File.exists?(path) || File.symlink?(path)
      end
    end
  end
end
