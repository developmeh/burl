# Builds playground.burl: the world `play.cr -- fork` then publishes and
# diverges, and the world docs/how-to/img/ is photographs of.
#
#   crystal run seed_playground.cr        # or: just play, which does both
#
# ## Why this did not fold into the scenario harness (#221)
#
# It was the obvious next move -- one entry point, one place worlds are
# built -- and it is the wrong one, for a reason that only shows up when
# you ask what each world is *for*. This one is the documentation's
# world. Its notes are named in `docs/how-to/reintegrate-a-copy.md`, its
# shape is what the seven screenshots frame, and `regenerate-
# screenshots.sh` names this file by path. The scenarios' worlds are
# fixtures: nobody reads them, and any of them is free to grow a note
# tomorrow because a lineage question needs one.
#
# Sharing a builder between those two would tie a screenshot to a fixture
# edit -- and the failure mode is not a red suite, it is seven pictures
# that quietly stop matching the prose beside them. So they stay two
# worlds, deliberately, and `Playground.seed_world` is not this.
#
# What this file does *not* have to be separate for is the assertion:
# `play.cr -- fork` asserts the pair's state through the same harness,
# because that postcondition belongs to whoever leaves the pair behind.
require "./backend/src/burl"

path = "#{__DIR__}/playground.burl"
File.delete(path) if File.exists?(path)

db = Burl::Database.create(path)
notes = Burl::Notes.new(db.db)

# A small world with links, formats and structure.
home = notes.create(nil, "Home", body: "Start at [[Projects]] or [[Journal]].")
projects = notes.create(nil, "Projects", body: "Active: [[Burl history]]\nParked: [[Old idea]]")
burlh = notes.create(projects.id, "Burl history", body: "retention landed\nrevert landed\nx test it @play")
notes.create(projects.id, "Old idea", body: "a thing that seemed clever in June")
journal = notes.create(nil, "Journal", body: "")
notes.create(journal.id, "2026-08-22", body: "Carved out #153 with #149 in the room.\nSchema v10: kind on merkle_roots.")
todo = notes.create(journal.id, "todo.txt", body: "(A) play with revert +burl\n(B) read ADR-0026 +burl", format: "todotxt")

# Checkpoint the good state by hand -- the same mechanism a delete uses.
checkpoint = db.merkle.retain!("checkpoint: the good state")

# Now wreck things, so there is something worth undoing.
doomed = notes.create(nil, "Scratch that survives nothing", body: "typed in anger\ndeleted in haste")
notes.delete(doomed.id)                         # retention fires by itself here
notes.delete(todo.id)                           # ...and here: the todo list is gone
notes.set_body(burlh.id, "everything is broken now")
notes.rename(projects.id, "Projekts (oops)")

db.save
db.close

puts "seeded #{path}"
puts "checkpoint root: #{checkpoint}"
puts
puts "play:"
puts "  crystal run play.cr -- list"
puts "  crystal run play.cr -- revert #{checkpoint}"
