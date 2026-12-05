/* rosetta-trap-boost: raises Rosetta's exception server thread in a translated process.
 *
 * Every hardware exception taken by translated x86_64 code (ud2, int3, invalid opcodes, writes into
 * translated code pages) is serviced by one thread per process, com.apple.rosetta.exceptionserver,
 * which runs at default priority. When the game keeps the cores busy that thread waits for a core on
 * every exception: on an M4 Max with 14 busy threads a ud2 round trip measured 42-88 us instead of the
 * 18.6 us floor (scratchpad qosbench, 2026-11-10). On an M5 Pro in FH6's open world, timeshare +5
 * (Mach pri 36) still sat below 15+ game/Metal/FMOD threads at pri 40-97, decayed to pri 20 under
 * burst load, and ran at 2.24 GHz on Performance cores (issue-261).
 *
 * The default raises that thread to the QoS wineserver gives THREAD_PRIORITY_HIGHEST (timeshare,
 * importance +5 -> pri 36) and keeps it there, as it has since 2026-11-11. A fixed priority 63
 * (timeshare=0, importance=+32, tier 0 QoS) is above all pri 31-47 game/render threads and
 * strictly below macOS real-time audio (CoreAudio IOThread at pri 97), but it serves every trap
 * of the game's low-priority loader threads ahead of the render thread and never decays: it
 * loads engine sound sooner at the cost of frame pacing, so it is there to ask for, not the
 * default. It changes no game code.
 *
 * Modes (MGF_RBOOST env var, or live via ~/Library/Logs/MacGameFix/rosetta-trap-boost.mode, read
 * every second):
 *   on      timeshare, importance +5 -> pri 36 on the exception server (default; also "legacy")
 *   off/log default policy (timeshare, pri 31)
 *   fixed   opt-in fixed priority 63 on the exception server
 *   rt      opt-in THREAD_TIME_CONSTRAINT_POLICY (pri 97, preemptible 2ms/1ms/2ms) for A/B only
 *   trap    fixed priority 63 on server + fixed priority 47 on hot trapping threads (>200 SIGILL/s)
 *   rt+trap rt on server + fixed priority 47 on hot trapping threads
 * The census goes to ~/Library/Logs/MacGameFix/rosetta-trap-boost-<pid>.log every 5 s: each thread
 * that used more than 20 ms of CPU in the interval, with its name and current priority. */
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/thread_policy.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

#include "faultcount.h"
#define SERVER_NAME "com.apple.rosetta.exceptionserver"

static int translated(void) {
    int v = 0; size_t s = sizeof v;
    return sysctlbyname("sysctl.proc_translated", &v, &s, NULL, 0) == 0 && v == 1;
}

enum { BOOST_OFF = 0, BOOST_FIXED = 1, BOOST_RT = 2, BOOST_LEGACY = 3 };

static const char *mode_name(int mode) {
    switch (mode) {
    case BOOST_FIXED: return "fixed63";
    case BOOST_RT: return "rt97";
    case BOOST_LEGACY: return "legacy36";
    default: return "off";
    }
}

static int mode_min_pri(int mode) {
    switch (mode) {
    case BOOST_FIXED: return 63;
    case BOOST_RT: return 97;
    case BOOST_LEGACY: return 40;   /* above its own pri 36: applied again every second, as before */
    default: return 0;
    }
}

static void parse_mode(const char *str, int *server_mode, int *trap_mode) {
    if (!str || !*str) return;
    if (!strncmp(str, "off", 3) || !strncmp(str, "log", 3)) {
        *server_mode = BOOST_OFF;
        *trap_mode = 0;
    } else if (!strncmp(str, "rt+trap", 7)) {
        *server_mode = BOOST_RT;
        *trap_mode = 1;
    } else if (!strncmp(str, "rt", 2)) {
        *server_mode = BOOST_RT;
        *trap_mode = 0;
    } else if (!strncmp(str, "fixed", 5)) {
        *server_mode = BOOST_FIXED;
        *trap_mode = 0;
    } else if (!strncmp(str, "trap", 4)) {
        *server_mode = BOOST_FIXED;
        *trap_mode = 1;
    } else {   /* "on", "legacy" and anything else */
        *server_mode = BOOST_LEGACY;
        *trap_mode = 0;
    }
}

