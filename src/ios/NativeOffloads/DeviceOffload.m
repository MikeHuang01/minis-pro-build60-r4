//
//  DeviceOffload.m
//  MinisApp
//
//  Native offload handler for `apple-device`.
//  Subcommands: info, battery, storage
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "NativeOffloadUtils.h"
#include "kernel/native_offload.h"
#include <unistd.h>
#include <sys/utsname.h>
#include <mach/mach.h>
#import "Minis-Swift.h"

static NSString *const TOOL_NAME = @"apple-device";

static NSString *const HELP_TEXT =
    @"apple-device - Query device information\n"
     "\n"
     "USAGE:\n"
     "  apple-device [command] [options]\n"
     "\n"
     "COMMANDS:\n"
     "  info       Full device info (model, OS, CPU, memory, disk, network)\n"
     "             (default when no command given)\n"
     "  battery    Battery level and charging state\n"
     "  storage    Disk space information\n"
     "\n"
     "OPTIONS:\n"
     "  --help, -h      Show this help message\n"
     "  --compact       Minimize JSON output\n"
     "  -q, --quiet     Output only data field\n"
     "\n"
     "EXAMPLES:\n"
     "  apple-device                   (same as: apple-device info)\n"
     "  apple-device battery\n"
     "  apple-device storage --compact\n";

static NSString *thermal_state_string(NSProcessInfoThermalState state) {
    switch (state) {
        case NSProcessInfoThermalStateNominal:  return @"nominal";
        case NSProcessInfoThermalStateFair:     return @"fair";
        case NSProcessInfoThermalStateSerious:  return @"serious";
        case NSProcessInfoThermalStateCritical: return @"critical";
        default: return @"unknown";
    }
}

static NSString *battery_state_string(UIDeviceBatteryState state) {
    switch (state) {
        case UIDeviceBatteryStateUnplugged: return @"unplugged";
        case UIDeviceBatteryStateCharging:  return @"charging";
        case UIDeviceBatteryStateFull:      return @"full";
        default: return @"unknown";
    }
}

static NSDictionary *get_battery_data(void) {
    __block NSDictionary *data;
    noff_dispatch_main_sync(^id{
        UIDevice *dev = [UIDevice currentDevice];
        BOOL wasEnabled = dev.batteryMonitoringEnabled;
        dev.batteryMonitoringEnabled = YES;

        float level = dev.batteryLevel;
        UIDeviceBatteryState state = dev.batteryState;

        if (!wasEnabled) dev.batteryMonitoringEnabled = NO;

        data = @{
            @"level": level >= 0 ? @(level) : [NSNull null],
            @"level_percent": level >= 0 ? @((int)(level * 100)) : [NSNull null],
            @"state": battery_state_string(state),
            @"monitoring_enabled": @YES,
        };
        return nil;
    });
    return data;
}

