## Bound an HTTP reply's lifetime and how long its TCP queue can stall.

import ./timebase

const
  ReplyLimitMs* = 30_000'u64
  DiagReplyLimitMs* = 60_000'u64
  HealthyIdleMs = 5_000'u64
  WeakSignalIdleMs = 15_000'u64
  WeakSignalDbm = -75'i8
  RetryAllowanceMs = 2_000'u64

type ReplyTimer* = object
  startedAtMs, pendingSinceMs: uint64

func start*(t: var ReplyTimer; now: uint64) =
  t = ReplyTimer(startedAtMs: now, pendingSinceMs: now)

func noteQueueStart*(t: var ReplyTimer; now: uint64) =
  ## Start a fresh idle interval when an empty TCP queue is refilled.
  t.pendingSinceMs = now

func idleBudgetMs*(rssi: int8; retryMs: uint32; retries: uint8): uint64 =
  let signalFloor =
    if rssi != 0 and rssi <= WeakSignalDbm: WeakSignalIdleMs
    else: HealthyIdleMs
  # Use the current RTO and retries independently. The SDK can keep its
  # RTO short even after several attempts.
  min(ReplyLimitMs, max(signalFloor,
    max(3'u64 * retryMs, HealthyIdleMs + RetryAllowanceMs * retries)))

func expired*(t: ReplyTimer; now, lastAckMs: uint64; queued: int; limitMs: uint64;
              rssi: int8; retryMs: uint32; retries: uint8): bool =
  elapsedMs(t.startedAtMs, now) >= limitMs or
    (queued > 0 and elapsedMs(max(t.pendingSinceMs, lastAckMs), now) >=
      idleBudgetMs(rssi, retryMs, retries))
