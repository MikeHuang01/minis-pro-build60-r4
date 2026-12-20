//
//  ISHKernel+TransparentNetShim.h
//
//  [T-xnet-stage2] The `ISHKernel (TransparentNet)` surface the Network module
//  calls, for a fork whose iSH has no xnet probes.
//
//  Upstream OpenMinis carries a transparent-forwarding layer in the kernel
//  (`deps/ish fs/xnet.c`, declared as `ISHKernel (TransparentNet)` there):
//  a guest connect() whose destination matches a hook prefix is handed to the
//  app's local SOCKS5 entry instead of going out on the real interface, which
//  is what makes proxies and Tailscale work for programs that ignore
//  http_proxy (ssh, nc, static binaries).
//
//  This fork's deps/ish has no xnet at all (no fs/xnet.c, no such category),
//  so ShellTransparentNet.swift has nothing to call. This shim answers exactly
//  those selectors, in the same shape, reporting "nothing configured".
//
//  Effect on Settings > Network: shells keep working, and they still honour
//  ALL_PROXY / HTTP_PROXY / HTTPS_PROXY (the entry's own proxy front), so
//  curl, wget, apk and pip follow the route. What is lost is the forwarding of
//  connections from programs that read no proxy variable. `xnetStats` reports
//  `supported: 0`, which is the key ShellTransparentNet.diagnoseItems() already
//  reads to print "this iSH build cannot hook connections" - so the Diagnose
//  page states the loss instead of claiming forwarding is active.
//

#ifndef ISHKernel_TransparentNetShim_h
#define ISHKernel_TransparentNetShim_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// `ISHKernel` itself is declared in the iSH group (`src/ios/iSH/ISHKernel.h`),
/// which the bridging header imports before this file. A forward declaration
/// keeps this header independent of that order and of the header search path.
@class ISHKernel;

@interface ISHKernel (MinisTransparentNetShim)

/// The entry; port 0 or a nil password unconfigures (nothing is hooked).
/// Returns 0 or a negative errno; always 0 here.
+ (int)xnetConfigureEntryPort:(uint16_t)port
                     username:(NSString *)username
                     password:(nullable NSString *)password
                 appendConnID:(BOOL)appendConnID;

/// The route snapshot. Returns 0, or a negative errno; always 0 here.
+ (int)xnetSetRoutesGeneration:(uint64_t)generation
                          hook:(NSArray<NSString *> *)hook
                        exempt:(NSArray<NSString *> *)exempt
                     selfAddrs:(NSArray<NSString *> *)selfAddrs
                    failClosed:(BOOL)failClosed;

/// [T-xnet-stage2] The full snapshot (udp + DNS). Same answer.
+ (int)xnetSetRoutesGeneration:(uint64_t)generation
                          hook:(NSArray<NSString *> *)hook
                        exempt:(NSArray<NSString *> *)exempt
                       udpHook:(NSArray<NSString *> *)udpHook
                     resolvers:(NSArray<NSString *> *)resolvers
                  dnsIntercept:(BOOL)dnsIntercept
                     selfAddrs:(NSArray<NSString *> *)selfAddrs
                    failClosed:(BOOL)failClosed;

/// The nameservers of the shell's /etc/resolv.conf. Empty here.
+ (NSArray<NSString *> *)xnetGuestResolvers;

+ (void)xnetSetEnabled:(BOOL)enabled;
+ (BOOL)xnetEnabled;

/// ish_xnet_stats as numbers. `supported: 0` - nothing can be hooked.
+ (NSDictionary<NSString *, NSNumber *> *)xnetStats;

/// The same as "key value" lines (/proc/ish/xnet).
+ (NSString *)xnetDescribe;

@end

NS_ASSUME_NONNULL_END

#endif /* ISHKernel_TransparentNetShim_h */
