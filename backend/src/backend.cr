# Headless entrypoint for the burl data library (ADR-0012) — a
# convenience for scripting/import tools and manual smoke-testing, not the
# application's real entrypoint (that's `ui/`, once it links this as a
# `path:` dependency).
require "./burl"

def usage
  STDERR.puts "usage: burl-backend (create|open) PATH"
  exit 1
end

command, path = ARGV[0]?, ARGV[1]?
usage unless command && path

db =
  case command
  when "create" then Burl::Database.create(path)
  when "open"   then Burl::Database.open(path)
  else                usage
  end

if db
  count = db.db.scalar("SELECT count(*) FROM notes").as(Int64)
  puts "#{path}: #{count} note(s)"
  db.close
end
