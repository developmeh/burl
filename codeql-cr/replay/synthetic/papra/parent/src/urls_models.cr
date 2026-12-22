require "uri"

# Reads parts of a URL.
module UrlsModels
  def self.url_hostname(url : String) : String?
    URI.parse(url).hostname
  rescue URI::Error
    nil
  end
end
