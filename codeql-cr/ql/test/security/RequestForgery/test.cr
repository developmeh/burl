# Fixture for RequestForgeryAlert. Nothing here runs: it is read as text.
class Fetcher
  HOSTS   = {"a.example.com", "b.example.com"}
  HOST_RE = /\A[a-z]+\.example\.com\z/
  BASE    = "https://api.example.com"

  def reported(request)
    host = request.query_params["host"]
    HTTP::Client.new(host)
    HTTP::Client.exec("GET", host)
    HTTP::Client.get(url: host)
    HTTP::Client.get("https://#{host}/")
    HTTP::WebSocket.new(host, "/")
  end

  # A test that lets other hosts in, or whose answer is not used.
  def reported_after_a_test(request)
    host = request.query_params["host"]
    HTTP::Client.new(host) if host =~ /\A[^\/]+\.example\.com\z/
    HTTP::Client.new(host) if host.matches?(/^a\.example\.com$/)
    HTTP::Client.new(host) if host.matches?(/\A.*\.example\.com\z/)
    HTTP::Client.new(host) if host.matches?(/\A[a-z]+\.com\z/)
    HTTP::Client.new(host) if host.matches?(/\A#{name}\.example\.com\z/)
    HTTP::Client.new(host) if host.ends_with?(".example.com")
    HTTP::Client.new(host) if host == "a.example.com" || debug?
    HTTP::Client.new(host) if BASE.includes?(host)
    log "known" if HOSTS.includes?(host)
    HTTP::Client.new(host)
    return if !HOSTS.includes?(host) && strict?
    HTTP::Client.new(host)
  end

  def reported_after_a_write(request)
    host = request.query_params["host"]
    return unless HOSTS.includes?(host)
    host = request.query_params["other"]
    HTTP::Client.new(host)
  end

  def passed_over(request)
    host = request.query_params["host"]
    HTTP::Client.new(host) if host.in?("a.example.com", "b.example.com")
    HTTP::Client.new(host) if host.in?(HOSTS) && ready?
    HTTP::Client.new(host) if host == "a.example.com" || host == "b.example.com"
    HTTP::Client.new(host) if host =~ HOST_RE
    HTTP::Client.new(host) unless host !~ HOST_RE
    HTTP::Client.get("#{BASE}/#{host}")
    HTTP::Client.new("api.example.com").get(host)
    return if !HOSTS.includes?(host) || strict?
    HTTP::Client.new(host)
  end

  def passed_over_uri(request)
    uri = URI.parse(request.query_params["url"])
    return if uri.host != "a.example.com"
    HTTP::Client.new(uri)
  end
end

# URLs made by a method of the same class.
class Accounts
  def passed_over_helpers(request)
    id = request.query_params["id"]
    HTTP::Client.get(item_url(id))
    HTTP::Client.get(checked_url(id).not_nil!)
  end

  def reported_helpers(request)
    id = request.query_params["id"]
    HTTP::Client.get(either_url(id))
    HTTP::Client.get(under_url(id))
    HTTP::Client.get(parsed_url(id).not_nil!)
  end

  def item_url(id)
    id.empty? ? "https://api.example.com/items" : "https://api.example.com/items/#{id}"
  end

  def checked_url(id)
    uri = URI.parse(id)
    return unless uri.host == "api.example.com"
    uri.to_s
  end

  def either_url(id)
    return id if id.starts_with?("https://")
    "https://api.example.com/items/#{id}"
  end

  def under_url(id)
    "https://api.example.com/items/#{id}"
  end

  def parsed_url(id)
    uri = URI.parse(id)
    return unless uri.scheme == "https"
    uri.to_s
  end
end

class OtherAccounts < Accounts
  def under_url(id)
    "https://#{id}/items"
  end
end

# A host looked up in a constant table of fixed text.
class Mirrors
  HOSTS_BY_NAME = {"main" => "a.example.com", "spare" => "b.example.com"}

  def passed_over_table(request)
    HTTP::Client.new(HOSTS_BY_NAME[request.query_params["mirror"]])
  end
end
