// SPDX-License-Identifier: GPL-2.0-or-later
#include "JITBridge.h"
#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <glob.h>
#include <sys/sysctl.h>
#include <sys/types.h>

#define CS_OPS_STATUS 0
#define CS_DEBUGGED   0x10000000

extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
extern char **environ;

bool archos_is_cs_debugged(void) {
    uint32_t flags = 0;
    if (csops(getpid(), CS_OPS_STATUS, &flags, sizeof(flags)) != 0) {
        return false;
    }
    return (flags & CS_DEBUGGED) != 0;
}

bool archos_is_p_traced(void) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
    struct kinfo_proc info;
    memset(&info, 0, sizeof(info));
    size_t size = sizeof(info);
    if (sysctl(mib, 4, &info, &size, NULL, 0) != 0) {
        return false;
    }
    return (info.kp_proc.p_flag & P_TRACED) != 0;
}

static bool archos_machine_requires_txm_on_ios26(void) {
    char machine[64] = {0};
    size_t len = sizeof(machine) - 1;
    if (sysctlbyname("hw.machine", machine, &len, NULL, 0) != 0) {
        return true;
    }
    // iOS 27 enforces TXM on every supported device except A12Z iPad Pros (iPad8,11 / iPad8,12)
    if (__builtin_available(iOS 27.0, *)) {
        if (strcmp(machine, "iPad8,11") == 0 || strcmp(machine, "iPad8,12") == 0) {
            return false;
        }
        return true;
    }
    // iOS 26 enforces TXM on A15+ iPhones (iPhone14,x and newer) and M2+ iPads (iPad14,x and newer)
    if (__builtin_available(iOS 26.0, *)) {
        int major = 0;
        if (sscanf(machine, "iPhone%d,", &major) == 1) {
            return major >= 14;
        }
        if (sscanf(machine, "iPad%d,", &major) == 1) {
            return major >= 14;
        }
        return true;
    }
    return false;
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
    if (found) {
        return true;
    }
    // Sandbox blocks reading /System/Volumes/Preboot on stock iOS 26/27; fall back to OS + hardware table
    return archos_machine_requires_txm_on_ios26();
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

// MARK: - Dynamic QEMU Launcher (UTM qemu-aarch64-softmmu.framework)

typedef int (*archos_qemu_init_fn)(int argc, const char *argv[], const char *envp[]);
typedef int (*archos_qemu_main_loop_fn)(void);
typedef void (*archos_qemu_cleanup_fn)(void);

typedef struct {
    void *dl_handle;
    archos_qemu_init_fn qemu_init;
    archos_qemu_main_loop_fn qemu_main_loop;
    archos_qemu_cleanup_fn qemu_cleanup;
    int argc;
    char **argv;
} archos_qemu_ctx_t;

static atomic_bool g_qemu_running = false;

static void archos_free_ctx(archos_qemu_ctx_t *ctx) {
    if (!ctx) return;
    if (ctx->argv) {
        for (int i = 0; i < ctx->argc; i++) {
            free(ctx->argv[i]);
        }
        free(ctx->argv);
    }
    free(ctx);
}

static void *archos_qemu_thread_main(void *opaque) {
    archos_qemu_ctx_t *ctx = (archos_qemu_ctx_t *)opaque;
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    if (ctx && ctx->qemu_init && ctx->qemu_main_loop && ctx->qemu_cleanup) {
        fprintf(stderr, "[ArchOS] Invoking qemu_init(argc=%d, cs_debugged=%d, p_traced=%d, txm=%d)...\n",
                ctx->argc,
                archos_is_cs_debugged() ? 1 : 0,
                archos_is_p_traced() ? 1 : 0,
                archos_is_txm_present() ? 1 : 0);
        fflush(stderr);
        int rc = ctx->qemu_init(ctx->argc, (const char **)ctx->argv, (const char **)environ);
        fprintf(stderr, "[ArchOS] qemu_init returned %d (cs_debugged=%d, p_traced=%d)\n",
                rc,
                archos_is_cs_debugged() ? 1 : 0,
                archos_is_p_traced() ? 1 : 0);
        fflush(stderr);
        if (rc == 0) {
            fprintf(stderr, "[ArchOS] Entering qemu_main_loop()...\n");
            fflush(stderr);
            int loop_rc = ctx->qemu_main_loop();
            fprintf(stderr, "[ArchOS] qemu_main_loop() exited (rc=%d), running qemu_cleanup()...\n", loop_rc);
            fflush(stderr);
            ctx->qemu_cleanup();
            fprintf(stderr, "[ArchOS] qemu_cleanup() finished.\n");
            fflush(stderr);
        }
    }
    atomic_store(&g_qemu_running, false);
    archos_free_ctx(ctx);
    return NULL;
}

bool archos_qemu_is_running(void) {
    return atomic_load(&g_qemu_running);
}

bool archos_qemu_start(const char *framework_path,
                       const char *stderr_log_path,
                       int argc,
                       const char *const *argv,
                       char *err_buf,
                       size_t err_buf_len) {
    if (err_buf && err_buf_len > 0) {
        err_buf[0] = '\0';
    }
    if (!framework_path || argc <= 0 || !argv) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, err_buf_len, "Invalid QEMU launch arguments.");
        }
        return false;
    }

    bool expected = false;
    if (!atomic_compare_exchange_strong(&g_qemu_running, &expected, true)) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, err_buf_len, "QEMU instance is already running.");
        }
        return false;
    }

    if (stderr_log_path && stderr_log_path[0] != '\0') {
        int fd = open(stderr_log_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd >= 0) {
            dup2(fd, STDOUT_FILENO);
            dup2(fd, STDERR_FILENO);
            close(fd);
            fprintf(stderr, "[ArchOS] Starting QEMU runtime: %s\n", framework_path);
            for (int i = 0; i < argc; i++) {
                fprintf(stderr, "  argv[%d] = %s\n", i, argv[i] ? argv[i] : "(null)");
            }
            fflush(stderr);
        }
    }

    void *handle = dlopen(framework_path, RTLD_LOCAL | RTLD_LAZY | RTLD_FIRST);
    if (!handle) {
        const char *dle = dlerror();
        fprintf(stderr, "[ArchOS] dlopen failed: %s\n", dle ? dle : "unknown error");
        fflush(stderr);
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, err_buf_len, "dlopen failed: %s", dle ? dle : "unknown error");
        }
        atomic_store(&g_qemu_running, false);
        return false;
    }

    archos_qemu_init_fn init_fn = (archos_qemu_init_fn)dlsym(handle, "qemu_init");
    archos_qemu_main_loop_fn loop_fn = (archos_qemu_main_loop_fn)dlsym(handle, "qemu_main_loop");
    archos_qemu_cleanup_fn cleanup_fn = (archos_qemu_cleanup_fn)dlsym(handle, "qemu_cleanup");
    if (!init_fn || !loop_fn || !cleanup_fn) {
        fprintf(stderr, "[ArchOS] Missing QEMU entry symbols.\n");
        fflush(stderr);
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, err_buf_len, "Missing QEMU entry symbols (qemu_init/qemu_main_loop/qemu_cleanup).");
        }
        dlclose(handle);
        atomic_store(&g_qemu_running, false);
        return false;
    }

    archos_qemu_ctx_t *ctx = (archos_qemu_ctx_t *)calloc(1, sizeof(archos_qemu_ctx_t));
    if (!ctx) {
        dlclose(handle);
        atomic_store(&g_qemu_running, false);
        return false;
    }
    ctx->dl_handle = handle;
    ctx->qemu_init = init_fn;
    ctx->qemu_main_loop = loop_fn;
    ctx->qemu_cleanup = cleanup_fn;
    ctx->argc = argc;
    ctx->argv = (char **)calloc((size_t)argc + 1, sizeof(char *));
    if (!ctx->argv) {
        archos_free_ctx(ctx);
        dlclose(handle);
        atomic_store(&g_qemu_running, false);
        return false;
    }
    for (int i = 0; i < argc; i++) {
        ctx->argv[i] = strdup(argv[i] ? argv[i] : "");
    }

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_attr_setstacksize(&attr, 16 * 1024 * 1024);

    pthread_t tid;
    int prc = pthread_create(&tid, &attr, archos_qemu_thread_main, ctx);
    pthread_attr_destroy(&attr);
    if (prc != 0) {
        fprintf(stderr, "[ArchOS] pthread_create failed (%d).\n", prc);
        fflush(stderr);
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, err_buf_len, "pthread_create failed (%d).", prc);
        }
        archos_free_ctx(ctx);
        dlclose(handle);
        atomic_store(&g_qemu_running, false);
        return false;
    }

    return true;
}
