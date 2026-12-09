// MacGameFix's engine fixes, one library for NotProton and one row: "Engine fixes".
//
// Wine fixes that used to be engine patches in the runner's ntdll.so or kernel32.dll, for every
// game, made again from outside those files, for the games that need them. NotProton loads this
// library into a game when the game's row is on; it looks at which game it is in and arms that
// game's fixes, and the ones for every game (once-reentry), alone.
//
// One row for them all, rather than one for each game, because NotProton read at most 32 rows
// from its plugins folder, for every game together, until 1.3.0, which reads 512. Each game's fix (its installer) adds its app
// to the row's apps, so the row shows on that game's page only, and switches the row on there.
//
//   low-allocations  engine patch 0038  F1 25 (3059520)       allocations kept below Wine's high area
//   package-family   engine patch 0041  EA SPORTS FC 27 (4080220)  FindPackagesByPackageFamily in kernel32
//   timer-overflow   engine patch 0021  Forza Horizon 6 (2483190)  the threadpool's timer thread kept still
//   dualstack-ipv4   engine patch 0026  Forza Horizon 6 (2483190)  IPv4 options on its dual-stack game
//                                       socket, for the online sessions
//   direct-syscall   engine patches     Forza Horizon 6 (2483190),  a direct system call or an
//                    0028, 0029         Rayman Origins Enhanced     exception Rosetta delivers on top
//                                       Edition (4315530)           of a suspend, replayed after it
//   rosetta-cpu      engine patches     every game the row is on for  Rosetta's CPUID leaf 7, CLWB,
//                    0017, 0019, 0020                     RDPID, faults and execution breakpoints
//                                                         (Dr0-3) as copy protection expects them
//   enumerator-name  -                  EA SPORTS FC 27 (4080220)  a device's enumerator name, which
//                                       Wine 11.21 cannot answer and FC 27 1.0.143 asks at start
//                                       (enumerator-name/)
//   once-reentry     -                  every game the row is on for  a pthread_once a thread
//                                       enters again from a suspend returns instead of ending the
//                                       process (F1 25 under Swofty's offline play; once-reentry/)
//   d3dmetal-hookable  -                EA SPORTS FC 27 (4080220)  D3DMetal's method stubs made
//                                       hookable for FC 27 Live Editor's window
//                                       (../d3dmetal-hookable/mgf-d3dmetal-hookable.c)
//
// The game is the Steam app NotProton starts: STEAM_COMPAT_APP_ID, else SteamAppId, else
// SteamGameId. MGF_ENGINE_FIXES, a comma-separated list of the names above, arms those instead,
// whatever the game and whatever the program: build-engine.sh's checks use it.
//
// Every process of a launch has the game's app id, so a fix for a game is armed in all of them:
// NotProton's steam.exe, Wine's services and a launcher the game starts. A fix marked game_only
// is armed only in the game's own program, one in a Steam library's game folder
// (steamapps\common\). Wine starts each process with its Windows program as its second argument
// ("C:\windows\system32\rpcss.exe", "S:\steamapps\common\<game>\<game>.exe"), which is what is
// looked at. direct-syscall is one: in Rayman Origins Enhanced Edition it is for the game's copy
// protection, and armed in Ubisoft Connect too, its UplayService.exe spun at 100% CPU and
// upc.exe never got past starting the game's session, so neither its login window nor the
// game came (2026-12-09, CrossOver Preview 41303, Rosetta).
//
// The Wine fixes work through NotProton's plugin host (plugin-host.dylib); without it they are
// not armed and the library says so. d3dmetal-hookable needs no host: it starts a thread of its
// own.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

#include "mgf_hooks.h"

#include <crt_externs.h>
#include <stdlib.h>
#include <string.h>

#define TAG "mgf-engine"

typedef void (*arm_fn)(const struct np_plugin_api *, const struct mach_header_64 *, intptr_t);
typedef void (*start_fn)(void);

void mgf_low_allocations_arm(const struct np_plugin_api *, const struct mach_header_64 *, intptr_t);
void mgf_package_family_arm(const struct np_plugin_api *, const struct mach_header_64 *, intptr_t);
void mgf_timer_overflow_arm(const struct np_plugin_api *, const struct mach_header_64 *, intptr_t);
void mgf_dualstack_ipv4_arm(const struct np_plugin_api *, const struct mach_header_64 *, intptr_t);
void mgf_rosetta_cpu_arm(const struct np_plugin_api *, const struct mach_header_64 *, intptr_t);
void mgf_direct_syscall_arm(const struct np_plugin_api *, const struct mach_header_64 *, intptr_t);
void mgf_once_reentry_arm(const struct np_plugin_api *, const struct mach_header_64 *, intptr_t);
void mgf_enumerator_name_arm(const struct np_plugin_api *, const struct mach_header_64 *, intptr_t);
void mgf_d3dmetal_hookable_start(void);

