# Controls for security/WorkBeforeAdmission.ql. Every call marked "row"
# must be a row of WorkBeforeAdmission.expected, and no other call may
# be. `serve_false_positive` is a row that is not a fault, and `missed_*`
# and `serve_missed_*` hold what the query is known not to see.

class Handlers
  def serve_listing(context)
    names = Dir.children(@spool) # row
    return unless admit(context)
    context.response.print(names.join("\n"))
  end

  def serve_upload(context)
    text = context.request.body.not_nil!.gets_to_end # row (two calls)
    holder = admitted_holder(context)
    return unless holder
    File.write(File.join(@spool, "upload"), text)
  end

  def serve_lookup(context)
    count = @db.scalar("SELECT count(*) FROM notes") # row
    return if pair_refused?(context)
    @gate.admit(context)
    context.response.print(count)
  end

  def serve_listing_admitted(context)
    return unless admit(context)
    names = Dir.children(@spool)
    context.response.print(names.join("\n"))
  end

  def serve_upload_admitted(context)
    holder = admitted_holder(context)
    return unless holder
    text = context.request.body.not_nil!.gets_to_end
    File.write(File.join(@spool, "upload"), text)
  end

  def serve_between(context)
    # Only the first admission counts: this work comes after it.
    return unless admit(context)
    names = Dir.children(@spool)
    @gate.admit(context)
    names
  end

  def listing(context)
    # Not named like a handler.
    names = Dir.children(@spool)
    return unless admit(context)
    names
  end

  def serve_status(context)
    # No work before admission: a constant and a header.
    context.response.headers["Server"] = NAME
    return unless admit(context)
  end

  def missed_unadmitted(context)
    # Never admits, so not looked at, even when named like a handler.
    serve_open(context)
  end

  def serve_open(context)
    Dir.children(@spool)
  end

  def serve_false_positive(context)
    # Written before the admission and run after it: still a row.
    read = -> { Dir.children(@spool) } # row
    return unless admit(context)
    read.call
  end

  def serve_missed_helper(context)
    # The work is in another method, called before the admission.
    names = list_spool
    return unless admit(context)
    names
  end

  def list_spool
    Dir.children(@spool)
  end
end
