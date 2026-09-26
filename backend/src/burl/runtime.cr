module Burl
  # #569: the one fact burl's cooperative-safety comments rest on, stated as
  # a check rather than left as a sentence about a compiler flag.
  #
  # Those comments (`instance.cr`'s `vet`, `serve/gate.cr`, `serve/blobs.cr`,
  # `ui.cr`'s frame loop) used to say "the binary is not built
  # `-Dpreview_mt`". burl-otel's `Queue` and `Span` said it too, until #569
  # S2 moved burl-ui's export fiber into a context of its own. They now
  # rest on `Queue`'s `Mutex` and not on this. On Crystal 1.21 the flag is no
  # longer the reason. Execution contexts are the default runtime with no flag at
  # all, and a fiber can even change OS thread: a scheduler blocked in an
  # `open` or a `getaddrinfo` when the monitor ticks is handed to another
  # thread (ADR-0049's 2026-09-26 amendment). What still keeps two of the
  # default context's fibers from running Crystal code at the same instant
  # is that the default context has exactly ONE scheduler -- its capacity
  # is 1 (stdlib `Fiber::ExecutionContext.init_default_context`) -- and a
  # fiber left behind in such a call is re-enqueued, not resumed, when the
  # call returns (`Scheduler#syscall`).
  #
  # So that is what is asserted, at each binary's start: if anything ever
  # resized the default context, every one of those comments would be
  # false at once, and this refuses to run rather than letting them be.
  #
  # A no-op where there is no default execution context to ask: Crystal
  # before 1.21 without the preview flags, or a build with `-Dwithout_mt`
  # (ADR-0049's option (ii)). The legacy scheduler is one thread by
  # construction there, which is the same fact reached another way.
  module Runtime
    class NotSingleScheduler < Exception
    end

    # The judgement alone, so a spec can show it refusing without resizing
    # the default context of the spec process itself.
    def self.check_default_capacity!(capacity : Int32) : Nil
      return if capacity == 1
      raise NotSingleScheduler.new(
        "the default execution context has capacity #{capacity}, not 1: burl's " \
        "cooperative-safety arguments (see Burl::Runtime) assume one scheduler")
    end

    def self.assert_default_context_has_one_scheduler! : Nil
      {% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 && (!flag?(:without_mt) && !flag?(:preview_mt) || flag?(:execution_context)) %}
        check_default_capacity!(Fiber::ExecutionContext.default.capacity)
      {% end %}
    end
  end
end
