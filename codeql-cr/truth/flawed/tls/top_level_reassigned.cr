# Written for this set.
require "http/client"

# Reads a page, without checking the certificate when asked not to.
ctx = nil
ARGV.each do |arg|
  ctx = OpenSSL::SSL::Context::Client.insecure if arg == "--insecure"
end
puts HTTP::Client.get(ARGV.last, tls: ctx).body
