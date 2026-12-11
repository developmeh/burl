# The `muta-cr` executable. Everything it does is in Muta::CLI.
require "./muta"
require "./muta/cli"

exit Muta::CLI.run(ARGV)
