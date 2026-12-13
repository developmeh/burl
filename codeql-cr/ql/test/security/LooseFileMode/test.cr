# Controls for security/LooseFileMode.ql. Every call marked "row" must be
# a row of LooseFileMode.expected, and no other call may be.
# `false_positive` is a row that is not a fault, and `missed` holds what
# the query is known not to see.

def flagged(data, spool_dir)
  File.write(File.join(Dir.tempdir, "x"), data)                  # row
  File.open(File.join(spool_dir, "part"), "a") { |f| f << data } # row
  Dir.mkdir_p(File.join(config_dir, "keys"))                     # row
  dir = Dir.tempdir
  path = "#{dir}/note.json"
  File.write(path, data) # row
end

def with_mode(data, spool_dir)
  File.write(File.join(Dir.tempdir, "x"), data, perm: 0o600)
  File.write(File.join(Dir.tempdir, "x"), data, 0o600)
  File.open(File.join(spool_dir, "part"), "a", perm: 0o600) { |f| f << data }
  Dir.mkdir_p(File.join(config_dir, "keys"), mode: 0o700)
  Dir.mkdir(File.join(config_dir, "keys"), 0o700)
end

def read_only(spool_dir)
  File.open(File.join(spool_dir, "part"), "r", &.gets_to_end)
end

def private_temp(data, spool_path)
  # A path PrivateTemp made, and a write inside its block.
  private_dir = PrivateTemp.dir(Dir.tempdir)
  File.write(File.join(private_dir, "x"), data)
  shared_dir = App::PrivateTemp.dir(Dir.tempdir)
  File.write(File.join(shared_dir, "x"), data)
  PrivateTemp.open_write(File.join(Dir.tempdir, "y")) do |file|
    File.write(spool_path, data)
  end
end

def elsewhere(data, notes_dir)
  # Not a place this query names.
  File.write(File.join(notes_dir, "x"), data)
end

def tempfile(data)
  File.tempfile("x") { |f| f << data }
end

def false_positive(data, spool_dir)
  # Made private a line later: still a row.
  path = File.join(spool_dir, "part")
  File.write(path, data) # row
  File.chmod(path, 0o600)
end

def missed(data, root)
  # A shared place under a name the query does not know.
  File.write(File.join("/var/lib/shared", "x"), data)
end
