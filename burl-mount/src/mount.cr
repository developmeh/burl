require "burl-backend/burl"
require "./burl_mount/command"

exit Burl::Mount::Command.run(ARGV)
