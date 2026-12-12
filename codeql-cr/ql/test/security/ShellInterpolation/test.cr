# Controls for security/ShellInterpolation.ql. Every shell-out in
# `flagged` must be a row of ShellInterpolation.expected, and none in
# `passed_over` may be. `missed` holds what the query is known not to see.

def flagged(host : String, dir : String)
  # Backticks always go through a shell.
  `ping -c 1 #{host}`
  # So does system.
  system("ls #{dir}")
  # Process.run goes through a shell when it says so.
  Process.run("tar xf #{dir}/a.tar", shell: true)
  Process.exec("ssh #{host}", shell: true)
  # Without a shell, the pasted value picks the program.
  Process.run("/opt/#{host}/bin/tool")
  # A pasted value inside one argument, in a list and as `args:`.
  Process.run("git", ["clone", "https://#{host}/x.git"])
  Process.new("sh", args: ["-c", "echo #{host}"])
  # Two values in one command are two rows.
  system("scp #{dir}/a #{host}:")
  # `shell: false` says so in words, and is the same as leaving it out.
  Process.run("/opt/#{host}/bin/tool", shell: false)
end

def passed_over(host : String, dir : String)
  # Nothing pasted.
  `uptime`
  system("ls -l")
  # Quoted for the shell.
  `ping -c 1 #{Process.quote(host)}`
  # A number written in the source.
  system("head -n #{3} notes.txt")
  # The values are whole arguments, not pasted into a string.
  Process.run("git", ["clone", host])
  Process.run("ls", [dir], shell: false)
  # A string with a pasted value that starts no program.
  puts "not a shell-out: #{host}"
  # `run` on something that is not Process.
  host.run("x #{dir}")
end

def missed(host : String)
  # The command is built on the line above: this takes data flow.
  command = "ping -c 1 #{host}"
  system(command)
  # Built with `+`, not by interpolation.
  system("ping -c 1 " + host)
end
