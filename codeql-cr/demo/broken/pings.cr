# One missing parenthesis on line 9. The parser has no error recovery, so
# this file yields no rows at all: not ping_all, not ping_one, not the
# unsafe shell-out in ping_one.
def ping_all(hosts : Array(String))
  hosts.each { |h| ping_one(h) }
end

def ping_one(host : String)
  system("echo pong #{host}"
end
