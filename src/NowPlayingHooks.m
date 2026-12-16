#import "LarpNotch.h"
#import <libkern/OSCacheControl.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/mach.h>
#import <math.h>
#import <stdatomic.h>
#import <stdint.h>
#import <string.h>

// NowPlayingUI.NowPlayingActivitySurface.body.getter on macOS 27.3 (26C60),
// UUID 19AE7FC9-0E33-369A-A429-27AFAA5A10EC (see reports/now-playing-width.md):
//   0x2A1816E6C: 0xD2DC0000  mov  x0, #0xe00000000000  ; movz x0, #0xe000, lsl #32
//   0x2A1816E70: 0xF2E80E20  movk x0, #0x4071, lsl #48  ; 286.0 (0x4071e00000000000)
//   0x2A1816E74: 0x52800001  mov  w1, #0x0
//   0x2A1816E78: 0xD2800002  mov  x2, #0x0
//   0x2A1816E7C: 0x52800023  mov  w3, #0x1
static const char *const kNowPlayingUIImagePath =
    "/System/Library/PrivateFrameworks/NowPlayingUI.framework/Versions/A/NowPlayingUI";
static const uint64_t kWidthInsnUnslidAddr = 0x2A1816E6CULL;
static const uint32_t kExpectedInsns[5] = {
    0xD2DC0000u, // movz x0, #0xe000, lsl #32
    0xF2E80E20u, // movk x0, #0x4071, lsl #48
    0x52800001u, // mov  w1, #0x0
    0xD2800002u, // mov  x2, #0x0
    0x52800023u, // mov  w3, #0x1
};

static atomic_bool installed;

static void encodeMovDoubleX0(double value, uint32_t out[2]) {
    uint64_t bits = 0;
    memcpy(&bits, &value, sizeof bits);
    // Round to top 32 IEEE-754 bits so any configured width fits in MOVZ(lsl #32) + MOVK(lsl #48).
    uint64_t rounded = (bits + 0x80000000ULL) & 0xFFFFFFFF00000000ULL;
    uint32_t imm32 = (uint32_t)((rounded >> 32) & 0xFFFFu);
    uint32_t imm48 = (uint32_t)((rounded >> 48) & 0xFFFFu);
    out[0] = 0xD2C00000u | (imm32 << 5);
    out[1] = 0xF2E00000u | (imm48 << 5);
}

static double decodeMovDoubleX0(uint32_t insn0, uint32_t insn1) {
    uint64_t imm32 = (insn0 >> 5) & 0xFFFFu;
    uint64_t imm48 = (insn1 >> 5) & 0xFFFFu;
    uint64_t bits = (imm48 << 48) | (imm32 << 32);
    double value = 0;
    memcpy(&value, &bits, sizeof value);
    return value;
}

static BOOL addressInTextSegment(const struct mach_header_64 *header, uint64_t unslidAddr, uint64_t len) {
    if (!header || header->magic != MH_MAGIC_64) return NO;
    const uint8_t *cursor = (const uint8_t *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        const struct load_command *cmd = (const struct load_command *)cursor;
        if (cmd->cmdsize == 0) break;
        if (cmd->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)cmd;
            if (strncmp(seg->segname, "__TEXT", sizeof seg->segname) == 0) {
                return unslidAddr >= seg->vmaddr &&
                       unslidAddr - seg->vmaddr <= seg->vmsize &&
                       len <= seg->vmsize - (unslidAddr - seg->vmaddr);
            }
        }
        cursor += cmd->cmdsize;
    }
    return NO;
}

static BOOL findNowPlayingUI(const struct mach_header_64 **outHeader, intptr_t *outSlide) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; ++i) {
        const char *name = _dyld_get_image_name(i);
        if (name && strcmp(name, kNowPlayingUIImagePath) == 0) {
            *outHeader = (const struct mach_header_64 *)_dyld_get_image_header(i);
            *outSlide = _dyld_get_image_vmaddr_slide(i);
            return YES;
        }
    }
    return NO;
}

