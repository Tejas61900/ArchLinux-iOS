// SPDX-License-Identifier: GPL-2.0-or-later
#ifndef JITBridge_h
#define JITBridge_h

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <os/proc.h>

bool archos_is_cs_debugged(void);
bool archos_is_p_traced(void);
bool archos_is_txm_present(void);
void *archos_txm_prepare_region(void *addr, size_t size);
void archos_txm_detach(void);

// Dynamic QEMU runtime launcher (dlopen + dlsym on UTM's qemu-aarch64-softmmu.framework)
bool archos_qemu_start(const char *framework_path,
                       const char *stderr_log_path,
                       int argc,
                       const char *const *argv,
                       char *err_buf,
                       size_t err_buf_len);
bool archos_qemu_is_running(void);

#endif /* JITBridge_h */
