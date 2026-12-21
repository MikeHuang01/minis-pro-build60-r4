//
//  ISHKernel+TransparentNetShim.m  (filename retained for project history)
//
//  [FEAT-261020-07] Real transparent forwarding bridge. Ported from
//  OpenMinis/ish-arm64 8a61cd5d3a6e226d6a56cfd556123b8658225f69 via
//  OpenMinis/OpenMinis tag ios-v1.17-beta-build16 (ISHKernel.m). This replaces
//  R12's no-op shim: guest TCP/UDP/DNS are now forwarded by deps/ish/fs/xnet.c
//  through the app's local entry (proxies and the embedded Tailscale node).
//

#import <Foundation/Foundation.h>
#import "ISHKernel.h"
#include "ish/fs/xnet.h"

// Copies an NSArray of strings into a C array that lives as long as `keep`;
// ish_xnet_* copies the strings before returning.
static const char **xnet_c_strings(NSArray<NSString *> *list, NSMutableArray *keep) {
    if (list.count == 0)
        return NULL;
    const char **out = calloc(list.count, sizeof(char *));
    for (NSUInteger i = 0; i < list.count; i++) {
        NSData *d = [list[i] dataUsingEncoding:NSUTF8StringEncoding];
        NSMutableData *z = [d mutableCopy];
        [z appendBytes:"" length:1];
        [keep addObject:z];
        out[i] = z.bytes;
    }
    return out;
}

@implementation ISHKernel (TransparentNet)

+ (int)xnetConfigureEntryPort:(uint16_t)port
                     username:(NSString *)username
                     password:(NSString *)password
                 appendConnID:(BOOL)appendConnID {
    return ish_xnet_configure(port, username.UTF8String, password.UTF8String, appendConnID);
}

+ (int)xnetSetRoutesGeneration:(uint64_t)generation
                          hook:(NSArray<NSString *> *)hook
                        exempt:(NSArray<NSString *> *)exempt
                     selfAddrs:(NSArray<NSString *> *)selfAddrs
                    failClosed:(BOOL)failClosed {
    NSMutableArray *keep = [NSMutableArray array];
    const char **h = xnet_c_strings(hook, keep);
    const char **e = xnet_c_strings(exempt, keep);
    const char **s = xnet_c_strings(selfAddrs, keep);
    // dns_intercept is reserved for UDP (stage 2) and ignored by the kernel.
    int err = ish_xnet_set_routes(generation, h, hook.count, e, exempt.count, false,
                                  s, selfAddrs.count, failClosed);
    free(h);
    free(e);
    free(s);
    return err;
}

+ (int)xnetSetRoutesGeneration:(uint64_t)generation
                          hook:(NSArray<NSString *> *)hook
                        exempt:(NSArray<NSString *> *)exempt
                       udpHook:(NSArray<NSString *> *)udpHook
                     resolvers:(NSArray<NSString *> *)resolvers
                  dnsIntercept:(BOOL)dnsIntercept
                     selfAddrs:(NSArray<NSString *> *)selfAddrs
                    failClosed:(BOOL)failClosed {
    NSMutableArray *keep = [NSMutableArray array];
    struct ish_xnet_routes r = {
        .generation = generation,
        .hook = xnet_c_strings(hook, keep), .hook_count = hook.count,
        .exempt = xnet_c_strings(exempt, keep), .exempt_count = exempt.count,
        .udp_hook = xnet_c_strings(udpHook, keep), .udp_hook_count = udpHook.count,
        .resolvers = xnet_c_strings(resolvers, keep), .resolver_count = resolvers.count,
        .self_addrs = xnet_c_strings(selfAddrs, keep), .self_count = selfAddrs.count,
        .dns_intercept = dnsIntercept,
        .fail_closed = failClosed,
    };
    int err = ish_xnet_set_routes2(&r);
    free((void *) r.hook);
    free((void *) r.exempt);
    free((void *) r.udp_hook);
    free((void *) r.resolvers);
    free((void *) r.self_addrs);
    return err;
}

