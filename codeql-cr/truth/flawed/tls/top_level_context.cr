# Written for this set.
require "http/client"

# Reads each page named on the command line.
ctx = OpenSSL::SSL::Context::Client.insecure
ARGV.each do |url|
  puts HTTP::Client.get(url, tls: ctx).body
end