static kern_return_t apply_server_policy(thread_t thread, int server_mode) {
    if (server_mode == BOOST_RT) {
        mach_timebase_info_data_t timebase = { 1, 1 };
        struct thread_time_constraint_policy time_constraint;

        mach_timebase_info(&timebase);
        if (!timebase.numer) timebase.numer = 1;
        /* 2 ms period, 1 ms computation, 2 ms constraint (preemptible). */
        time_constraint.period = (uint32_t)(2000000ull * timebase.denom / timebase.numer);
        time_constraint.computation = (uint32_t)(1000000ull * timebase.denom / timebase.numer);
        time_constraint.constraint = (uint32_t)(2000000ull * timebase.denom / timebase.numer);
        time_constraint.preemptible = 1;
        return thread_policy_set(thread, THREAD_TIME_CONSTRAINT_POLICY,
                                 (thread_policy_t)&time_constraint, THREAD_TIME_CONSTRAINT_POLICY_COUNT);
    }

    int boost_enabled = server_mode != BOOST_OFF;
    integer_t latency_qos = boost_enabled ? LATENCY_QOS_TIER_0 : LATENCY_QOS_TIER_UNSPECIFIED;
    integer_t throughput_qos = boost_enabled ? THROUGHPUT_QOS_TIER_0 : THROUGHPUT_QOS_TIER_UNSPECIFIED;
    /* Fixed pri 63 (timeshare=0, +32) vs legacy timeshare +5 (pri 36) vs default (pri 31). */
    struct thread_extended_policy extended = { server_mode == BOOST_FIXED ? 0 : 1 };
    struct thread_precedence_policy precedence = {
        server_mode == BOOST_FIXED ? 32 : (server_mode == BOOST_LEGACY ? 5 : 0)
    };
    kern_return_t status = thread_policy_set(thread, THREAD_LATENCY_QOS_POLICY,
                                             (thread_policy_t)&latency_qos, THREAD_LATENCY_QOS_POLICY_COUNT);
    thread_policy_set(thread, THREAD_THROUGHPUT_QOS_POLICY,
                      (thread_policy_t)&throughput_qos, THREAD_THROUGHPUT_QOS_POLICY_COUNT);
    thread_policy_set(thread, THREAD_EXTENDED_POLICY,
                      (thread_policy_t)&extended, THREAD_EXTENDED_POLICY_COUNT);
    thread_policy_set(thread, THREAD_PRECEDENCE_POLICY,
                      (thread_policy_t)&precedence, THREAD_PRECEDENCE_POLICY_COUNT);
    return status;
}

/* Hot trapping thread: fixed pri 47 (USER_INTERACTIVE band, strictly below server at 63). */
static kern_return_t raise_trapper(thread_t thread, int enable) {
    integer_t latency_qos = enable ? LATENCY_QOS_TIER_0 : LATENCY_QOS_TIER_1;
    integer_t throughput_qos = enable ? THROUGHPUT_QOS_TIER_0 : THROUGHPUT_QOS_TIER_1;
    struct thread_extended_policy extended = { enable ? 0 : 1 };
    struct thread_precedence_policy precedence = { enable ? 16 : 0 };
    kern_return_t status = thread_policy_set(thread, THREAD_LATENCY_QOS_POLICY,
                                             (thread_policy_t)&latency_qos, THREAD_LATENCY_QOS_POLICY_COUNT);
    thread_policy_set(thread, THREAD_THROUGHPUT_QOS_POLICY,
                      (thread_policy_t)&throughput_qos, THREAD_THROUGHPUT_QOS_POLICY_COUNT);
    thread_policy_set(thread, THREAD_EXTENDED_POLICY,
                      (thread_policy_t)&extended, THREAD_EXTENDED_POLICY_COUNT);
    thread_policy_set(thread, THREAD_PRECEDENCE_POLICY,
                      (thread_policy_t)&precedence, THREAD_PRECEDENCE_POLICY_COUNT);
    return status;
}

static int faults_file_on(void) {
    char p[1024]; const char *h = getenv("HOME"); struct stat st;
    if (!h) return 0;
    snprintf(p, sizeof p, "%s/Library/Logs/MacGameFix/rosetta-trap-boost.faults", h);
    return stat(p, &st) == 0;
}
struct seen { uint64_t id; uint64_t cpu_ns; uint64_t sys_ns; };

