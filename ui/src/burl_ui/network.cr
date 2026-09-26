module Burl
  module UI
    # #569 S2, ADR-0049 option (v-a): blocking network work runs in a
    # context of its own, and the frame stays where it is.
    #
    # `getaddrinfo` is one C call that holds its OS thread for as long as
    # the resolver takes. In the default context it holds the only
    # scheduler, and the frame with it. S0's resolver control measured a
    # 3003 ms frame at an OTel reconnect on master `2378d3a3`, with the
    # shim delaying each lookup 3000 ms. In this context it holds this
    # context's thread and nothing else.
    #
    # ## Why `Concurrent`, and why one
    #
    # A `Concurrent` context has one scheduler, so fibers spawned into it
    # never run in parallel with each other, only with other contexts. S6
    # puts the pull's `authenticate`/`fetch` here beside the exporter, and
    # neither then needs locks against the other. `Isolated` would give
    # each of them a thread and forbid a second fiber. `Parallel` would
    # make every fiber here a parallel one, which nothing needs.
    #
    # **It is not the default context and must not become it.** Creating
    # it does not touch the default context's capacity, which
    # `Burl::Runtime` asserts is 1. A `Concurrent` context raises on
    # `#resize`, and `frame_pin_spec.cr`'s source check refuses a `resize`
    # in any file that names `ExecutionContext`, this one included.
    #
    # ## What crosses into it
    #
    # Today, only the OTel exporter's fiber. It shares `Queue` and
    # `Health` with the frame, and each of those carries its own `Mutex`
    # (see their notes). Nothing spawned here may touch `App`'s ivars.
    # ADR-0051's messages are how later slices will hand results back.
    #
    # A constant, so the stdlib's once-guard makes the first access build
    # it exactly once, whichever thread that is. The context starts no
    # thread until a fiber is spawned into it.
    module Network
      CONTEXT = Fiber::ExecutionContext::Concurrent.new("burl-network")

      # A `launch:` for `Burl::OTel::Exporter`: spawns the body here,
      # under `name`.
      def self.launcher(name : String) : Proc(Proc(Nil), Nil)
        ->(body : Proc(Nil)) do
          CONTEXT.spawn(name: name) { body.call }
          nil
        end
      end
    end
  end
end
