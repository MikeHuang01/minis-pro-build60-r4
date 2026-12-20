//
//  ISHKernel+TransparentNetShim.m
//
//  See ISHKernel+TransparentNetShim.h. The five selectors ShellTransparentNet
//  calls, answered for a fork whose iSH has no xnet probes: nothing is hooked
//  and nothing is reported, but the calls are safe from any thread and before
//  or after the kernel boots (upstream's are too).
//

#import "ISHKernel+TransparentNetShim.h"
#import "ISHKernel.h"

@implementation ISHKernel (MinisTransparentNetShim)

/// Configured with port 0 / no password = unconfigured: nothing is hooked, so
/// there is nothing to fail either. Returns 0 (success) so the caller's
/// `state.configured` reflects "no entry" rather than an error.
+ (int)xnetConfigureEntryPort:(uint16_t)port
                     username:(NSString *)username
                     password:(nullable NSString *)password
                 appendConnID:(BOOL)appendConnID {
    (void)port; (void)username; (void)password; (void)appendConnID;
    return 0;
}

/// The 5-argument snapshot. No hook list is installed: an empty route set.
+ (int)xnetSetRoutesGeneration:(uint64_t)generation
                          hook:(NSArray<NSString *> *)hook
                        exempt:(NSArray<NSString *> *)exempt
                     selfAddrs:(NSArray<NSString *> *)selfAddrs
                    failClosed:(BOOL)failClosed {
    (void)generation; (void)hook; (void)exempt; (void)selfAddrs; (void)failClosed;
    return 0;
}

/// [T-xnet-stage2] The 8-argument snapshot (udp + DNS). Same answer.
+ (int)xnetSetRoutesGeneration:(uint64_t)generation
                          hook:(NSArray<NSString *> *)hook
                        exempt:(NSArray<NSString *> *)exempt
                       udpHook:(NSArray<NSString *> *)udpHook
                     resolvers:(NSArray<NSString *> *)resolvers
                  dnsIntercept:(BOOL)dnsIntercept
                     selfAddrs:(NSArray<NSString *> *)selfAddrs
                    failClosed:(BOOL)failClosed {
    (void)generation; (void)hook; (void)exempt; (void)udpHook;
    (void)resolvers; (void)dnsIntercept; (void)selfAddrs; (void)failClosed;
    return 0;
}

/// No guest resolv.conf reader here: the caller falls back to its own list
/// (ShellTransparentNet passes this to nethub's HookRoutes2, which treats an
/// empty list as "no name is DNS-intercepted").
+ (NSArray<NSString *> *)xnetGuestResolvers {
    return @[];
}

/// Nothing is hooked in this build; the switch is remembered only so the
/// caller's state machine does not flap. `+xnetEnabled` reports it back.
static BOOL gMinisXnetShimEnabled = NO;

+ (void)xnetSetEnabled:(BOOL)enabled {
    gMinisXnetShimEnabled = enabled;
}

+ (BOOL)xnetEnabled {
    return gMinisXnetShimEnabled;
}

/// Present, so the Diagnose page's "shell hook" row says why it is off rather
/// than claiming forwarding is active. `supported: 0` is the key
/// ShellTransparentNet.diagnoseItems() reads for exactly that message ("this
/// iSH build cannot hook connections"), so the page is honest by construction.
+ (NSDictionary<NSString *, NSNumber *> *)xnetStats {
    return @{ @"supported": @0,
              @"enabled": @(gMinisXnetShimEnabled ? 1 : 0),
              @"configured": @0,
              @"generation": @0,
              @"hook_prefixes": @0,
              @"exempt_prefixes": @0,
              @"udp_hook_prefixes": @0,
              @"dns_intercept": @0,
              @"hooked": @0,
              @"connected": @0,
              @"cancelled": @0,
              @"pending": @0,
              @"entry_down_events": @0,
              @"pass_entry_down": @0,
              @"refused_closed": @0,
              @"pass_no_match": @0,
              @"pass_exempt": @0,
              @"pass_local": @0,
              @"pass_bound": @0,
              @"pass_resolver": @0,
              @"fail_refused": @0,
              @"fail_host_unreach": @0,
              @"fail_net_unreach": @0,
              @"fail_timeout": @0,
              @"fail_denied": @0,
              @"fail_entry": @0,
              @"fail_other": @0,
              @"udp_sent": @0,
              @"udp_received": @0,
              @"udp_dropped": @0,
              @"udp_too_big": @0,
              @"udp_assoc_active": @0,
              @"udp_assoc_opened": @0,
              @"udp_assoc_failed": @0,
              @"udp_assoc_renewed": @0 };
}

+ (NSString *)xnetDescribe {
    return @"supported 0\nenabled 0\nnote this build has no transparent forwarding (deps/ish fs/xnet.c absent)";
}

@end