static void *worker(void *arg) {
    (void)arg;
    pthread_setname_np("mgf.rosetta-trap-boost");
    const char *mode_env = getenv("MGF_RBOOST");
    int server_mode = BOOST_LEGACY, trap_mode = 0;
    parse_mode(mode_env, &server_mode, &trap_mode);
    char path[1024]; FILE *log = NULL;
    const char *home = getenv("HOME");
    if (home) {
        snprintf(path, sizeof path, "%s/Library/Logs/MacGameFix", home); mkdir(path, 0755);
        snprintf(path, sizeof path, "%s/Library/Logs/MacGameFix/rosetta-trap-boost-%d.log", home, getpid());
    }
    static struct seen prev[4096]; int nprev = 0;
    int boosted = 0, applied = -1;
    int tracking_ready = 0;
    static uint64_t raised_id[64]; int nraised = 0;
    static uint64_t prev_ill[ST];
    char modepath[1024] = "";
    if (home) snprintf(modepath, sizeof modepath, "%s/Library/Logs/MacGameFix/rosetta-trap-boost.mode", home);
    for (unsigned tick = 0;; tick++) {
        sleep(1);
        if (*modepath) {
            FILE *mode_file = fopen(modepath, "r");
            char mode_buf[16] = "";
            if (mode_file) {
                if (fgets(mode_buf, sizeof mode_buf, mode_file))
                    parse_mode(mode_buf, &server_mode, &trap_mode);
                fclose(mode_file);
            }
        }
        thread_act_array_t th; mach_msg_type_number_t n;
        if (task_threads(mach_task_self(), &th, &n) != KERN_SUCCESS) continue;
        int census = tick % 5 == 4;
        uint64_t hot[16]; int nhot = 0;
        for (int k = 0; k < ST; k++) { uint64_t v = atomic_load(&st_n[k]); if (v - prev_ill[k] > 200 && nhot < 16) hot[nhot++] = atomic_load(&st_id[k]); prev_ill[k] = v; }
        static struct seen cur[4096]; int ncur = 0;
        if (MGF_RBOOST_TELEMETRY && census && !log && home && n > (mach_msg_type_number_t)(getenv("MGF_RBOOST_MINTHREADS") ? atoi(getenv("MGF_RBOOST_MINTHREADS")) : 30)) {   /* only processes with a game's thread count */
            log = fopen(path, "a");
            if (log) fprintf(log, "# pid %d mode %s%s\n", getpid(), mode_name(server_mode), trap_mode ? "+trap" : "");
        }
        /* Keep the original signal-counter activation cadence and game-thread
         * threshold without opening a census file. SIGILL thread counts still
         * drive the unchanged trap-mode priority policy. */
        if (!MGF_RBOOST_TELEMETRY && census) {
            if (!tracking_ready && home && n > (mach_msg_type_number_t)(getenv("MGF_RBOOST_MINTHREADS") ? atoi(getenv("MGF_RBOOST_MINTHREADS")) : 30))
                tracking_ready = 1;
            if (tracking_ready && (getenv("MGF_RBOOST_FAULTS") || faults_file_on()) && tick > 20)
                wrap_handlers();
        }
        if (census && log) {
            static task_events_info_data_t pe; static int have;
            task_events_info_data_t e; mach_msg_type_number_t ec = TASK_EVENTS_INFO_COUNT;
            time_t t = time(NULL);
            fprintf(log, "@ %.8s threads %u boost %s%s raised %d", ctime(&t) + 11, n, mode_name(server_mode), trap_mode ? "+trap" : "", boosted);
            if (task_info(mach_task_self(), TASK_EVENTS_INFO, (task_info_t)&e, &ec) == KERN_SUCCESS) {
                if (have) fprintf(log, " | per s: faults %d cow %d msg_sent %d msg_rcvd %d mach_sc %d unix_sc %d csw %d",
                    (e.faults - pe.faults) / 5, (e.cow_faults - pe.cow_faults) / 5, (e.messages_sent - pe.messages_sent) / 5,
                    (e.messages_received - pe.messages_received) / 5, (e.syscalls_mach - pe.syscalls_mach) / 5,
                    (e.syscalls_unix - pe.syscalls_unix) / 5, (e.csw - pe.csw) / 5);
                pe = e; have = 1;
            }
            fprintf(log, "\n");
            if (getenv("MGF_RBOOST_FAULTS") || faults_file_on()) {
                static uint64_t pc[C_N], pw[NSIGW]; int wr = tick > 20 ? wrap_handlers() : 0;
                fprintf(log, "  signals/s:");
                for (int k = 0; k < NSIGW; k++) { uint64_t v = atomic_load(&w_count[k]); fprintf(log, " %s %llu%s", w_name[k], (v - pw[k]) / 5, w_orig[k] ? "" : "(unwrapped)"); pw[k] = v; }
                if (wr) fprintf(log, " [wrapped %d]", wr);
                fprintf(log, " | trap threads:");
                {   static uint64_t pst[ST]; uint64_t d[ST];
                    for (int k = 0; k < ST; k++) { uint64_t v = atomic_load(&st_n[k]); d[k] = v - pst[k]; pst[k] = v; }
                    for (int r = 0; r < 4; r++) { int b = -1; uint64_t bn = 0; for (int k = 0; k < ST; k++) if (d[k] > bn) { bn = d[k]; b = k; }
                        if (b < 0 || bn < 25) break; fprintf(log, " %llx:%llu", atomic_load(&st_id[b]), bn / 5); d[b] = 0; } }
                fprintf(log, " raised %d", nraised);
                fprintf(log, "\n  calls/s:");
                for (int k = 0; k < C_N; k++) { uint64_t v = atomic_load(&c_count[k]); if (v - pc[k] >= 5) fprintf(log, " %s %llu", c_name[k], (v - pc[k]) / 5); pc[k] = v; }
                fprintf(log, "\n");
                {   static uint64_t pr[NREQ]; uint64_t d[NREQ], tot = 0;
                    for (int k = 0; k < NREQ; k++) { uint64_t v = atomic_load(&req_n[k]); d[k] = v - pr[k]; pr[k] = v; tot += d[k]; }
                    fprintf(log, "  server requests/s %llu (writev %llu/s):", tot / 5, atomic_exchange(&c_writev, 0) / 5);
                    for (int r = 0; r < 10; r++) { int b = -1; uint64_t bn = 0; for (int k = 0; k < NREQ; k++) if (d[k] > bn) { bn = d[k]; b = k; }
                        if (b < 0 || bn < 25) break; fprintf(log, " req%d %llu", b, bn / 5); d[b] = 0; }
                    fprintf(log, "\n  request threads/s:");
                    for (int r = 0; r < 6; r++) { int b = -1; uint64_t bn = 0; for (int k = 0; k < RT; k++) { uint64_t v = atomic_load(&rt_n[k]); if (v > bn) { bn = v; b = k; } }
                        if (b < 0 || bn < 25) break; fprintf(log, " %llx:%llu", atomic_load(&rt_id[b]), bn / 5); atomic_store(&rt_n[b], 0); }
                    for (int k = 0; k < RT; k++) atomic_store(&rt_n[k], 0);
                    fprintf(log, "\n");
                }
                /* top fault pages this interval */
                for (int r = 0; r < 6; r++) {
                    int best = -1; uint64_t bn = 0;
                    for (int k = 0; k < PG; k++) { uint64_t v = atomic_load(&pg_n[k]); if (v > bn) { bn = v; best = k; } }
                    if (best < 0 || bn < 25) break;
                    uint64_t page = atomic_load(&pg_addr[best]) << 12;
                    mach_vm_address_t ra = page; mach_vm_size_t rs = 0; vm_region_basic_info_data_64_t ri; mach_msg_type_number_t ric = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t on;
                    int ok = mach_vm_region(mach_task_self(), &ra, &rs, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&ri, &ric, &on) == KERN_SUCCESS;
                    Dl_info di; const char *img = dladdr((void *)page, &di) && di.dli_fname ? di.dli_fname : "-";
                    fprintf(log, "  fault page %#llx x%llu/s  region %#llx+%#llx prot %d/%d  %s\n", page, bn / 5,
                            ok ? (unsigned long long)ra : 0ull, ok ? (unsigned long long)rs : 0ull, ok ? ri.protection : -1, ok ? ri.max_protection : -1, img);
                    atomic_store(&pg_n[best], 0);
                }
                for (int k = 0; k < PG; k++) { atomic_store(&pg_n[k], 0); }
            }
        }
        for (unsigned i = 0; i < n; i++) {
            thread_extended_info_data_t x; mach_msg_type_number_t c = THREAD_EXTENDED_INFO_COUNT;
            thread_identifier_info_data_t id; mach_msg_type_number_t ic = THREAD_IDENTIFIER_INFO_COUNT;
            if (thread_info(th[i], THREAD_EXTENDED_INFO, (thread_info_t)&x, &c) == KERN_SUCCESS &&
                thread_info(th[i], THREAD_IDENTIFIER_INFO, (thread_info_t)&id, &ic) == KERN_SUCCESS) {
                int min_pri = mode_min_pri(server_mode);
                if (!strcmp(x.pth_name, SERVER_NAME) && (applied != server_mode || (min_pri && x.pth_curpri < min_pri))) {
                    if (apply_server_policy(th[i], server_mode) == KERN_SUCCESS) {
                        boosted += (server_mode != BOOST_OFF);
                        applied = server_mode;
                        if (log) {
                            time_t t = time(NULL);
                            fprintf(log, "! %.8s server %s (pri was %d)\n", ctime(&t) + 11, mode_name(server_mode), x.pth_curpri);
                            fflush(log);
                        }
                    }
                }
                {   int is_hot = 0, was_raised = -1;
                    for (int k = 0; k < nhot; k++) if (hot[k] == id.thread_id) is_hot = 1;
                    for (int k = 0; k < nraised; k++) if (raised_id[k] == id.thread_id) was_raised = k;
                    if (trap_mode && is_hot && was_raised < 0 && nraised < 64 && strcmp(x.pth_name, SERVER_NAME)) {
                        if (raise_trapper(th[i], 1) == KERN_SUCCESS) {
                            raised_id[nraised++] = id.thread_id;
                            if (log) {
                                time_t t = time(NULL);
                                fprintf(log, "! %.8s trapping thread %llx raised to fixed47 (pri was %d)\n", ctime(&t) + 11, id.thread_id, x.pth_curpri);
                                fflush(log);
                            }
                        }
                    } else if (!trap_mode && was_raised >= 0) {
                        raise_trapper(th[i], 0);
                        raised_id[was_raised] = raised_id[--nraised];
                        if (log) {
                            time_t t = time(NULL);
                            fprintf(log, "! %.8s trapping thread %llx back to normal\n", ctime(&t) + 11, id.thread_id);
                            fflush(log);
                        }
                    }
                }
                if (MGF_RBOOST_TELEMETRY && census && ncur < 4096) {
                    uint64_t cpu = x.pth_user_time + x.pth_system_time, was = 0, swas = 0;
                    for (int k = 0; k < nprev; k++) if (prev[k].id == id.thread_id) { was = prev[k].cpu_ns; swas = prev[k].sys_ns; break; }
                    cur[ncur].id = id.thread_id; cur[ncur].cpu_ns = cpu; cur[ncur].sys_ns = x.pth_system_time; ncur++;
                    if (log && was && cpu - was > 20000000ull)
                        fprintf(log, "  tid %llx pri %d/%d cpu %4llu ms sys %4llu ms  %s\n", id.thread_id, x.pth_curpri,
                                x.pth_priority, (cpu - was) / 1000000ull, (x.pth_system_time - swas) / 1000000ull, x.pth_name);
                }
            }
            mach_port_deallocate(mach_task_self(), th[i]);
        }
        vm_deallocate(mach_task_self(), (vm_address_t)th, n * sizeof(thread_t));
        if (MGF_RBOOST_TELEMETRY && census) { memcpy(prev, cur, ncur * sizeof *cur); nprev = ncur; if (log) fflush(log); }
    }
    return NULL;
}

