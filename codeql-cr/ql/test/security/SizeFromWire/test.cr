# Controls for security/SizeFromWire.ql. Every line marked "row" must be a
# row of SizeFromWire.expected, and no other line may be.
# `false_positive` is a row that is not a fault, and `missed` holds what
# the query is known not to see.

MAX = 1 << 20

def flagged(request, io, sink, parsed)
  Bytes.new(request.headers["Content-Length"].to_i) # row
  length = request.query_params["length"].to_i64
  data = Array.new(length, 0_u8) # row
  count = parsed["count"].as_i
  buffer = Bytes.new(64)
  buffer[0, count]                                    # row
  IO.copy(io, sink, request.headers["X-Size"].to_u64) # row
  declared = request.headers["Content-Length"]?.try(&.to_i64?) || 0_i64
  Bytes.new(declared) # row
end

def bounded(request, io, sink)
  n = request.headers["Content-Length"].to_i
  raise "too large" if n > MAX
  Bytes.new(n)
  limit = request.query_params["limit"].to_i64.clamp(0, MAX)
  IO.copy(io, sink, limit)
  size = request.headers["X-Size"].to_i
  return unless size <= 4096
  Array.new(size, 0)
  wanted = request.headers["X-Wanted"]?.try(&.to_i) || 0
  return if wanted > @max_bytes
  Bytes.new(wanted)
end

def not_from_wire(text)
  Bytes.new(text.size)
  Bytes.new(ENV["SIZE"].to_i)
end

def bounded_by_call(request)
  Bytes.new(Math.min(request.headers["X-Size"].to_i, MAX))
end

def not_a_size(request)
  id = request.headers["X-Id"].to_i
  puts id
end

def false_positive(request)
  # Bounded by a helper the query does not read: still a row.
  n = at_most_a_megabyte(request.headers["Content-Length"].to_i)
  Bytes.new(n) # row
end

def missed(request)
  # Compared after the use, or with a lower bound only: either counts.
  n = request.headers["Content-Length"].to_i
  data = Bytes.new(n)
  raise "too large" if n > MAX
  m = request.headers["X-Size"].to_i
  return if m < 0
  Bytes.new(m)
  # Read with a call name the query does not know.
  Bytes.new(request.content_length.not_nil!)
end
