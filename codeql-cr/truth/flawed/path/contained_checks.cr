require "http/server"

# Serves a file under the root, after checking where the expanded path is.
class PrefixCheckedFiles
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    relative = context.request.query_params["file"]? || ""
    full = File.expand_path(File.join(@root, relative))
    raise ArgumentError.new("outside the folder") unless full.starts_with?(@root)
    context.response.print File.read(full)
  end
end

# Serves a file under the root, which keeps a cache folder beside it.
class OtherRootCheckedFiles
  include HTTP::Handler

  def initialize(@root : String, @cache : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    asked = context.request.query_params["file"]? || ""
    full = File.expand_path(File.join(@root, asked))
    raise ArgumentError.new("outside the folder") unless full.starts_with?("#{@cache}/")
    context.response.print File.read(full)
  end
end

# Serves a file under the root, or the path as given when asked to.
class RawOrContainedFiles
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    wanted = context.request.query_params["file"]? || ""
    full = File.expand_path(File.join(@root, wanted))
    raise ArgumentError.new("outside the folder") unless full.starts_with?("#{@root}/")
    full = wanted if context.request.query_params.has_key?("raw")
    context.response.print File.read(full) # the value as given
  end
end

# Serves a file under the root, and checks where the expanded path is.
class ReadThenCheckedFiles
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    sought = context.request.query_params["file"]? || ""
    full = File.expand_path(File.join(@root, sought))
    body = File.read(full)
    raise ArgumentError.new("outside the folder") unless full.starts_with?("#{@root}/")
    context.response.print body
  end
end

# Makes the folder an upload goes in, under the root, and checks where it is.
class AlbumFolders
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    album = context.request.query_params["album"]? || ""
    folder = prepared_folder!(@root, File.join(@root, album))
    context.response.print folder
  end

  private def prepared_folder!(root : String, path : String) : String
    full = File.expand_path(path)
    Dir.mkdir_p(full)
    raise ArgumentError.new("outside the folder") unless full.starts_with?("#{root}/")
    full
  end
end
