# Controls for code in the branches of `{% if %}` blocks. Every branch is
# read, whichever the compiler would take. A sink in a method whose name
# starts with `found` must be a row of LocalTaintAlert.expected, with the
# branch's condition in its message when it is in a branch, and none in a
# method whose name starts with `passed_over` may be.

def found_in_the_first_branch
  host = ARGV[0]
  {% if flag?(:darwin) %}
    system("open #{host}")
  {% else %}
    puts "nothing opens #{host} here"
  {% end %}
end

def found_in_the_second_branch
  host = ARGV[0]
  {% if flag?(:darwin) %}
    puts "nothing opens #{host} here"
  {% else %}
    system("xdg-open #{host}")
  {% end %}
end

# A value one branch gives is not the value the other branch reads: only
# one of the two is compiled. The syntax query still lists the line, as it
# lists every local pasted into a command.
def passed_over_from_the_other_branch
  host = "localhost"
  {% if flag?(:darwin) %}
    host = ARGV[0]
  {% else %}
    system("ping -c 1 #{host}")
  {% end %}
end

# A value a branch gives is read after the block.
def found_after_the_block
  {% if flag?(:darwin) %}
    host = ARGV[0]
  {% else %}
    host = "localhost"
  {% end %}
  system("ping -c 1 #{host}")
end
