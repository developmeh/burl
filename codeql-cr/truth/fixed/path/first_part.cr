require "http/server"

# Shows the settings of the profile a request names, checked to be one plain name, joined with File.join.
class ProfileSettings
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    profile = context.request.query_params["profile"]? || ""
    raise ArgumentError.new("not a profile") unless profile.matches?(/\A[a-z0-9_]+\z/)
    context.response.print File.read(File.join(profile, "settings.json"))
  end
end

# Shows the settings of the profile a request names, checked to be one plain name, joined with Path#/.
class ProfilePathSettings
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    folder = context.request.query_params["profile"]? || ""
    raise ArgumentError.new("not a profile") unless folder.matches?(/\A[a-z0-9_]+\z/)
    context.response.print File.read(Path[folder] / "settings.json")
  end
end

# Shows the settings of the profile a request names, checked to be one plain name, joined with Array#join.
class ProfileListSettings
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    owner = context.request.query_params["profile"]? || ""
    raise ArgumentError.new("not a profile") unless owner.matches?(/\A[a-z0-9_]+\z/)
    context.response.print File.read([owner, "settings.json"].join("/"))
  end
end

# Shows the settings of the profile a request names, checked to be one plain name, pasted into the path.
class ProfilePastedSettings
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    account = context.request.query_params["profile"]? || ""
    raise ArgumentError.new("not a profile") unless account.matches?(/\A[a-z0-9_]+\z/)
    context.response.print File.read("#{account}/settings.json")
  end
end
