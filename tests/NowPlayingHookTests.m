#import "LarpNotch.h"
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <stdint.h>
#import <stdio.h>
#import <string.h>

static int findNowPlayingInsn(uint32_t out[2]) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; ++i) {
        const char *name = _dyld_get_image_name(i);
        if (name && strcmp(name, "/System/Library/PrivateFrameworks/NowPlayingUI.framework/Versions/A/NowPlayingUI") == 0) {
            intptr_t slide = _dyld_get_image_vmaddr_slide(i);
            const uint32_t *insns = (const uint32_t *)(uintptr_t)(0x2A1816E6CULL + (uint64_t)slide);
            out[0] = insns[0];
            out[1] = insns[1];
            return 1;
        }
    }
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        os_log_t log = os_log_create("com.local.larpnotch", "NowPlayingHookTests");
        NIConfig cfg = NI_DEFAULT_CONFIG;

        // Without NowPlayingUI loaded, both install and live update must safely no-op.
        if (NIInstallNowPlayingHooks(cfg, log)) {
            fprintf(stderr, "FAIL: expected NO when NowPlayingUI is not loaded\n");
            return 1;
        }
        if (NISetNowPlayingWidth(366.0)) {
            fprintf(stderr, "FAIL: expected NISetNowPlayingWidth NO when NowPlayingUI is not loaded\n");
            return 1;
        }

        if (argc == 2 && strcmp(argv[1], "--portable") == 0) {
            puts("Now Playing unloaded-framework fixture passed (host binary check excluded)");
            return 0;
        }

        void *handle = dlopen("/System/Library/PrivateFrameworks/NowPlayingUI.framework/Versions/A/NowPlayingUI", RTLD_NOW);
        if (!handle) {
            fprintf(stderr, "FAIL: dlopen(NowPlayingUI) failed: %s\n", dlerror());
            return 1;
        }

        uint32_t before[2] = {0};
        if (!findNowPlayingInsn(before) || before[0] != 0xD2DC0000u || before[1] != 0xF2E80E20u) {
            fprintf(stderr, "FAIL: unexpected original bytes: 0x%08x 0x%08x\n", before[0], before[1]);
            return 1;
        }

        if (!NIInstallNowPlayingHooks(cfg, log)) {
            fprintf(stderr, "FAIL: NIInstallNowPlayingHooks returned NO\n");
            return 1;
        }

        uint32_t after[2] = {0};
        if (!findNowPlayingInsn(after) || after[0] != 0xD2DC0000u || after[1] != 0xF2E80EC0u) {
            fprintf(stderr, "FAIL: unexpected patched bytes for 366.0: 0x%08x 0x%08x\n", after[0], after[1]);
            return 1;
        }

        // Second invocation of NIInstallNowPlayingHooks must safely no-op.
        if (NIInstallNowPlayingHooks(cfg, log)) {
            fprintf(stderr, "FAIL: expected second call to no-op\n");
            return 1;
        }

        // Live width update via NISetNowPlayingWidth must update cleanly.
        if (!NISetNowPlayingWidth(360.0)) {
            fprintf(stderr, "FAIL: NISetNowPlayingWidth(360.0) returned NO\n");
            return 1;
        }
        uint32_t updated[2] = {0};
        if (!findNowPlayingInsn(updated) || updated[0] != 0xD2D00000u || updated[1] != 0xF2E80EC0u) {
            fprintf(stderr, "FAIL: unexpected updated bytes for 360.0: 0x%08x 0x%08x\n", updated[0], updated[1]);
            return 1;
        }

        printf("NowPlayingHooks fixture passed (0x%08x 0x%08x -> 0x%08x 0x%08x -> 0x%08x 0x%08x)\n",
               before[0], before[1], after[0], after[1], updated[0], updated[1]);
        return 0;
    }
}
