// SPDX-License-Identifier: GPL-2.0-or-later
#ifndef JITBridge_h
#define JITBridge_h

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <os/proc.h>

bool archos_is_cs_debugged(void);
bool archos_is_txm_present(void);
void *archos_txm_prepare_region(void *addr, size_t size);
void archos_txm_detach(void);

#endif /* JITBridge_h */
