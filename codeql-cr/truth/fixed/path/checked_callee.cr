require "http/server"

# Gives back a key only when it is 32 lowercase hex digits.
module CacheKeys
  def self.vetted(value : String) : String
    raise ArgumentError.new("not a key") unless value.matches?(/\A[0-9a-f]{32}\z/)
    value
  end
end

# Serves the cached page a request names by its key.
class CachedPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    key = CacheKeys.vetted(context.request.query_params["key"]? || "")
    context.response.print File.read(File.join("/srv/cache", "#{key}.html"))
  end
end

# Gives back a label, noting one that is not 8 lowercase letters.
module PageLabels
  def self.noted(value : String) : String
    raise ArgumentError.new("odd label") unless value.matches?(/\A[a-z]{8}\z/)
    value
  end
end

# Serves the page a request names by its label.
class LabeledPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    label = PageLabels.noted(context.request.query_params["label"]? || "")
    context.response.print File.read(File.join("/srv/pages", "#{label}.html"))
  end
end

# Gives back a theme name when it holds only dashes, digits and lowercase letters.
module ThemeNames
  def self.plain(value : String) : String
    raise ArgumentError.new("not a theme") unless value.matches?(/\A[0-9a-z-]+\z/)
    value
  end
end

# Serves the style sheet of the theme a request names.
class ThemeSheet
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    theme = ThemeNames.plain(context.request.query_params["theme"]? || "")
    context.response.print File.read(File.join("/srv/themes", "#{theme}.css"))
  end
end