/* DIAGNOSTIC: Wine's debug output to a file. NotProton starts a game with open -a, so what Wine
 * writes to stderr is lost. When ~/Library/Logs/MacGameFix/wine-debug.channels exists, its first
 * line becomes WINEDEBUG (read here, before the loader brings up ntdll, which reads it once) and
 * stderr goes to ~/Library/Logs/MacGameFix/wine-debug-<pid>.log. Without the file nothing changes. */
#include <fcntl.h>
static void wine_debug_to_file(void) {
    const char *home = getenv("HOME");
    char path[1024], channels[512] = {0};
    FILE *f;
    int fd;
    if (!home) return;
    snprintf(path, sizeof(path), "%s/Library/Logs/MacGameFix/wine-debug.channels", home);
    if (!(f = fopen(path, "r"))) return;
    if (!fgets(channels, sizeof(channels), f)) channels[0] = 0;
    fclose(f);
    channels[strcspn(channels, "\r\n")] = 0;
    if (channels[0]) setenv("WINEDEBUG", channels, 1);
    snprintf(path, sizeof(path), "%s/Library/Logs/MacGameFix/wine-debug-%d.log", home, (int)getpid());
    if ((fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0600)) < 0) return;
    dup2(fd, 2);
    close(fd);
    fprintf(stderr, "mgf: WINEDEBUG=%s pid %d\n", channels, (int)getpid());
}

#ifndef MGF_RBOOST_TEST
__attribute__((constructor)) static void start(void) {
    if (MGF_RBOOST_TELEMETRY) wine_debug_to_file();
    if (!translated()) return;
    pthread_attr_t a; pthread_attr_init(&a);
    pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
    pthread_t t; pthread_create(&t, &a, worker, NULL);
    pthread_attr_destroy(&a);
}

#endif /* MGF_RBOOST_TEST */
