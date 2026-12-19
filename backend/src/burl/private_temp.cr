# Temporary files the process makes for another program's bytes, or for a
# copy of this notebook, made readable by their owner alone (plan 1967,
# REVIEW 1990 D6). A plain open gives `0666 & ~umask`, which under the usual
# 022 is readable by every local user for as long as the file lives in the
# shared temp directory; a mirror of home is the whole of a person's
# notebook.
#
# A umask only ever takes bits away, so asking for 0600 is 0600 under any
# umask. SQLite makes a database's `-wal` and `-shm` with its main file's
# mode, so a private main file keeps its sidecars private.
require "file_utils"
require "random/secure"

module Burl::PrivateTemp
  MODE = 0o600

  # A prefix `.dir` and `.create` take: letters, digits, `_` and `-`, so the
  # name it starts can never climb out of its folder, or be `.` or `..`.
  PREFIX = /\A[A-Za-z0-9_-]+\z/

  # An extension `.create` takes: none, or a dot and letters or digits.
  EXTENSION = /\A(\.[A-Za-z0-9]+)?\z/

  # A new, empty, owner-only file named `prefix` + `extension`, inside a
  # new `.dir` folder under `dir`, for a writer that cannot set a mode
  # itself (`VACUUM INTO` writes into an empty file it is given as it would
  # into a new one). SQLite makes a database's `-wal`, `-shm` and
  # `-journal` beside its main file, so they are made in that folder too,
  # which only this user can enter. Remove it with `.discard`. A prefix
  # outside `PREFIX` or an extension outside `EXTENSION` raises
  # `ArgumentError` before the folder is made.
  def self.create(prefix : String, extension : String, dir : String = Dir.tempdir) : String
    unless prefix.matches?(PREFIX) && extension.matches?(EXTENSION)
      raise ArgumentError.new("a private temp file's prefix is letters, digits, _ and -, and its extension is empty or a dot and letters or digits: #{prefix.inspect}, #{extension.inspect}")
    end
    path = File.join(self.dir(dir, prefix), "#{prefix}#{extension}")
    File.open(path, "wb", perm: MODE) { }
    path
  end

  # Removes the folder `.create` made for `path`, with the file and
  # whatever SQLite left beside it. A path whose folder is not one `.dir`
  # made for that file's prefix raises `ArgumentError`, and nothing is
  # removed.
  def self.discard(path : String) : Nil
    folder = File.dirname(path)
    made = File.basename(folder).match(/\A([A-Za-z0-9_-]+)-[0-9]+-[0-9a-f]{12}\z/)
    unless made && File.basename(path).starts_with?(made[1]) &&
           File.info?(folder, follow_symlinks: false).try(&.directory?)
      raise ArgumentError.new("#{path} is not a file PrivateTemp.create made")
    end
    remove_dir(folder)
  end

  # A new directory under `parent` that only this user can enter, for files
  # a child process or a library creates with its own mode (a fork's
  # database): what sits inside is as private as the directory. Remove it
  # with `.remove_dir`. The prefix is letters, digits, `_` and `-`, so the
  # name it starts can never climb out of `parent`; anything else raises.
  def self.dir(parent : String, prefix : String = "burl-private") : String
    raise ArgumentError.new("a private temp directory's prefix is letters, digits, _ and -: #{prefix.inspect}") unless prefix.matches?(PREFIX)
    path = File.join(parent, "#{prefix}-#{Process.pid}-#{Random::Secure.hex(6)}")
    Dir.mkdir(path, MODE | 0o100)
    path
  end

  # Removes a directory `.dir` made, whatever is left in it.
  def self.remove_dir(path : String) : Nil
    FileUtils.rm_rf(path)
  end

  # Yields the path `name` inside a new `.dir` under `parent`, and removes
  # the directory with whatever is in it when the block returns. For a
  # whole-notebook snapshot that has to sit in the shared temp directory
  # while it is sent or served. Answers the block's value.
  def self.within(parent : String, name : String, prefix : String = "burl-private", &)
    dir = self.dir(parent, prefix)
    begin
      yield File.join(dir, name)
    ensure
      remove_dir(dir)
    end
  end

  # Makes `target` an empty file with `source`'s permission bits, for a
  # writer that fills an empty file it is given (`VACUUM INTO`), so a copy
  # of a notebook is as readable as the notebook and no more. The file is
  # created at `MODE` and only then given `source`'s bits, so it is never
  # wider than either while it is empty. Does nothing when `source` is not
  # a file on disk, such as an in-memory session; the writer then makes
  # `target` itself, as before.
  def self.empty_like!(target : String, source : String) : Nil
    mode = File.info?(source).try(&.permissions.value) || return
    File.open(target, "wb", perm: MODE) { }
    File.chmod(target, mode & 0o666)
  end

  # `File.open(path, "wb")` for a file this process creates: the mode a
  # new file gets is `MODE`.
  def self.open_write(path : String, & : File ->)
    File.open(path, "wb", perm: MODE) { |file| yield file }
  end
end
