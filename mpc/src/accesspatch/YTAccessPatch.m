#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/mach.h>
#import <sys/mman.h>
#import <stdint.h>
#import <string.h>
#import <libkern/OSCacheControl.h>
#import <errno.h>

// In-memory activation of YTPlus's premium/access gate on the official smooth
// binary, without modifying YTLite.dylib on disk.

static uint8_t *gBase = NULL;

static BOOL hook_fn_1(void) { return YES; }
static id hook_status_str(void) { return @"Active"; }

static BOOL patch16(uintptr_t addr, void *target, const char *label) {
    uintptr_t page = addr & ~(uintptr_t)(getpagesize() - 1);
    size_t len = (addr + 16) - page;
    kern_return_t kr = vm_protect(mach_task_self(), page, len, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        int rc = mprotect((void *)page, len, PROT_READ | PROT_WRITE | PROT_EXEC);
        if (rc != 0) {
            NSLog(@"[YTAccessPatch] %s: memory protection failed kr=%d errno=%d", label, kr, errno);
            return NO;
        }
    }
    uint32_t ldr_x16_8 = 0x58000050; // ldr x16, #8 (PC+8 -> literal at +8)
    uint32_t br_x16    = 0xd61f0200; // br x16
    uint32_t words[2] = { ldr_x16_8, br_x16 };
    memcpy((void *)addr, words, 8);
    uint64_t dest = (uint64_t)(uintptr_t)target;
    memcpy((void *)(addr + 8), &dest, 8);
    msync((void *)page, len, MS_SYNC);
    sys_icache_invalidate((void *)addr, 16);
    sys_dcache_flush((void *)addr, 16);
    vm_protect(mach_task_self(), page, len, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
    NSLog(@"[YTAccessPatch] %s patched at %p -> %p", label, (void *)addr, target);
    return YES;
}

static void apply_access_flags(void) {
    if (!gBase) return;
    // Subscription/active flag byte read by plan/getter gates.
    volatile uint8_t *flagActive = (volatile uint8_t *)(gBase + 0x23a94b0);
    if (*flagActive != 1) *flagActive = 1;
}

static void find_ytlite_base_and_patch(void) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "YTLite.dylib") && !strstr(name, "YTLiteMobileRPC")) {
            const struct mach_header_64 *mh = (const struct mach_header_64 *)_dyld_get_image_header(i);
            intptr_t slide = _dyld_get_image_vmaddr_slide(i);
            gBase = (uint8_t *)((uintptr_t)mh + (uintptr_t)slide);
            break;
        }
    }
    if (!gBase) return;

    // Only patch once (constructor). Idempotent flag writes continue via timer.
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSLog(@"[YTAccessPatch] YTLite.dylib base=%p", gBase);
        // 0xc68b8: bool getter reading flag 0x23a94b0 -> return YES
        patch16((uintptr_t)gBase + 0xc68b8, (void *)&hook_fn_1, "bool_getter(0xc68b8)");
        // 0xc8e08: bool gate used by feature wrappers -> return YES
        patch16((uintptr_t)gBase + 0xc8e08, (void *)&hook_fn_1, "feature_gate(0xc8e08)");
        // 0xc7fb4: status string ("Account Required" when nil) -> return "Active"
        patch16((uintptr_t)gBase + 0xc7fb4, (void *)&hook_status_str, "status_str(0xc7fb4)");

        apply_access_flags();
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
                apply_access_flags();
            }];
        });
        // Re-apply after initial network/license check settles.
        for (int d = 1; d <= 5; d++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d * 2 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                apply_access_flags();
            });
        }
    });
}

__attribute__((constructor)) static void yt_access_patch_init(void) {
    @autoreleasepool {
        // YTLite.dylib loads before this dylib via MPTweakLoader priority, but retry once if absent.
        find_ytlite_base_and_patch();
        if (!gBase) {
            dispatch_async(dispatch_get_main_queue(), ^{
                find_ytlite_base_and_patch();
            });
        }
    }
}
