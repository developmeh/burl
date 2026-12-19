# Controls for security/WorkBeforeAdmission.ql. Every call marked "row"
# must be a row of WorkBeforeAdmission.expected, and no other call may
# be. `handle_false_positive` is a row that is not a fault, and `missed_*`
# and `handle_missed_*` hold what the query is known not to see.

class Handlers
  def handle_listing(context)
    names = Dir.children(@spool) # row
    return unless authorize(context)
    context.response.print(names.join("\n"))
  end

  def handle_upload(context)
    text = context.request.body.not_nil!.gets_to_end # row (two calls)
    holder = authenticate(context)
    return unless holder
    File.write(File.join(@spool, "upload"), text)
  end

  def handle_lookup(context)
    count = @db.scalar("SELECT count(*) FROM notes") # row
    return unless authorized?(context)
    @gate.authorize(context)
    context.response.print(count)
  end

  def handle_listing_admitted(context)
    return unless authorize(context)
    names = Dir.children(@spool)
    context.response.print(names.join("\n"))
  end

  def handle_upload_admitted(context)
    holder = authenticate(context)
    return unless holder
    text = context.request.body.not_nil!.gets_to_end
    File.write(File.join(@spool, "upload"), text)
  end

  def handle_between(context)
    # Only the first admission counts: this work comes after it.
    return unless authorize(context)
    names = Dir.children(@spool)
    @gate.authorize(context)
    names
  end

  def listing(context)
    # Not named like a handler.
    names = Dir.children(@spool)
    return unless authorize(context)
    names
  end

  def handle_status(context)
    # No work before admission: a constant and a header.
    context.response.headers["Server"] = NAME
    return unless authorize(context)
  end

  def missed_unadmitted(context)
    # Never admits, so not looked at, even when named like a handler.
    handle_open(context)
  end

  def handle_open(context)
    Dir.children(@spool)
  end

  def handle_false_positive(context)
    # Written before the admission and run after it: still a row.
    read = -> { Dir.children(@spool) } # row
    return unless authorize(context)
    read.call
  end

  def handle_missed_helper(context)
    # The work is in another method, called before the admission.
    names = list_spool
    return unless authorize(context)
    names
  end

  def list_spool
    Dir.children(@spool)
  end
end

class BuiltHandlers
  def handle_tracing(context)
    # build on something that is not a database: not work.
    exporter = TraceExporter.build("http://localhost:4318")
    return unless authorize(context)
    exporter
  end

  def handle_rows(context)
    # Another statement method on a database is still work.
    ids = @db.query_all("SELECT id FROM notes", as: Int64) # row
    return unless authorize(context)
    context.response.print(ids.size)
  end
end
