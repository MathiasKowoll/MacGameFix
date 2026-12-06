/* faultstat.c: tiny macOS DYLD_INSERT_LIBRARIES helper for fh6-guarded-interp-poc/run.sh.
 * Prints task_events_info deltas (VM faults, Mach messages, syscalls, context switches) on process
 * exit so each PoC mode reports kernel-level Rosetta SMC and exception-server overhead alongside
 * wall-clock latency.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <crt_externs.h>
#include <mach/mach.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static task_events_info_data_t start_events;
static int have_start;
static int is_target;

__attribute__((constructor)) static void faultstat_init(void) {
    const char *process_filter = getenv("MGF_FAULTSTAT_MATCH");
    mach_msg_type_number_t count = TASK_EVENTS_INFO_COUNT;

    if (process_filter && process_filter[0]) {
        int argc = *_NSGetArgc();
        char **argv = *_NSGetArgv();
        for (int i = 0; i < argc; i++) {
            if (argv[i] && strstr(argv[i], process_filter)) {
                is_target = 1;
                break;
            }
        }
    } else {
        is_target = 1;
    }

    if (!is_target) return;
    if (task_info(mach_task_self(), TASK_EVENTS_INFO, (task_info_t)&start_events, &count) == KERN_SUCCESS)
        have_start = 1;
}

__attribute__((destructor)) static void faultstat_fini(void) {
    const char *tag = getenv("MGF_FAULTSTAT_TAG");
    task_events_info_data_t end_events;
    mach_msg_type_number_t count = TASK_EVENTS_INFO_COUNT;

    if (!is_target || !have_start || !tag) return;
    if (task_info(mach_task_self(), TASK_EVENTS_INFO, (task_info_t)&end_events, &count) != KERN_SUCCESS)
        return;

    fprintf(stderr, "KERNEL[%s]: faults=%d msg_sent=%d mach_sc=%d unix_sc=%d csw=%d\n",
            tag,
            end_events.faults - start_events.faults,
            end_events.messages_sent - start_events.messages_sent,
            end_events.syscalls_mach - start_events.syscalls_mach,
            end_events.syscalls_unix - start_events.syscalls_unix,
            end_events.csw - start_events.csw);
}
