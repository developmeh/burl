require "./plantuml/cli"

exit PlantUML::CLI.run(ARGV, STDIN, STDOUT, STDERR)
