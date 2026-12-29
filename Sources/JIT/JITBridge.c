// SPDX-License-Identifier: GPL-2.0-or-later
#include "JITBridge.h"
#include <unistd.h>
#include <stdlib.h>
#include <glob.h>
#include <sys/types.h>

#define CS_OPS_STATUS 0
#define CS_DEBUGGED   0x10000000

extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);

bool archos_is_cs_debugged(void) {
    uint32_t flags = 0;
    if (csops(getpid(), CS_OPS_STATUS, &flags, sizeof(flags)) != 0) {
        return false;
    }
    return (flags & CS_DEBUGGED) != 0;
}

bool archos_is_txm_present(void) {
    const char *env = getenv("HAS_TXM");
    if (env != NULL) {
        return env[0] == '1';
    }
    glob_t g = {0};
    int rc = glob("/System/Volumes/Preboot/*/usr/standalone/firmware/FUD/Ap,TrustedExecutionMonitor.img4",
                  0, NULL, &g);
    bool found = (rc == 0 && g.gl_pathc > 0);
    if (rc == 0 || rc == GLOB_ABORTED) {
        globfree(&g);
    }
    return found;
}

#if defined(__aarch64__)
__attribute__((naked)) void *archos_txm_prepare_region(void *addr, size_t size) {
    __asm__ volatile(
        "mov x16, #1\n"
        "brk #0xf00d\n"
        "ret\n"
    );
}

__attribute__((naked)) void archos_txm_detach(void) {
    __asm__ volatile(
        "mov x16, #0\n"
        "brk #0xf00d\n"
        "ret\n"
    );
}
#else
void *archos_txm_prepare_region(void *addr, size_t size) {
    (void)size;
    return addr;
}

void archos_txm_detach(void) {}
#endif
