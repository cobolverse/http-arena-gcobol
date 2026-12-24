# http-arena-gcobol

An entry for the [HTTP Arena](https://http-arena.com) December Hackathon, built with
**gcobol**. Private until the hackathon's results are out.

The server is an HTCPCP ([RFC 2324](https://www.rfc-editor.org/rfc/rfc2324)) coffee pot on
port 8080, written in COBOL: [`pot.cbl`](pot.cbl), tuned for gcobol. The portable source it
started from, which the other cobolverse entries carry, is [`reference/pot.cbl`](reference/pot.cbl).

## Status

Build and checks run in CI.

## How it works

- One fixed-format COBOL source, no `ALLOCATE`, no `ADDRESS OF`, no intrinsic functions.
- The system calls are static `CALL`s of C library functions: `socket`, `setsockopt`,
  `bind`, `listen`, `epoll_create1`, `epoll_ctl`, `epoll_wait`, `accept4`, `recv`, `send`,
  `shutdown`, `close`, `fork`, `sched_getaffinity`, `syscall` (for io_uring) and `strtol`.
- One process per CPU in the affinity mask, each with its own `SO_REUSEPORT` listener.
  A three-instruction classic BPF program (`SO_ATTACH_REUSEPORT_CBPF`) gives a new connection
  to the worker whose number is the CPU it came in on, modulo the workers. A worker then talks
  to the clients on a few CPUs, and wakes them less often. Clients that all sit on one CPU
  share one worker.
  Keep-alive and pipelining; a request split over reads is kept until the rest arrives.
- Each process waits with io_uring where the kernel allows it: one multishot accept, one
  multishot receive per connection into a ring of 256 buffers, and the answers queued as
  sends. One system call submits every answer and collects every request that came in. The
  rings sit in the pot's own storage (`IORING_SETUP_NO_MMAP`, Linux 6.5), so COBOL reads
  them without pointers. Elsewhere it runs a level-triggered epoll loop with the same
  answers. The log's first line says which: `pot: io_uring` or `pot: epoll`.
- Every answer is computed for its request: the pot from the target (`/pot-N` or one of the
  RFC's 23 coffee schemes), `Accept-Additions` with q weights in thousandths, a stable
  insertion sort, and the `Safe` header.

## What gcobol makes slow

Measured with `perf` on a 4-CPU cloud VM, server on one CPU, with the hackathon's requests:

| | user time per request |
|---|---|
| the portable `pot.cbl`, gcobol | 24 us |
| text read as numbers, epoll | 3 to 4 us |
| the same with io_uring | about 1 us |

- `IF WB(Q:1) = SPACE` is a call into libgcobol, about 100 ns, and the parser ran one per byte.
  A `BINARY-CHAR` table that redefines the buffer compiles to one machine compare. Words are
  compared four or eight bytes at a time through `BINARY-LONG` and `BINARY-DOUBLE`.
- `COMPUTE`, a sum inside a subscript, `EVALUATE TRUE` and `PERFORM` of a paragraph also call
  the runtime. The path every request takes uses none of the first three and few of the last.
- Every `CALL` saves and restores the runtime's state, most of the 3 us that were left. io_uring
  shares one `CALL` among all the requests of a round.
- `-fno-strict-aliasing` is needed: at `-O2` gcobol 16 assumes that items which redefine each
  other with different types don't overlap.

## Checks

`.github/workflows/ci.yml` runs on every push:

1. builds the GnuCOBOL 3.2 reference (`reference/Dockerfile`) and runs the hackathon's own
   validator (`tests/htcpcp.py`, vendored from HttpArena) against it;
2. builds this entry (`Dockerfile`) and runs the same validator;
3. sends both pots the same 2,010 requests (`tests/record.py`, some pipelined) and diffs the
   answers byte for byte;
4. does the same with split, pipelined, odd and broken requests (`tests/edge.py`);
5. times both with wrk for 10 seconds (`tests/bench.sh`), a rough comparison on a shared
   4-CPU runner, shown in the run's summary;
6. on a manual run, publishes the image to `ghcr.io/cobolverse/pot-gcobol`.

Locally: `tests/check.sh Dockerfile pot-entry entry.txt` (needs Docker and Python 3).

## Submitting

Submitted as [http-arena/HttpArena#2155](https://github.com/http-arena/HttpArena/pull/2155):
a Dockerfile with one `FROM` line naming the public image by digest, and
[`meta.json`](meta.json). Commits after 2026-12-31 18:00 UTC don't count. This repository
has to be public by 2027-01-01, with its link in the pull request, or the entry isn't ranked.
