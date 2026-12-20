//
//  MinisDiagShim.h
//
//  The diagnostic C entry points the Network module calls, for the ones this
//  fork's iSH library does not export.
//
//  Upstream OpenMinis defines these in `Diagnostics/CrashSignalHandler.m`
//  (DiagCore): relaxed-atomic gauges, a ring of recent network teardown lines,
//  the network-environment summary, the LLM pool counters and the canary
//  checker. The fork's CrashSignalHandler.m is a 373-line precursor with none
//  of them, and its deps/ish has no diag probes either, so a direct port of
//  the upstream .m is out of scope here.
//
//  This shim therefore keeps every *call site* in the Network module compiling
//  and behaving as a no-op-with-memory: the values are recorded in-process (so
//  a debug build can read them back with MinisDiagShimSnapshot), but nothing
//  reaches a crash report, because there is no crash-handler ring to write to.
//  Nothing on a request's path does more than one relaxed atomic store, which
//  matches the upstream cost.
//
//  The types and functions mirror upstream `CrashSignalHandler.h` exactly
//  (same names, same enum order, same signatures) so that swapping in the real
//  upstream implementation later needs no call-site change.
//

#ifndef MinisDiagShim_h
#define MinisDiagShim_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// MARK: - LLM streaming session pool counters

/// [FEAT-261027-20] LLM streaming session pool counters (LLMStreamingSessionPool):
/// relaxed atomics, read by the periodic snapshot. Counters only grow; Size and
/// InUse are gauges.
typedef NS_ENUM(NSInteger, MinisNetPoolCounter) {
    MinisNetPoolAcquires = 0,
    MinisNetPoolHits,               // acquires that reused a pooled session
    MinisNetPoolNew,                // sessions created
    MinisNetPoolEvictGeneration,    // retired: Settings > Network changed (old generation)
    MinisNetPoolEvictIdle,          // retired: idle past 45 s
    MinisNetPoolEvictLifetime,      // retired: older than 5 min
    MinisNetPoolEvictFailed,        // retired: its connection failed (before the retry)
    MinisNetPoolEvictAll,           // retired by evictAll
    MinisNetPoolRetries,
    MinisNetPoolRetryOK,
    MinisNetPoolRequestsOK,
    MinisNetPoolRequestsFailed,
    MinisNetPoolRequestsCancelled,
    MinisNetPoolSize,               // gauge: sessions in the pool
    MinisNetPoolInUse,              // gauge: streams in flight on pooled sessions
    MinisNetPoolCounterCount
};
void minis_netpool_add(MinisNetPoolCounter counter, int64_t delta);
void minis_netpool_set(MinisNetPoolCounter counter, int64_t value);
/// "acq=12 hit=10 new=2 ..." for the snapshot.
NSString *minis_netpool_counters(void);

/// [FEAT-261030-03] One failed LLM request, into the ring of the last 8 that
/// the crash handler would write out as `[net-fail]` lines. Lock-free.
void minis_netpool_note_fail(uint32_t req, int32_t attempt, const char *err, BOOL reused, int32_t uses,
                             int32_t ageMs, int32_t totalMs, BOOL pooled, uint32_t session);

// MARK: - Diag gauges

/// Gauges: relaxed atomic stores, written where the value changes.
typedef NS_ENUM(NSInteger, MinisDiagGauge) {
    MinisDiagGaugeCancelGateDepth = 0,  // LLMCancelGate operations queued
    MinisDiagGaugeURLTasks,             // URLSession tasks NetTrail sees in flight
    MinisDiagGaugeAppState,             // 0 unknown, 1 active, 2 inactive, 3 background
    MinisDiagGaugeISHBooted,            // 0 / 1
    MinisDiagGaugeISHGuestProcs,        // live guest processes at the last sample
    MinisDiagGaugeShellDisabled,        // the diagnostics switch "Do Not Start the Shell Runtime"
    MinisDiagGaugeGuardPages,           // [FEAT-261107-04] guard pages armed (0 = switched off / none)
    MinisDiagGaugeGuardMode,            // [FEAT-261107-07] 0 on, 1 switched off by the user, 2 switched off automatically
    MinisDiagGaugeGuardHits24h,         // [FEAT-261107-07] guard page crashes in the last 24 h (this build)
    MinisDiagGaugePathChangeMs,         // [FEAT-261107-06] Unix ms of the last network path update
    MinisDiagGaugePathFlips60,          // [FEAT-261107-06] path updates in the 60 s before it
    MinisDiagGaugeGateRunMs,            // [FEAT-261107-06] Unix ms of the last LLMCancelGate run
    MinisDiagGaugeTeardownMs,           // [FEAT-261107-06] Unix ms of the last network teardown / failed end line
    MinisDiagGaugeAnthPoolSessions,     // [FEAT-261107-08] pooled Anthropic inner sessions
    MinisDiagGaugeAnthReuseOff,         // [FEAT-261107-08] 1 = one session per request
    MinisDiagGaugeTxnLen,               // [FIX-261107-10] iOS 16: last sampled sidebar transaction description length
    MinisDiagGaugeTxnLenMax,            // [FIX-261107-10] iOS 16: longest seen this run
    MinisDiagGaugeTxnTurnMax,           // [FIX-261107-10] iOS 16: most sidebar transactions in one main-loop turn
    MinisDiagGaugeTxnSite,              // [FIX-261107-10] iOS 16: TxnSite of the last tagged write
    MinisDiagGaugeCount
};
void minis_diag_gauge_set(MinisDiagGauge gauge, int64_t value);

/// The network environment summary, at most 127 bytes kept.
void minis_diag_set_net_env(const char *line);

/// One network teardown / cancel / failure event, at most 119 bytes kept.
void minis_diag_net_event(const char *line);

/// Checks the canaries; nil when nothing new is damaged. Always nil here: the
/// fork has no canary registry (upstream's lives in CrashSignalHandler.m).
NSString *_Nullable minis_canary_check_report(int64_t minIntervalMs);

/// Read back what the shim recorded, as "key value" lines (debug).
NSString *minis_diag_shim_snapshot(void);

NS_ASSUME_NONNULL_END

#endif /* MinisDiagShim_h */
