# #569 S0: the long-save positive control's notebook.
#
#   nix develop .#backend -c crystal run ui/spec/realdisplay/seed_large.cr -- PATH [NOTES] [LINES]
#
# Writes a fresh `.burl` at PATH holding NOTES notes (default 4000), in
# groups of 50 under one root per group, each with LINES body lines
# (default 40). Then it saves once, so the file starts clean.
#
# What makes `#save` long is not asserted here. The driver script measures
# it, as the length of the frame the autosave lands on, because "large
# enough that a save takes at least a second on master" is a property of
# this machine as well as of the file. Pick the size by measuring, and
# record the size and the frame together.
require "../../../backend/src/burl"

path = ARGV[0]? || abort "usage: seed_large.cr PATH [NOTES] [LINES]"
count = (ARGV[1]? || "4000").to_i
lines = (ARGV[2]? || "40").to_i

File.delete(path) if File.exists?(path)
db = Burl::Database.create(path)
notes = Burl::Notes.new(db.db)

group = nil
count.times do |i|
  group = notes.create(nil, "Group #{i // 50}").id if i % 50 == 0
  body = String.build do |io|
    lines.times do |line|
      io << "- line " << line << " of note " << i << ", [[Note " << (i * 7) % count << "]] and some prose to wrap\n"
    end
  end
  notes.create(group, "Note #{i}", body: body)
end

db.save
db.close
puts "seeded #{path}: #{count} notes x #{lines} lines, #{File.size(path)} bytes"
