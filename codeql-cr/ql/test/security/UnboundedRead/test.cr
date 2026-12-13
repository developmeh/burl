# Controls for security/UnboundedRead.ql. Every read in a method named
# `flagged_*` must be a row of UnboundedRead.expected, and none in a
# method named `limited_*` may be. `missed_*` holds what the query is
# known not to see, and `false_positive` a row that is not a fault.

MAX_BODY = 1 << 20

def flagged_body(request)
  request.body.not_nil!.gets_to_end
end

def flagged_copy(source, sink)
  IO.copy(source, sink)
end

def flagged_parse(response, path)
  JSON.parse(response.body)
  Settings.from_json(File.read(path))
end

def flagged_client(url)
  HTTP::Client.get(url)
end

def limited_sized(request)
  IO::Sized.new(request.body.not_nil!, MAX_BODY).gets_to_end
end

def limited_copy(source, sink)
  IO.copy(source, sink, 4096)
end

def limited_named(request, max_bytes)
  body = request.body.not_nil!
  raise "too big" if (request.content_length || 0) > max_bytes
  body.gets_to_end
end

def limited_client(url)
  HTTP::Client.get(url) do |response|
    response.body_io.read_byte
  end
end

def passed_over(text, response)
  # Parsing a string already in hand, or a literal: the read was elsewhere.
  JSON.parse(text)
  JSON.parse(%({"a": 1}))
end

def false_positive(path)
  # A file this program wrote itself is still a row.
  File.open(path) { |file| file.gets_to_end }
end

def missed_limit_unused(request, limit)
  # The method names a limit and never uses it for this read.
  puts limit
  request.body.not_nil!.gets_to_end
end

def missed_on_object(client)
  # A request written on a client object.
  client.get("/")
end