static BOOL patchNowPlayingWidth(double targetWidth, BOOL requireOriginal286, os_log_t log) {
    if (!isfinite(targetWidth) || targetWidth <= 0 || targetWidth > 1024.0) {
        os_log_error(log, "Invalid nowPlayingWidth=%.2f, skipping NowPlayingUI patch", targetWidth);
        return NO;
    }

    const struct mach_header_64 *header = NULL;
    intptr_t slide = 0;
    if (!findNowPlayingUI(&header, &slide)) {
        os_log_error(log, "NowPlayingUI image not loaded, skipping width patch");
        return NO;
    }

    if (!addressInTextSegment(header, kWidthInsnUnslidAddr, sizeof kExpectedInsns)) {
        os_log_error(log, "NowPlayingUI unslid address 0x%llx outside __TEXT, skipping patch",
                     (unsigned long long)kWidthInsnUnslidAddr);
        return NO;
    }

    uintptr_t liveAddr = (uintptr_t)(kWidthInsnUnslidAddr + (uint64_t)slide);
    uint32_t *insns = (uint32_t *)liveAddr;

    if (requireOriginal286) {
        if (memcmp(insns, kExpectedInsns, sizeof kExpectedInsns) != 0) {
            os_log_error(log, "NowPlayingUI bytes at %p (unslid 0x%llx, slide 0x%llx) did not match expected 286.0 instructions "
                              "(got 0x%08x 0x%08x 0x%08x 0x%08x 0x%08x), skipping patch",
                         (void *)liveAddr, (unsigned long long)kWidthInsnUnslidAddr, (unsigned long long)slide,
                         insns[0], insns[1], insns[2], insns[3], insns[4]);
            return NO;
        }
    } else {
        BOOL validMovPair = ((insns[0] & 0xFFE0001Fu) == 0xD2C00000u) &&
                            ((insns[1] & 0xFFE0001Fu) == 0xF2E00000u);
        BOOL validTail = memcmp(insns + 2, kExpectedInsns + 2, 3 * sizeof(uint32_t)) == 0;
        if (!validMovPair || !validTail) {
            os_log_error(log, "NowPlayingUI bytes at %p did not match MOVZ/MOVK + context, skipping live update",
                         (void *)liveAddr);
            return NO;
        }
    }

    uint32_t before0 = insns[0], before1 = insns[1];
    double beforeWidth = decodeMovDoubleX0(before0, before1);
    uint32_t patched[2];
    encodeMovDoubleX0(targetWidth, patched);

    vm_address_t pageStart = trunc_page(liveAddr);
    vm_size_t pageSpan = round_page(liveAddr + sizeof patched) - pageStart;
    kern_return_t kr = vm_protect(mach_task_self(), pageStart, pageSpan, FALSE,
                                  VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        os_log_error(log, "NowPlayingUI vm_protect(RW|COPY) failed at %p: %{public}s (%d)",
                     (void *)liveAddr, mach_error_string(kr), kr);
        return NO;
    }

    insns[0] = patched[0];
    insns[1] = patched[1];

    kr = vm_protect(mach_task_self(), pageStart, pageSpan, FALSE,
                    VM_PROT_READ | VM_PROT_EXECUTE);
    sys_icache_invalidate(insns, sizeof patched);
    if (kr != KERN_SUCCESS) {
        os_log_error(log, "NowPlayingUI vm_protect(RX) restore failed at %p: %{public}s (%d)",
                     (void *)liveAddr, mach_error_string(kr), kr);
        return NO;
    }

    double afterWidth = decodeMovDoubleX0(insns[0], insns[1]);
    atomic_store(&installed, true);
    os_log(log, "Patched NowPlayingUI width at %p (unslid 0x%llx, slide 0x%llx): "
                "%.2f pt (0x%08x 0x%08x) -> %.2f pt (0x%08x 0x%08x)",
           (void *)liveAddr, (unsigned long long)kWidthInsnUnslidAddr, (unsigned long long)slide,
           beforeWidth, before0, before1,
           afterWidth, insns[0], insns[1]);
    return YES;
}

BOOL NIInstallNowPlayingHooks(NIConfig config, os_log_t log) {
    if (atomic_load(&installed)) {
        os_log(log, "NowPlayingUI width patch already installed, skipping");
        return NO;
    }
    return patchNowPlayingWidth(config.nowPlayingWidth, YES, log);
}

__attribute__((visibility("default")))
BOOL NISetNowPlayingWidth(double width) {
    os_log_t log = os_log_create("com.local.larpnotch", "MediaRemoteUIService");
    const BOOL requireOriginal286 = !atomic_load(&installed);
    return patchNowPlayingWidth(width, requireOriginal286, log);
}