/// Report free space the way Settings → General → iPhone Storage does.
///
/// [T-ios-device-storage-purgeable #102] `NSFileSystemFreeSize` is statfs's
/// `f_bavail`, which counts PURGEABLE space (caches, evictable Photos copies,
/// re-downloadable content) as UNAVAILABLE. Settings counts it as available, so
/// on a device with a large purgeable pool the two disagree badly — the reporter
/// saw ~230 GiB missing.
///
/// `NSURLVolumeAvailableCapacityForImportantUsageKey` is Apple's answer: per the
/// SDK header it is "total available capacity for 'Important' resources,
/// INCLUDING space expected to be cleared by purging non-essential and cached
/// resources" — i.e. the Settings number. iOS 11+, and our deployment target is
/// far above that, so no availability guard is needed.
///
/// Deliberate choices:
///   - `total_bytes` stays on statfs. `NSURLVolumeTotalCapacityKey` is
///     documented as an `int`-backed NSNumber and overflows on large volumes;
///     statfs's f_blocks*f_bsize does not.
///   - The important-usage value is read as `long long` (its documented backing
///     type), NOT `unsignedLongLongValue` — a negative/sentinel value would wrap
///     to ~1.8e19 and report an absurd free size.
///   - On ANY failure we fall back to the old statfs number rather than
///     emitting 0. Reporting 0 free would read as "device is full" and could
///     make an agent delete user data. [issue #102 review note]
static NSDictionary *get_storage_data(void) {
    NSError *error = nil;
    NSDictionary *attrs = [[NSFileManager defaultManager]
        attributesOfFileSystemForPath:NSHomeDirectory()
                                error:&error];
    if (!attrs) {
        return @{@"error": error.localizedDescription ?: @"unknown"};
    }

    unsigned long long totalSpace = [attrs[NSFileSystemSize] unsignedLongLongValue];
    // statfs f_bavail — excludes purgeable. Kept as the fallback and reported
    // alongside so callers can still see the conservative figure.
    unsigned long long freeExcludingPurgeable = [attrs[NSFileSystemFreeSize] unsignedLongLongValue];

    // Preferred figure: matches Settings.
    unsigned long long freeSpace = freeExcludingPurgeable;
    BOOL includesPurgeable = NO;
    NSURL *homeURL = [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES];
    NSNumber *importantFree = nil;
    NSError *volErr = nil;
    if ([homeURL getResourceValue:&importantFree
                           forKey:NSURLVolumeAvailableCapacityForImportantUsageKey
                            error:&volErr]
        && importantFree != nil) {
        long long v = importantFree.longLongValue;
        // Guard the documented failure shapes: the key is optional and may come
        // back nil or non-positive on volumes that can't answer.
        if (v > 0) {
            freeSpace = (unsigned long long)v;
            includesPurgeable = YES;
        }
    }

    // used = total - (what the user can actually fill). Derived from the SAME
    // figure as free_bytes so used/free/usage_percent stay self-consistent;
    // otherwise usage_percent would keep the old inflated reading.
    unsigned long long usedSpace = totalSpace > freeSpace ? totalSpace - freeSpace : 0;
    // Purgeable is the gap between the two measurements. Only meaningful when
    // the important-usage read succeeded.
    unsigned long long purgeable = (includesPurgeable && freeSpace > freeExcludingPurgeable)
        ? freeSpace - freeExcludingPurgeable
        : 0;

    return @{
        @"total_bytes": @(totalSpace),
        @"free_bytes": @(freeSpace),
        @"used_bytes": @(usedSpace),
        @"total_gb": @(totalSpace / (1024.0 * 1024.0 * 1024.0)),
        @"free_gb": @(freeSpace / (1024.0 * 1024.0 * 1024.0)),
        @"used_gb": @(usedSpace / (1024.0 * 1024.0 * 1024.0)),
        @"usage_percent": totalSpace > 0 ? @((double)usedSpace / totalSpace * 100.0) : @(0),
        // Transparency fields: which measurement is in free_bytes, and the
        // conservative statfs figure for callers that must not count on purging.
        @"free_bytes_excluding_purgeable": @(freeExcludingPurgeable),
        @"purgeable_bytes": @(purgeable),
        @"free_includes_purgeable": @(includesPurgeable),
    };
}

static int cmd_info(int stdout_fd, BOOL compact, BOOL quiet) {
    __block NSDictionary *deviceData;

    noff_dispatch_main_sync(^id{
        UIDevice *dev = [UIDevice currentDevice];
        deviceData = @{
            @"name": dev.name ?: @"",
            @"system_name": dev.systemName ?: @"",
            @"system_version": dev.systemVersion ?: @"",
            @"model": dev.model ?: @"",
            @"localized_model": dev.localizedModel ?: @"",
            @"identifier_for_vendor": dev.identifierForVendor.UUIDString ?: @"",
            @"user_interface_idiom": (dev.userInterfaceIdiom == UIUserInterfaceIdiomPad) ? @"pad" : @"phone",
        };
        return nil;
    });

    struct utsname sysinfo;
    uname(&sysinfo);
    NSString *machine = [NSString stringWithCString:sysinfo.machine encoding:NSUTF8StringEncoding];

    NSProcessInfo *pi = [NSProcessInfo processInfo];
    NSUInteger physMem = pi.physicalMemory;

    // Get active memory usage
    mach_task_basic_info_data_t taskInfo;
    mach_msg_type_number_t infoCount = MACH_TASK_BASIC_INFO_COUNT;
    kern_return_t kr = task_info(mach_task_self(), MACH_TASK_BASIC_INFO,
                                  (task_info_t)&taskInfo, &infoCount);
    NSNumber *appMemory = (kr == KERN_SUCCESS) ? @(taskInfo.resident_size) : [NSNull null];

    NSMutableDictionary *data = [NSMutableDictionary dictionary];
    data[@"device"] = deviceData;
    data[@"machine"] = machine ?: @"unknown";
    data[@"processor_count"] = @(pi.processorCount);
    data[@"active_processor_count"] = @(pi.activeProcessorCount);
    data[@"physical_memory_bytes"] = @(physMem);
    data[@"physical_memory_gb"] = @(physMem / (1024.0 * 1024.0 * 1024.0));
    data[@"app_memory_bytes"] = appMemory;
    data[@"thermal_state"] = thermal_state_string(pi.thermalState);
    data[@"is_low_power_mode"] = @(pi.isLowPowerModeEnabled);
    data[@"os_version"] = pi.operatingSystemVersionString;
    data[@"uptime_seconds"] = @(pi.systemUptime);
    data[@"battery"] = get_battery_data();
    data[@"storage"] = get_storage_data();

    noff_emit_json(stdout_fd, noff_json_envelope(TOOL_NAME, @"info", data), compact, quiet);
    return NOFF_EXIT_SUCCESS;
}

