require "http/server"

# Serves the style sheet of the theme a cookie picks.
class ThemeSheet
  include HTTP::Handler

  THEMES = %w(light dark)

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    theme = context.request.cookies["theme"]?.try(&.value) || "light"
    raise ArgumentError.new("unknown theme") unless THEMES.includes?(theme)
    context.response.print File.read(File.join(@root, "themes", "#{theme}.css"))
  end
end
