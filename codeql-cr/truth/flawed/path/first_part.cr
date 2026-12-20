require "http/server"

# Shows the settings of the profile a request names, joined with File.join.
class ProfileSettings
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    profile = context.request.query_params["profile"]? || ""
    context.response.print File.read(File.join(profile, "settings.json"))
  end
end

# Shows the settings of the profile a request names, joined with Path#/.
class ProfilePathSettings
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    folder = context.request.query_params["profile"]? || ""
    context.response.print File.read(Path[folder] / "settings.json")
  end
end

# Shows the settings of the profile a request names, joined with Array#join.
class ProfileListSettings
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    owner = context.request.query_params["profile"]? || ""
    context.response.print File.read([owner, "settings.json"].join("/"))
  end
end

# Shows the settings of the profile a request names, pasted into the path.
class ProfilePastedSettings
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    account = context.request.query_params["profile"]? || ""
    context.response.print File.read("#{account}/settings.json")
  end
end