static int cmd_battery(int stdout_fd, BOOL compact, BOOL quiet) {
    NSDictionary *data = get_battery_data();
    noff_emit_json(stdout_fd, noff_json_envelope(TOOL_NAME, @"battery", data), compact, quiet);
    return NOFF_EXIT_SUCCESS;
}

static int cmd_storage(int stdout_fd, BOOL compact, BOOL quiet) {
    NSDictionary *data = get_storage_data();
    noff_emit_json(stdout_fd, noff_json_envelope(TOOL_NAME, @"storage", data), compact, quiet);
    return NOFF_EXIT_SUCCESS;
}

static int device_handler(int argc, char **argv,
                           int stdin_fd, int stdout_fd, int stderr_fd) {
    if (noff_has_flag(argc, argv, "--help") || noff_has_flag(argc, argv, "-h")) {
        noff_emit_help(stderr_fd, HELP_TEXT);
        return NOFF_EXIT_SUCCESS;
    }

    BOOL compact = noff_has_flag(argc, argv, "--compact");
    BOOL quiet = noff_has_flag(argc, argv, "-q") || noff_has_flag(argc, argv, "--quiet");

    NSString *subcmd = noff_get_subcommand(argc, argv);
    if (!subcmd) {
        // [T-offload-defaults-batch-ios] Bare `apple-device` (including
        // flags-only invocations) defaults to `info` — the full-info dump is
        // the obvious "tell me about this device" intent. (Android's
        // android-device defaults to its `all` verb; the verbs differ per
        // platform but the bare-invocation behavior now matches.)
        subcmd = @"info";
    }

    if ([subcmd isEqualToString:@"info"]) {
        return cmd_info(stdout_fd, compact, quiet);
    } else if ([subcmd isEqualToString:@"battery"]) {
        return cmd_battery(stdout_fd, compact, quiet);
    } else if ([subcmd isEqualToString:@"storage"]) {
        return cmd_storage(stdout_fd, compact, quiet);
    }

    noff_emit_help(stderr_fd, HELP_TEXT);
    NSDictionary *err = noff_json_error(TOOL_NAME, subcmd,
                                         NOFF_ERR_INVALID_ARGS,
                                         [NSString stringWithFormat:@"Unknown command '%@'. Valid commands: info, battery, storage. Use --help for details.", subcmd]);
    noff_emit_json(stdout_fd, err, compact, quiet);
    return NOFF_EXIT_INVALID_ARGS;
}

// MARK: - minis-device [T-linux-device-bridge]

static NSString *const DEVICE_EXEC_HELP =
    @"minis-device - run a command on the iOS device from the Linux environment\n"
     "\n"
     "USAGE:\n"
     "  minis-device [-t SECONDS] COMMAND [ARGS...]\n"
     "  echo 'COMMAND' | minis-device [-t SECONDS]\n"
     "\n"
     "The command runs in the device shell (jailbreak / TrollStore), or in the\n"
     "built-in shell when the device has none, and its output and exit status\n"
     "come back here. Paths are device paths: /var/mobile is the device's, not\n"
     "Linux's. Linux files are at $LINUX_ROOT on the device side, and the device\n"
     "filesystem is at /var/minis/device on this side.\n"
     "Needs the Device or Hybrid runtime environment.\n"
     "\n"
     "OPTIONS:\n"
     "  -t, --timeout SECONDS   Stop the command after SECONDS (default 600)\n"
     "  -h, --help              Show this help\n"
     "\n"
     "EXAMPLES:\n"
     "  minis-device uname -a\n"
     "  minis-device 'ls -la /var/mobile/Documents | head'\n"
     "  minis-device dpkg -l | grep -i tweak\n";

