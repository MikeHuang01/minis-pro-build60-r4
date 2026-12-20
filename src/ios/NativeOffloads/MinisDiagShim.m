//
//  MinisDiagShim.m
//
//  See MinisDiagShim.h. Recording-only implementations of the diagnostic C
//  entry points the Network module calls; the real ones live in upstream
//  OpenMinis's CrashSignalHandler.m (DiagCore), which this fork does not have.
//
//  Cost: one relaxed atomic store on the request path (the gauge and counter
//  writers), and a lock only where upstream takes one too.
//

#import "MinisDiagShim.h"

#include <stdatomic.h>
#include <string.h>

// MARK: - LLM streaming session pool counters

static _Atomic int64_t g_netPool[MinisNetPoolCounterCount];

void minis_netpool_add(MinisNetPoolCounter counter, int64_t delta) {
    if (counter < 0 || counter >= MinisNetPoolCounterCount) { return; }
    atomic_fetch_add_explicit(&g_netPool[counter], delta, memory_order_relaxed);
}

void minis_netpool_set(MinisNetPoolCounter counter, int64_t value) {
    if (counter < 0 || counter >= MinisNetPoolCounterCount) { return; }
    atomic_store_explicit(&g_netPool[counter], value, memory_order_relaxed);
}

static NSString *MinisNetPoolKey(MinisNetPoolCounter counter) {
    switch (counter) {
        case MinisNetPoolAcquires: return @"acq";
        case MinisNetPoolHits: return @"hit";
        case MinisNetPoolNew: return @"new";
        case MinisNetPoolEvictGeneration: return @"evict_gen";
        case MinisNetPoolEvictIdle: return @"evict_idle";
        case MinisNetPoolEvictLifetime: return @"evict_life";
        case MinisNetPoolEvictFailed: return @"evict_fail";
        case MinisNetPoolEvictAll: return @"evict_all";
        case MinisNetPoolRetries: return @"retry";
        case MinisNetPoolRetryOK: return @"retry_ok";
        case MinisNetPoolRequestsOK: return @"req_ok";
        case MinisNetPoolRequestsFailed: return @"req_fail";
        case MinisNetPoolRequestsCancelled: return @"req_cancel";
        case MinisNetPoolSize: return @"size";
        case MinisNetPoolInUse: return @"inuse";
        default: return @"?";
    }
}

NSString *minis_netpool_counters(void) {
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:MinisNetPoolCounterCount];
    for (NSInteger i = 0; i < MinisNetPoolCounterCount; i++) {
        int64_t v = atomic_load_explicit(&g_netPool[i], memory_order_relaxed);
        if (v == 0 && i != MinisNetPoolSize && i != MinisNetPoolInUse) { continue; }
        [parts addObject:[NSString stringWithFormat:@"%@=%lld", MinisNetPoolKey((MinisNetPoolCounter)i), (long long)v]];
    }
    return [parts componentsJoinedByString:@" "];
}

/// The ring of recent failures: kept so a debug build can read them back, and
/// so the call is not optimised away by an unused-result warning.
static NSLock *g_failLock;
static NSMutableArray<NSString *> *g_recentFailures;

void minis_netpool_note_fail(uint32_t req, int32_t attempt, const char *err, BOOL reused, int32_t uses,
                             int32_t ageMs, int32_t totalMs, BOOL pooled, uint32_t session) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        g_failLock = [NSLock new];
        g_recentFailures = [NSMutableArray arrayWithCapacity:8];
    });
    NSString *line = [NSString stringWithFormat:
                      @"req=%08x attempt=%d err=%s reused=%d uses=%d age=%dms total=%dms pooled=%d session=%08x",
                      (unsigned)req, (int)attempt, err ?: "-", (int)reused, (int)uses,
                      (int)ageMs, (int)totalMs, (int)pooled, (unsigned)session];
    if (line.length > 119) { line = [line substringToIndex:119]; }
    [g_failLock lock];
    [g_recentFailures addObject:line];
    while (g_recentFailures.count > 8) { [g_recentFailures removeObjectAtIndex:0]; }
    [g_failLock unlock];
}

// MARK: - Diag gauges

static _Atomic int64_t g_gauges[MinisDiagGaugeCount];

