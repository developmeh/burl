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

  # A new, empty, owner-only file in `dir` named like `File.tempname`,
  # for a writer that cannot set a mode itself (`VACUUM INTO` writes into
  # an empty file it is given as it would into a new one).
  def self.create(prefix : String, extension : String, dir : String = Dir.tempdir) : String
    path = File.tempname(prefix, extension, dir: dir)
    File.open(path, "wb", perm: MODE) { }
    path
  end

  # A new directory under `parent` that only this user can enter, for files
  # a child process or a library creates with its own mode (a fork's
  # database): what sits inside is as private as the directory. Remove it
  # with `.remove_dir`.
  def self.dir(parent : String, prefix : String = "burl-private") : String
    path = File.join(parent, "#{prefix}-#{Process.pid}-#{Random::Secure.hex(6)}")
    Dir.mkdir(path, MODE | 0o100)
    path
  end

  # Removes a directory `.dir` made, whatever is left in it.
  def self.remove_dir(path : String) : Nil
    FileUtils.rm_rf(path)
  end

  # `File.open(path, "wb")` for a file this process creates: the mode a
  # new file gets is `MODE`.
  def self.open_write(path : String, & : File ->)
    File.open(path, "wb", perm: MODE) { |file| yield file }
  end
end
