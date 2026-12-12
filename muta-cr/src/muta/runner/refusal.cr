module Muta
  module Runner
    # A guard that did not pass. `status` is `muta-cr run`'s exit status:
    # 2 the compiler cache, 3 a dirty tree, 4 a process that outlived its
    # kill, 5 a run that recorded too little, 7 a sites file that is not
    # about this tree, 8 an empty spec entry, 9 a build that failed
    # without the compiler saying why, 10 a streak of unexplained crashes,
    # 11 a tree that does not build unmutated, 12 a repeated site, 13 a
    # toolchain that cannot be entered, 14 a tree another run holds, 15 a
    # prepare command that failed, 16 results that are not this run's to
    # go on from, 17 a disk with too little room.
    # The numbers are the ones burl's bash runner used for the same
    # refusals, so a supervisor written against it reads these unchanged;
    # 6 is that runner's and unused here, and 16 and 17 are this runner's own.
    class Refusal < Exception
      getter status : Int32

      def initialize(message : String, @status : Int32)
        super(message)
      end
    end
  end
end