+ (NSArray<NSString *> *)xnetGuestResolvers {
    // Fork adaptation: MinisLibraryDirectory() is not present in this older
    // Objective-C core; resolve the same Library directory directly.
    NSString *library = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) firstObject];
    if (library == nil) return @[];
    NSString *path = [library stringByAppendingPathComponent:@"MinisChat/dns/resolv.conf"];
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *raw in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSArray<NSString *> *f = [[raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
                                  componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (f.count < 2 || ![f[0] isEqualToString:@"nameserver"])
            continue;
        NSString *addr = [f[1] componentsSeparatedByString:@"%"].firstObject;
        if (addr.length > 0 && ![out containsObject:addr])
            [out addObject:addr];
    }
    return out;
}

+ (void)xnetSetEnabled:(BOOL)enabled {
    ish_xnet_set_enabled(enabled);
}

+ (BOOL)xnetEnabled {
    return ish_xnet_enabled();
}

+ (NSDictionary<NSString *, NSNumber *> *)xnetStats {
    struct ish_xnet_stats st;
    memset(&st, 0, sizeof(st));
    ish_xnet_stats(&st);
    return @{
        @"enabled": @(st.enabled), @"configured": @(st.configured), @"supported": @(st.supported),
        @"generation": @(st.generation), @"hook_prefixes": @(st.hook_prefixes),
        @"exempt_prefixes": @(st.exempt_prefixes),
        @"hooked": @(st.hooked), @"pass_no_match": @(st.pass_no_match), @"pass_exempt": @(st.pass_exempt),
        @"pass_local": @(st.pass_local), @"pass_bound": @(st.pass_bound),
        @"pass_entry_down": @(st.pass_entry_down), @"pass_unconfigured": @(st.pass_unconfigured),
        @"refused_closed": @(st.refused_closed),
        @"connected": @(st.connected), @"fail_refused": @(st.fail_refused),
        @"fail_host_unreach": @(st.fail_host_unreach), @"fail_net_unreach": @(st.fail_net_unreach),
        @"fail_timeout": @(st.fail_timeout), @"fail_denied": @(st.fail_denied),
        @"fail_other": @(st.fail_other), @"fail_entry": @(st.fail_entry),
        @"cancelled": @(st.cancelled), @"entry_down_events": @(st.entry_down_events),
        @"pending": @(st.pending),
        @"dns_intercept": @(st.dns_intercept), @"udp_hook_prefixes": @(st.udp_hook_prefixes),
        @"resolvers": @(st.resolvers), @"pass_resolver": @(st.pass_resolver),
        @"dns_tcp_hooked": @(st.dns_tcp_hooked), @"udp_sent": @(st.udp_sent),
        @"udp_dns_sent": @(st.udp_dns_sent), @"udp_received": @(st.udp_received),
        @"udp_dropped": @(st.udp_dropped), @"udp_pass_no_match": @(st.udp_pass_no_match),
        @"udp_pass_exempt": @(st.udp_pass_exempt), @"udp_pass_local": @(st.udp_pass_local),
        @"udp_pass_bound": @(st.udp_pass_bound), @"udp_pass_proxy_route": @(st.udp_pass_proxy_route),
        @"udp_pass_v6only": @(st.udp_pass_v6only), @"udp_pass_entry_down": @(st.udp_pass_entry_down),
        @"udp_refused_closed": @(st.udp_refused_closed), @"udp_too_big": @(st.udp_too_big),
        @"udp_assoc_opened": @(st.udp_assoc_opened), @"udp_assoc_failed": @(st.udp_assoc_failed),
        @"udp_assoc_renewed": @(st.udp_assoc_renewed), @"udp_assoc_active": @(st.udp_assoc_active),
    };
}

+ (NSString *)xnetDescribe {
    char buf[4096];
    ish_xnet_describe(buf, sizeof(buf));
    return [NSString stringWithUTF8String:buf] ?: @"";
}

@end