// A fix either arms through ntdll.so (arm, when the host sees it) or starts by itself (start).
static const struct fix {
    const char *name;
    arm_fn arm;
    start_fn start;
    unsigned apps[4];  // the games it is for; none listed: every game
    int game_only;     // armed in the game's own program only, not a launcher or Wine's services
} FIXES[] = {
    {"low-allocations", mgf_low_allocations_arm, NULL, {3059520}, 0},
    {"package-family", mgf_package_family_arm, NULL, {4080220}, 0},
    {"timer-overflow", mgf_timer_overflow_arm, NULL, {2483190}, 0},
    {"dualstack-ipv4", mgf_dualstack_ipv4_arm, NULL, {2483190}, 0},
    {"rosetta-cpu", mgf_rosetta_cpu_arm, NULL, {0}, 0},  // every game: what engine patch 0020 did
    // Rayman Origins Enhanced Edition: its copy protection steps and faults on purpose while other threads suspend
    // the one doing it, and the main thread ended at start with "nested exception on signal stack".
    // The game's program alone: in Ubisoft Connect, which starts Rayman, it hangs UplayService.exe.
    {"direct-syscall", mgf_direct_syscall_arm, NULL, {2483190, 4315530}, 1},
    {"once-reentry", mgf_once_reentry_arm, NULL, {0}, 0},  // every game
    {"enumerator-name", mgf_enumerator_name_arm, NULL, {4080220}, 0},
    {"d3dmetal-hookable", NULL, mgf_d3dmetal_hookable_start, {4080220}, 0},
};
#define COUNT (sizeof(FIXES) / sizeof(FIXES[0]))

// Whether fix `f` is for the game `app`.
static int for_app(const struct fix *f, unsigned app) {
    if (!f->apps[0]) return 1;
    for (unsigned i = 0; i < sizeof(f->apps) / sizeof(f->apps[0]); i++)
        if (f->apps[i] && f->apps[i] == app) return 1;
    return 0;
}

static const struct np_plugin_api *api;
static int wanted[COUNT];

static unsigned this_app(void) {
    const char *names[] = {"STEAM_COMPAT_APP_ID", "SteamAppId", "SteamGameId"};
    for (unsigned i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        const char *v = getenv(names[i]);
        if (v && *v) return (unsigned)strtoul(v, NULL, 10);
    }
    return 0;
}

// The Windows program this process runs: Wine's second argument (see the top of this file).
static const char *program(void) {
    int argc = *_NSGetArgc();
    char **argv = *_NSGetArgv();
    return argc > 1 && argv[1] ? argv[1] : "";
}

// Whether `path` is in a Steam library's game folder: a steamapps\common\ in it, either slash
// (the first process of a launch may be given a Unix path), any case.
static int in_game_folder(const char *path) {
    static const char want[] = "/steamapps/common/";
    size_t n = sizeof(want) - 1;
    for (const char *p = path; *p; p++) {
        size_t i = 0;
        while (i < n && p[i]) {
            char c = p[i] == '\\' ? '/' : p[i];
            if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
            if (c != want[i]) break;
            i++;
        }
        if (i == n) return 1;
    }
    return 0;
}

// The last component of `path`, either slash.
static const char *base_name(const char *path) {
    const char *b = path;
    for (const char *p = path; *p; p++)
        if (*p == '/' || *p == '\\') b = p + 1;
    return b;
}

// Whether `name` is one of the comma-separated words in `list`.
static int listed(const char *list, const char *name) {
    size_t n = strlen(name);
    for (const char *p = list; *p;) {
        const char *end = strchr(p, ',');
        size_t len = end ? (size_t)(end - p) : strlen(p);
        if (len == n && !strncmp(p, name, n)) return 1;
        if (!end) break;
        p = end + 1;
    }
    return 0;
}

static void arm(const struct mach_header_64 *mh, intptr_t slide, const char *image) {
    (void)image;
    for (unsigned i = 0; i < COUNT; i++)
        if (wanted[i] && FIXES[i].arm) FIXES[i].arm(api, mh, slide);
}

__attribute__((constructor)) static void mgf_engine_init(void) {
    const char *only = getenv("MGF_ENGINE_FIXES");
    unsigned app = this_app(), arms = 0, starts = 0;
    const char *prog = program();
    int game = in_game_folder(prog);
    for (unsigned i = 0; i < COUNT; i++) {
        wanted[i] = (only && *only) ? listed(only, FIXES[i].name) : for_app(&FIXES[i], app);
        if (!wanted[i]) continue;
        if (!(only && *only) && FIXES[i].game_only && !game) {
            fprintf(stderr, TAG ": app %u: %s is for the game's own program, not %s\n", app, FIXES[i].name,
                    *prog ? base_name(prog) : "this one");
            wanted[i] = 0;
            continue;
        }
        if (FIXES[i].start) {
            FIXES[i].start();
            starts++;
        }
        if (FIXES[i].arm) arms++;
    }
    if (!arms) {
        if (!starts) fprintf(stderr, TAG ": app %u: no engine fix is for this game\n", app);
        return;
    }
    if (!(api = np_plugin_api())) {
        fprintf(stderr, TAG ": plugin-host.dylib isn't loaded, the Wine fixes are not armed\n");
        return;
    }
    api->on_first_image("ntdll.so", "-unix/", arm);
}