void minis_diag_gauge_set(MinisDiagGauge gauge, int64_t value) {
    if (gauge < 0 || gauge >= MinisDiagGaugeCount) { return; }
    atomic_store_explicit(&g_gauges[gauge], value, memory_order_relaxed);
}

static NSString *MinisDiagGaugeKey(MinisDiagGauge gauge) {
    switch (gauge) {
        case MinisDiagGaugeCancelGateDepth: return @"gate_depth";
        case MinisDiagGaugeURLTasks: return @"url_tasks";
        case MinisDiagGaugeAppState: return @"app_state";
        case MinisDiagGaugeISHBooted: return @"ish_booted";
        case MinisDiagGaugeISHGuestProcs: return @"guest_procs";
        case MinisDiagGaugeShellDisabled: return @"shell_disabled";
        case MinisDiagGaugeGuardPages: return @"guard_pages";
        case MinisDiagGaugeGuardMode: return @"guard_mode";
        case MinisDiagGaugeGuardHits24h: return @"guard_hits_24h";
        case MinisDiagGaugePathChangeMs: return @"path_change_ms";
        case MinisDiagGaugePathFlips60: return @"path_flips60";
        case MinisDiagGaugeGateRunMs: return @"gate_run_ms";
        case MinisDiagGaugeTeardownMs: return @"teardown_ms";
        case MinisDiagGaugeAnthPoolSessions: return @"anth_pool";
        case MinisDiagGaugeAnthReuseOff: return @"anth_reuse_off";
        case MinisDiagGaugeTxnLen: return @"txn_len";
        case MinisDiagGaugeTxnLenMax: return @"txn_len_max";
        case MinisDiagGaugeTxnTurnMax: return @"txn_turn_max";
        case MinisDiagGaugeTxnSite: return @"txn_site";
        default: return @"?";
    }
}

// MARK: - Net environment / events

/// The latest summary and the last few events: read back only through the
/// debug snapshot below.
static NSLock *g_netLock;
static NSString *g_netEnv;
static NSMutableArray<NSString *> *g_netEvents;
static NSString *g_canaryNote;

static void MinisDiagShimInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        g_netLock = [NSLock new];
        g_netEvents = [NSMutableArray arrayWithCapacity:32];
        g_canaryNote = @"not-supported";
    });
}

void minis_diag_set_net_env(const char *line) {
    MinisDiagShimInit();
    NSString *s = line ? [NSString stringWithUTF8String:line] : @"";
    if (s.length > 127) { s = [s substringToIndex:127]; }
    [g_netLock lock];
    g_netEnv = s;
    [g_netLock unlock];
}

void minis_diag_net_event(const char *line) {
    MinisDiagShimInit();
    NSString *s = line ? [NSString stringWithUTF8String:line] : @"";
    if (s.length > 119) { s = [s substringToIndex:119]; }
    [g_netLock lock];
    [g_netEvents addObject:s];
    while (g_netEvents.count > 32) { [g_netEvents removeObjectAtIndex:0]; }
    [g_netLock unlock];
}

NSString *_Nullable minis_canary_check_report(int64_t minIntervalMs) {
    (void)minIntervalMs;   // the fork has no canary registry to check
    return nil;
}

NSString *minis_diag_shim_snapshot(void) {
    MinisDiagShimInit();
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSInteger i = 0; i < MinisDiagGaugeCount; i++) {
        int64_t v = atomic_load_explicit(&g_gauges[i], memory_order_relaxed);
        if (v == 0) { continue; }
        [parts addObject:[NSString stringWithFormat:@"%@=%lld", MinisDiagGaugeKey((MinisDiagGauge)i), (long long)v]];
    }
    NSString *gauges = [parts componentsJoinedByString:@" "];
    [g_netLock lock];
    NSString *env = g_netEnv ?: @"";
    NSUInteger events = g_netEvents.count;
    NSString *lastEvent = g_netEvents.lastObject ?: @"";
    [g_netLock unlock];
    return [NSString stringWithFormat:@"gauges: %@\nnetenv: %@\nevents: %lu\nlast: %@\ncanaries: %@",
            gauges, env, (unsigned long)events, lastEvent, g_canaryNote];
}
