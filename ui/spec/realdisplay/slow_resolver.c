/*
 * #569 S0: the slow-resolver positive control.
 *
 * LD_PRELOADed into burl-ui, this delays every getaddrinfo() by
 * BURL_SLOW_RESOLVER_MS milliseconds (default 3000), then answers with
 * the real resolver. It stands in for "a HOSTNAME whose resolver is slow
 * or dead" (#569 AC 1) without touching the host's resolver config.
 *
 * Crystal's Socket::Addrinfo.resolve is a blocking call to libc's
 * getaddrinfo on the calling thread (ADR-0044), and burl-ui links libc
 * dynamically, so this interposes it. Each delayed call is logged to
 * stderr with its wall-clock start and end in milliseconds and the
 * calling thread's id. That is how the driver script ties a long frame
 * to a resolve, and later (S2) shows the resolve on a thread that is not
 * the frame's.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <netdb.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

typedef int (*getaddrinfo_fn)(const char *, const char *,
                              const struct addrinfo *, struct addrinfo **);

static long long wall_ms(void) {
  struct timeval tv;
  gettimeofday(&tv, NULL);
  return (long long)tv.tv_sec * 1000 + tv.tv_usec / 1000;
}

int getaddrinfo(const char *node, const char *service,
                const struct addrinfo *hints, struct addrinfo **res) {
  static getaddrinfo_fn real = NULL;
  if (!real) real = (getaddrinfo_fn)dlsym(RTLD_NEXT, "getaddrinfo");

  const char *raw = getenv("BURL_SLOW_RESOLVER_MS");
  long delay = raw ? strtol(raw, NULL, 10) : 3000;
  long long started = wall_ms();
  if (delay > 0) {
    struct timespec ts = {delay / 1000, (delay % 1000) * 1000000L};
    while (nanosleep(&ts, &ts) == -1) {
    }
  }
  int rc = real(node, service, hints, res);
  fprintf(stderr, "slow-resolver: node=%s start_ms=%lld end_ms=%lld tid=%ld pid=%ld\n",
          node ? node : "(null)", started, wall_ms(), (long)syscall(SYS_gettid),
          (long)getpid());
  return rc;
}
