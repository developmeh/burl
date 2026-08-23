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