/// Quote one word for the device shell, unless it is plain.
static NSString *device_exec_quote(NSString *word) {
    NSCharacterSet *plain = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%+=:,./_-"];
    if (word.length > 0 && [word rangeOfCharacterFromSet:plain.invertedSet].location == NSNotFound)
        return word;
    return [NSString stringWithFormat:@"'%@'", [word stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
}

static int device_exec_handler(int argc, char **argv, int stdin_fd, int stdout_fd, int stderr_fd) {
    @autoreleasepool {
        double timeout = 600;
        int i = 1;
        for (; i < argc; i++) {
            const char *a = argv[i];
            if (strcmp(a, "-h") == 0 || strcmp(a, "--help") == 0) {
                dprintf(stdout_fd, "%s", DEVICE_EXEC_HELP.UTF8String);
                return 0;
            } else if ((strcmp(a, "-t") == 0 || strcmp(a, "--timeout") == 0) && i + 1 < argc) {
                timeout = atof(argv[++i]);
                if (timeout <= 0) timeout = 600;
            } else if (strcmp(a, "--") == 0) {
                i++;
                break;
            } else {
                break;
            }
        }
        NSString *command;
        if (i == argc - 1) {
            // One word: a whole command line, as with `sh -c`.
            command = [NSString stringWithUTF8String:argv[i]] ?: @"";
        } else if (i < argc) {
            NSMutableArray<NSString *> *words = [NSMutableArray array];
            for (; i < argc; i++)
                [words addObject:device_exec_quote([NSString stringWithUTF8String:argv[i]] ?: @"")];
            command = [words componentsJoinedByString:@" "];
        } else {
            command = (stdin_fd >= 0 && !isatty(stdin_fd)) ? (noff_read_stdin(stdin_fd) ?: @"") : @"";
        }
        command = [command stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (command.length == 0) {
            dprintf(stderr_fd, "%s", DEVICE_EXEC_HELP.UTF8String);
            return 2;
        }
        NSDictionary *result = [DeviceExecOffloadBridge run:command timeout:timeout];
        NSString *output = result[@"output"] ?: @"";
        const char *bytes = output.UTF8String;
        if (bytes) {
            size_t left = strlen(bytes);
            while (left > 0) {
                ssize_t n = write(stdout_fd, bytes, left);
                if (n <= 0) break;
                bytes += n;
                left -= (size_t)n;
            }
        }
        long code = [result[@"exitCode"] longValue];
        if (code < 0 || code > 255) code = 1;
        return (int)code;
    }
}

static bool device_exec_abort(int sig) {
    (void)sig;
    [DeviceExecOffloadBridge cancelAll];
    return true;
}

void device_offload_register(void) {
    if (native_offload_add_handler("minis-device", device_exec_handler) == 0) {
        // No `native_offload_set_raw_argv` call here: neither the vendored iSH
        // header (deps/ish/kernel/native_offload.h) nor its implementation
        // (native_offload.c) declares or defines that symbol, so the call never
        // compiled or linked — it targeted an unimplemented iSH-side feature.
        // `device_exec_handler` receives argc/argv from its caller directly, so
        // dropping the call changes no behaviour.
        native_offload_set_abort_handler("minis-device", device_exec_abort);
        noff_ensure_guest_stub("/usr/local/bin/minis-device");
        NSLog(@"NativeOffloads: minis-device handler registered");
    } else {
        NSLog(@"NativeOffloads: failed to register minis-device handler");
    }

    int err = native_offload_add_handler("apple-device", device_handler);
    if (err == 0) {
        noff_ensure_guest_stub("/usr/local/bin/apple-device");
        NSLog(@"NativeOffloads: apple-device handler registered");
    } else {
        NSLog(@"NativeOffloads: failed to register apple-device handler (err=%d)", err);
    }
}
