// mgf-fans: runs the Mac's fans at full speed while a game is running.
//
// macOS raises the fans about a minute after a game starts to load its world. By then the chip
// is at 73-78 C and the kernel's power manager cuts the processor to 40% of its speed for
// minutes (engine/README.md). With the fans already turning the chip stays under that.
//
//   mgf-fans              the daemon (root): every 2 s, looks for a game of the console user.
//                         While one runs the fans are forced to their maximum; when none is left
//                         they go back to automatic. On a Mac with no fans it says so once and
//                         waits: it does not quit, or launchd would start it again.
//   mgf-fans --once       one round of the daemon, then it quits (the tests, with a fake SMC)
//   mgf-fans --version    the helper's version, a number that goes up when its code changes
//   mgf-fans --status     read only: fan mode, target, speed, and whether a game runs (no root)
//   mgf-fans --fans       read only: how many fans there are and the name of their mode key,
//                         "fans: 2, mode key: Md" (no root)
//   mgf-fans --test       root: full speed for 20 s, then automatic again, printing the speeds
//   mgf-fans --auto       root: back to automatic now
//   mgf-fans --install    root: copies this program to /Library/PrivilegedHelperTools, writes its
//                         LaunchDaemon and starts it (again, when it was there already). It exits
//                         with 3 on a Mac with no fans.
//   mgf-fans --remove     root: fans back to automatic, the daemon stopped, both files removed
//   mgf-fans --opted-out <log> <exe> [<started>]   the NotProton rule against a log file, for the
//                         tests; <started> is the launch's start, "YYYY-MM-DD HH:MM:SS"
//   mgf-fans --opted-out-recomp <log> <glob> <started>   the same for a recomp
//   mgf-fans --asked <log> <exe> [<started>]   the rule before version 5: did the launch ask
//   mgf-fans --recomp <games.conf> <program>   the Windows program glob nsr_proton's games.conf
//                         lists for the program, or "no", for the tests
//   mgf-fans --asked-recomp <log> <glob> <started>   the recomp rule before version 5
//
// Every game counts (version 5; the user, 2026-12-14): a `run ... waitforexitandrun` script of a
// Steam compatibility tool, which is how NotProton starts every game, Steam's own and the
// shortcuts alike. Before, a game had to ask with MGF_FANS=max or NOTPROTON_MGF_FANS=1. Now a
// game leaves the fans to macOS with MGF_FANS=0 or NOTPROTON_MGF_FANS=0 in its launch options,
// which NotProton's "Leave the fans to macOS" row writes (a panel row's id has to start with
// NOTPROTON_, and for a tool not its own the panel writes the row's env line, MGF_FANS=0). A line
// that carries =0 and =1 at once leaves them: =0 wins. macOS gives nobody another process's
// environment, root included, so that is read from NotProton's log: the "[launch] handed to
// /bin/sh -c:" line of the running `run` script. That is the last one written when the script
// started, by the two clocks: NotProton stamps the line in the second Steam starts the command
// (measured 2026-11-23, same second). The program the script runs does not say which line is
// its own: a launch option that puts a script of its own before %command% has the tool run
// something else (cmd.exe for a batch file, in the F1 25 fix), which the line, written with
// Steam's own command, never names. Only when no line has a time near the script's start does
// the last line naming that program decide. A game with no line at all counts.
// The log is a file the user can write. All it can do is leave a game's fans to macOS.
//
// A recomp (a native port) is started the same way by NightSight Recomp's tool, nsr_proton:
// NotProton writes the same line, with the tool's `run` and the Windows program Steam names, and
// `run` puts the port's own app in its place with exec. No script is left, so the helper looks
// for a process whose program is one of the apps nsr_proton/games.conf lists. Every one counts,
// also a port opened from the Finder; only a line stamped near its start that hands that tool a
// Windows program the game's glob names can leave its fans to macOS.
//
// Not counted: games in CrossOver's bottles and Steam's native Mac games, which no compatibility
// tool starts.
//
// It can only raise the fans. SMC keys: FNum, F<i>Md (0 automatic, 1 forced; F<i>md on a Mac
// whose SMC has F0md, as Stats reads it), F<i>Tg (target rpm), F<i>Mx (maximum), Ftst (the
// unlock some Apple Silicon needs before a forced mode is taken). When one fan refuses, every
// fan goes back to automatic and Ftst back to 0: none is left forced until the Mac restarts. They
// are not tried again until no game runs, so a refusing fan does not raise and drop the others
// over and over through a game.
// With no fans (FNum 0 or absent: a MacBook Air) nothing is written.
//
// The tests: MGF_FANS_FAKE_SMC names a file that stands in for the SMC (see fake_load), and
// MGF_FANS_HOME for the console user's home. Both are taken only from a helper that is not root,
// or with MGF_FANS_PREFIX set, so the installed daemon never reads them.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later
#include <IOKit/IOKitLib.h>
#include <libproc.h>
#include <pwd.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <fnmatch.h>
#include <time.h>
#include <unistd.h>

typedef struct { uint32_t key; struct { char major, minor, build, reserved[1]; uint16_t release; } vers;
  struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } plimit;
  struct { uint32_t dataSize, dataType; char dataAttributes; } keyInfo;
  char result, status, data8; uint32_t data32; char bytes[32]; } SMCParam;

static io_connect_t smc;
static volatile sig_atomic_t quit;
// The file that says the fans were forced, for a helper started again while a game runs.
static char mark[1100] = "/var/run/io.github.macgamefix.fans.forced";
// The file that says the fans refused full speed while the games that run now were running: they
// are not tried again until no game runs. /var/run is emptied when the Mac starts.
static char refused_mark[1100] = "/var/run/io.github.macgamefix.fans.refused";
// The tests' SMC, a file, or NULL for the Mac's own.
static const char *fake;

static uint32_t k4(const char *s) { return ((uint32_t)s[0] << 24) | (s[1] << 16) | (s[2] << 8) | s[3]; }
static int call(SMCParam *in, SMCParam *out) {
  size_t o = sizeof *out;
  memset(out, 0, sizeof *out);
  return IOConnectCallStructMethod(smc, 2, in, sizeof *in, out, &o) || out->result;
}

// The fake SMC: one key a line, "KEY TYPE VALUE [FLAG]". TYPE is ui8 (one byte) or flt (a
// float). FLAG refuse: every write to the key is refused; locked: refused while Ftst is 0, as
// some Apple Silicon does with the forced mode. A key not in the file does not exist. Each write
// that is taken is written back to the file and added to <file>.writes as "KEY VALUE".
#define FAKE_KEYS 64
typedef struct { char key[5], flag[16]; int flt; double value; } FakeKey;
static int fake_load(FakeKey *keys) {
  FILE *f = fopen(fake, "r");
  if (!f) return 0;
  char line[256]; int n = 0;
  while (n < FAKE_KEYS && fgets(line, sizeof line, f)) {
    char key[16], type[8]; FakeKey k; memset(&k, 0, sizeof k);
    if (sscanf(line, "%15s %7s %lf %15s", key, type, &k.value, k.flag) < 3 || strlen(key) != 4) continue;
    memcpy(k.key, key, 5); k.flt = !strcmp(type, "flt");
    keys[n++] = k;
  }
  fclose(f);
  return n;
}
static FakeKey *fake_find(FakeKey *keys, int n, const char *key) {
  for (int i = 0; i < n; i++) if (!strcmp(keys[i].key, key)) return &keys[i];
  return NULL;
}
static int fake_read(const char *key, unsigned char *buf, uint32_t *size) {
  FakeKey keys[FAKE_KEYS]; int n = fake_load(keys);
  FakeKey *k = fake_find(keys, n, key);
  if (!k) return -1;
  if (k->flt) { float f = (float)k->value; memcpy(buf, &f, 4); *size = 4; }
  else { buf[0] = (unsigned char)k->value; *size = 1; }
  return 0;
}
static int fake_write(const char *key, const void *data, uint32_t size) {
  FakeKey keys[FAKE_KEYS]; int n = fake_load(keys);
  FakeKey *k = fake_find(keys, n, key), *test = fake_find(keys, n, "Ftst");
  if (!k || size != (k->flt ? 4u : 1u) || !strcmp(k->flag, "refuse")) return -1;
  if (!strcmp(k->flag, "locked") && (!test || test->value < 1)) return -1;
  if (k->flt) { float f; memcpy(&f, data, 4); k->value = f; } else k->value = *(const unsigned char *)data;
  FILE *f = fopen(fake, "w");
  if (!f) return -1;
  for (int i = 0; i < n; i++)
    fprintf(f, "%s %s %g%s%s\n", keys[i].key, keys[i].flt ? "flt" : "ui8", keys[i].value, *keys[i].flag ? " " : "", keys[i].flag);
  fclose(f);
  char log[1100]; snprintf(log, sizeof log, "%s.writes", fake);
  if ((f = fopen(log, "a"))) { fprintf(f, "%s %g\n", key, k->value); fclose(f); }
  return 0;
}

static int smc_read(const char *key, unsigned char *buf, uint32_t *size) {
  if (fake) return fake_read(key, buf, size);
  SMCParam in = {0}, out;
  in.key = k4(key); in.data8 = 9;
  if (call(&in, &out)) return -1;
  *size = out.keyInfo.dataSize;
  memset(&in, 0, sizeof in); in.key = k4(key); in.keyInfo.dataSize = *size; in.data8 = 5;
  if (call(&in, &out)) return -1;
  memcpy(buf, out.bytes, *size > 32 ? 32 : *size);
  return 0;
}
static int smc_write(const char *key, const void *data, uint32_t size) {
  if (fake) return fake_write(key, data, size);
  SMCParam in = {0}, out;
  in.key = k4(key); in.data8 = 9;
  if (call(&in, &out) || out.keyInfo.dataSize != size) return -1;
  memset(&in, 0, sizeof in); in.key = k4(key); in.keyInfo.dataSize = size; in.data8 = 6;
  memcpy(in.bytes, data, size);
  return call(&in, &out) ? -1 : 0;
}
// The SMC opened: the Mac's own, or the fake one. 0 when it is there.
static int open_smc(void) {
  if (fake) return 0;
  io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
  return !s || IOServiceOpen(s, mach_task_self(), 0, &smc) ? -1 : 0;
}
static double fltkey(const char *key) {
  unsigned char b[32]; uint32_t n; float f;
  if (smc_read(key, b, &n) || n != 4) return -1;
  memcpy(&f, b, 4); return f;
}
static int bytekey(const char *key) {
  unsigned char b[32]; uint32_t n;
  return smc_read(key, b, &n) || n != 1 ? -1 : b[0];
}
static void say(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void say(const char *fmt, ...) {
  va_list ap; time_t t = time(NULL); struct tm tm; char ts[32];
  localtime_r(&t, &tm); strftime(ts, sizeof ts, "%Y-%m-%d %H:%M:%S", &tm);
  printf("%s ", ts); va_start(ap, fmt); vprintf(fmt, ap); va_end(ap); printf("\n"); fflush(stdout);
}

// How many fans: 0 when FNum is absent or 0, as on a MacBook Air.
static int fans(void) { int n = bytekey("FNum"); return n < 1 ? 0 : n > 8 ? 8 : n; }
// A fan's mode key: F<i>md where the SMC has F0md, as Stats reads it, else F<i>Md.
static int lower_mode(void) { return bytekey("F0md") >= 0; }
static void mode_key(char *out, int i, int lower) { snprintf(out, 8, "F%d%s", i, lower ? "md" : "Md"); }

static void show(void) {
  int lower = lower_mode();
  for (int i = 0; i < fans(); i++) {
    char md[8], tg[8], ac[8], mx[8];
    mode_key(md, i, lower); snprintf(tg, 8, "F%dTg", i); snprintf(ac, 8, "F%dAc", i); snprintf(mx, 8, "F%dMx", i);
    say("fan %d: mode %d, target %.0f, speed %.0f, max %.0f", i, bytekey(md), fltkey(tg), fltkey(ac), fltkey(mx));
  }
}

static void set_auto(void) {
  unsigned char zero = 0; int lower = lower_mode();
  for (int i = 0; i < fans(); i++) {
    char md[8]; mode_key(md, i, lower);
    if (smc_write(md, &zero, 1)) say("fan %d: could not go back to automatic", i);
  }
  if (bytekey("Ftst") > 0) smc_write("Ftst", &zero, 1);
  unlink(mark);
}

// Every fan forced to its maximum, or none. The forced mode is set on every fan first, and the
// targets only once all have taken it, so no fan runs at its maximum while another is still being
// tried. When one refuses, those forced before it go back to automatic, and Ftst to 0, so no fan
// is left forced with no mark to undo it. With no fans, nothing is written. Whether the fans were
// forced.
static int set_max(void) {
  unsigned char one = 1; int n = fans(), lower = lower_mode(), ok = 1;
  if (!n) return 0;
  for (int i = 0; i < n && ok; i++) {
    char md[8]; mode_key(md, i, lower);
    if (!smc_write(md, &one, 1)) continue;
    // Apple Silicon: the forced mode is refused until Ftst says the fans are under test.
    if (bytekey("Ftst") >= 0) smc_write("Ftst", &one, 1);
    int tries = 0;
    while (smc_write(md, &one, 1) && ++tries < 100) if (!fake) usleep(100000);
    if (tries >= 100) { say("fan %d: the forced mode was refused", i); ok = 0; }
  }
  for (int i = 0; i < n && ok; i++) {
    char tg[8], mx[8]; snprintf(tg, 8, "F%dTg", i); snprintf(mx, 8, "F%dMx", i);
    float top = (float)fltkey(mx);
    if (top < 1000 || smc_write(tg, &top, 4)) { say("fan %d: the target was refused", i); ok = 0; }
  }
  if (!ok) { set_auto(); say("every fan back to automatic"); return 0; }
  FILE *f = fopen(mark, "w"); if (f) fclose(f);
  return 1;
}

// word appears in line as a word of its own: after a space or at the start, and followed by
// a space or the end.
static int has_word(const char *line, const char *word) {
  size_t n = strlen(word);
  for (const char *m = strstr(line, word); m; m = strstr(m + 1, word))
    if ((m == line || m[-1] == ' ') && (m[n] == ' ' || m[n] == 0)) return 1;
  return 0;
}

// A log line's own time, "YYYY-MM-DD HH:MM:SS" at its start, read as local time as NotProton
// wrote it. 0 when the line has none.
static time_t line_time(const char *line) {
  struct tm tm; memset(&tm, 0, sizeof tm);
  if (!strptime(line, "%Y-%m-%d %H:%M:%S", &tm)) return 0;
  tm.tm_isdst = -1;
  time_t t = mktime(&tm);
  return t == (time_t)-1 ? 0 : t;
}

// How far a launch line's time may be from the start of the script it started. After: the two
// clocks are read a moment apart and the line has whole seconds. Before: a launch option's own
// script may work for a while before it starts the tool, as a child of its own.
#define LINE_AFTER 3
#define LINE_BEFORE 120

// A file of the console user's, opened for root to read: only a plain file of at most `cap`
// bytes. The user can put anything at those paths; a FIFO would block the open and /dev/zero
// would never end, and either would stop the helper with the fans as they were.
static FILE *open_plain(const char *path, off_t cap) {
  int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  if (fd < 0) return NULL;
  struct stat st;
  if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size > cap) { close(fd); return NULL; }
  FILE *f = fdopen(fd, "r");
  if (!f) close(fd);
  return f;
}

// The last 400 KB of NotProton's log, in `tail`. Its length.
static char tail[400000];
static size_t log_tail(const char *path) {
  FILE *f = open_plain(path, (off_t)1 << 40);
  if (!f) { tail[0] = 0; return 0; }
  fseek(f, 0, SEEK_END); long size = ftell(f), from = size > (long)sizeof tail - 1 ? size - ((long)sizeof tail - 1) : 0;
  fseek(f, from, SEEK_SET);
  size_t n = fread(tail, 1, sizeof tail - 1, f); fclose(f); tail[n] = 0;
  return n;
}

// What a launch line says. Before version 5 a game asked: MGF_FANS=max, or the old panel row's
// NOTPROTON_MGF_FANS=1. From version 5 every game counts unless its line opts out: MGF_FANS=0,
// or NOTPROTON_MGF_FANS=0 from the "Leave the fans to macOS" row. =0 wins over =1 or max.
static int asks(const char *line) { return has_word(line, "MGF_FANS=max") || has_word(line, "NOTPROTON_MGF_FANS=1"); }
static int opts_out(const char *line) { return has_word(line, "MGF_FANS=0") || has_word(line, "NOTPROTON_MGF_FANS=0"); }

// The launch line of NotProton's log for a `run` script that started at `started` and runs exe,
// judged by `says`. The line is the last one stamped near that start. With no start given (0),
// or no line near it, it is the last line that names exe. No line at all says 0.
static int launch_says(const char *path, const char *exe, time_t started, int (*says)(const char *)) {
  if (!log_tail(path)) return 0;
  int by_name = 0, by_time = 0, timed = 0;
  for (char *line = tail; line && *line; ) {
    char *nl = strchr(line, '\n'); if (nl) *nl = 0;
    if (strstr(line, "handed to /bin/sh -c:") && strstr(line, "waitforexitandrun")) {
      int said = says(line);
      time_t at = started ? line_time(line) : 0;
      if (at && at <= started + LINE_AFTER && at >= started - LINE_BEFORE) { by_time = said; timed = 1; }
      if (strstr(line, exe)) by_name = said;
    }
    line = nl ? nl + 1 : NULL;
  }
  return timed ? by_time : by_name;
}

// The games nsr_proton's games.conf lists, tab separated: its second column is the app's
// program, its third the Windows program Steam starts for it, a glob or several split by "|".
// Lines starting with # are comments. Read once a round, not once a process; a plain file only,
// and only so many lines.
#define NSR_GAMES 64
static char nsr_bins[NSR_GAMES][1024], nsr_globs[NSR_GAMES][512];
static int nsr_load(const char *conf) {
  FILE *f = open_plain(conf, 256 * 1024);
  if (!f) return 0;
  char line[4096]; int n = 0, lines = 0;
  while (n < NSR_GAMES && lines++ < 4096 && fgets(line, sizeof line, f)) {
    if (line[0] == '#') continue;
    char *tab = strchr(line, '\t'); if (!tab) continue;
    char *bin = tab + 1;
    size_t len = strcspn(bin, "\t\r\n");
    if (!len || len >= sizeof nsr_bins[0] || bin[len] != '\t') continue;
    char *glob = bin + len + 1;
    size_t glen = strcspn(glob, "\t\r\n");
    if (!glen || glen >= sizeof nsr_globs[0]) continue;
    memcpy(nsr_bins[n], bin, len); nsr_bins[n][len] = 0;
    memcpy(nsr_globs[n], glob, glen); nsr_globs[n][glen] = 0; n++;
  }
  fclose(f);
  return n;
}

// The entry for a program, or -1.
static int nsr_game(int count, const char *path) {
  for (int i = 0; i < count; i++) if (!strcmp(nsr_bins[i], path)) return i;
  return -1;
}

// What a recomp's launch line names: nsr_proton's folder, before its run.
#define NSR_TOOL "/compatibilitytools.d/nsr_proton/"

// A recomp started at `started`: the launch line handing a game to nsr_proton stamped near that
// start, for a Windows program the game's glob names (as nsr_proton's run matches it: the name
// alone, case ignored), judged by `says`. No such line says 0: a port opened from the Finder is
// not started through Steam, and another game's line does not speak for it.
static int recomp_says(const char *path, const char *globs, time_t started, int (*says)(const char *)) {
  if (!started || !log_tail(path)) return 0;
  int said = 0;
  for (char *line = tail; line && *line; ) {
    char *nl = strchr(line, '\n'); if (nl) *nl = 0;
    char *run = strstr(line, "waitforexitandrun");
    time_t at = line_time(line);
    if (run && strstr(line, "handed to /bin/sh -c:") && strstr(line, NSR_TOOL)
        && at && at <= started + LINE_AFTER && at >= started - LINE_BEFORE) {
      // The program: the last word, without its quotes, from its last slash or backslash.
      char prog[1024]; snprintf(prog, sizeof prog, "%s", run + strlen("waitforexitandrun"));
      size_t len = strlen(prog);
      while (len && (prog[len - 1] == ' ' || prog[len - 1] == '\'')) prog[--len] = 0;
      char *base = prog + len;
      while (base > prog && base[-1] != '/' && base[-1] != '\\' && base[-1] != '\'' && base[-1] != ' ') base--;
      int match = 0;
      char alts[512]; snprintf(alts, sizeof alts, "%s", globs);
      for (char *alt = alts, *bar; alt && !match; alt = bar ? bar + 1 : NULL) {
        bar = strchr(alt, '|'); if (bar) *bar = 0;
        match = *alt && fnmatch(alt, base, FNM_CASEFOLD) == 0;
      }
      if (match) said = says(line);
    }
    line = nl ? nl + 1 : NULL;
  }
  return said;
}

static int argv0(pid_t pid, char *out, size_t size, char *buf, size_t bufsize, int *argc_out, char **args_out, char **end_out) {
  int mib[3] = { CTL_KERN, KERN_PROCARGS2, pid }; size_t len = bufsize;
  if (sysctl(mib, 3, buf, &len, NULL, 0) || len < sizeof(int)) return -1;
  int argc; memcpy(&argc, buf, sizeof argc);
  char *p = buf + sizeof(int), *end = buf + len;
  while (p < end && *p) p++;            // the executable's path
  while (p < end && !*p) p++;
  if (p >= end) return -1;
  if (out) snprintf(out, size, "%s", p);
  if (argc_out) *argc_out = argc;
  if (args_out) *args_out = p;
  if (end_out) *end_out = end;
  return 0;
}

// Whether each game process opted out, as its launch line said: read once a process, not once a
// round. A pid and its start, as a pid is used again.
#define SEEN 32
static struct { pid_t pid; time_t started; int out; } seen[SEEN];
static int seen_next;
static int opted_out(pid_t pid, int recomp, const char *what, const char *log) {
  struct proc_bsdinfo full;
  time_t started = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &full, sizeof full) == sizeof full ? (time_t)full.pbi_start_tvsec : 0;
  for (int i = 0; i < SEEN; i++) if (seen[i].pid == pid && seen[i].started == started) return seen[i].out;
  int out = recomp ? recomp_says(log, what, started, opts_out) : launch_says(log, what, started, opts_out);
  seen[seen_next].pid = pid; seen[seen_next].started = started; seen[seen_next].out = out;
  seen_next = (seen_next + 1) % SEEN;
  return out;
}

// The tests: the user running the helper and MGF_FANS_HOME stand in for the console user, and
// only a tool under that home counts, so a game the person is playing is never seen.
static const char *test_home;

// Whether a game of the console user is running that did not leave its fans to macOS.
static int wanted(void) {
  uid_t user; const char *home;
  if (test_home) { user = getuid(); home = test_home; }
  else {
    struct stat st; user = stat("/dev/console", &st) ? (uid_t)-1 : st.st_uid;
    struct passwd *pw = user == (uid_t)-1 ? NULL : getpwuid(user);
    if (!pw) return 0;
    home = pw->pw_dir;
  }
  static pid_t pids[8192]; static char buf[262144];
  char log[1024], nsr[1024];
  snprintf(log, sizeof log, "%s/Library/Application Support/notproton/notproton.log", home);
  snprintf(nsr, sizeof nsr, "%s/Library/Application Support/Steam" NSR_TOOL "games.conf", home);
  int recomps = nsr_load(nsr);
  int n = proc_listallpids(pids, sizeof pids);
  for (int i = 0; i < n; i++) {
    struct proc_bsdshortinfo info;
    if (proc_pidinfo(pids[i], PROC_PIDT_SHORTBSDINFO, 0, &info, sizeof info) != sizeof info) continue;
    if (info.pbsi_uid != user) continue;
    if (strcmp(info.pbsi_comm, "sh") && strcmp(info.pbsi_comm, "bash")) {
      // A recomp: its own app, which nsr_proton's run became, or the app opened from the Finder.
      char path[PROC_PIDPATHINFO_MAXSIZE];
      int game = recomps && proc_pidpath(pids[i], path, sizeof path) > 0 ? nsr_game(recomps, path) : -1;
      if (game >= 0 && !opted_out(pids[i], 1, nsr_globs[game], log)) return 1;
      continue;
    }
    int argc; char *p, *end;
    if (argv0(pids[i], NULL, 0, buf, sizeof buf, &argc, &p, &end)) continue;
    const char *exe = NULL; int tool = 0, run = 0;
    for (int a = 0; a < argc && p < end; a++) {
      if (strstr(p, "/compatibilitytools.d/") && (!test_home || strstr(p, test_home))) tool = 1;
      if (run && !exe) exe = p;
      if (!strcmp(p, "waitforexitandrun")) run = 1;
      while (p < end && *p) p++;
      p++;
    }
    if (tool && exe && !opted_out(pids[i], 0, exe, log)) return 1;
  }
  return 0;
}

static void stop(int sig) { (void)sig; quit = 1; }

// What the app compares to tell an installed helper from the one it carries. Two builds of the
// same source are signed at different times and differ byte for byte, so the bytes cannot say;
// raise this when the helper's code changes.
#define VERSION 5
#define LABEL "io.github.macgamefix.fans"
static const char *PLIST =
  "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
  "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
  "<plist version=\"1.0\"><dict>\n"
  "  <key>Label</key><string>" LABEL "</string>\n"
  "  <key>ProgramArguments</key><array><string>%s</string></array>\n"
  "  <key>RunAtLoad</key><true/>\n"
  "  <key>KeepAlive</key><true/>\n"
  "  <key>StandardOutPath</key><string>/var/log/" LABEL ".log</string>\n"
  "  <key>StandardErrorPath</key><string>/var/log/" LABEL ".log</string>\n"
  "</dict></plist>\n";

static int launchctl(const char *verb, const char *what) {
  pid_t pid = fork();
  if (!pid) {
    int null = open("/dev/null", O_WRONLY);
    if (null >= 0) { dup2(null, 1); dup2(null, 2); }
    execl("/bin/launchctl", "launchctl", verb, "system", what, (char *)NULL);
    _exit(127);
  }
  int status = 0;
  return pid < 0 || waitpid(pid, &status, 0) < 0 ? -1 : WEXITSTATUS(status);
}

// MGF_FANS_PREFIX stands in for / in the tests, where nothing is started.
static int install(const char *self, int remove_it) {
  const char *prefix = getenv("MGF_FANS_PREFIX");
  char bin[1024], plist[1024], tmp[1100];
  snprintf(bin, sizeof bin, "%s/Library/PrivilegedHelperTools/" LABEL, prefix ? prefix : "");
  snprintf(plist, sizeof plist, "%s/Library/LaunchDaemons/" LABEL ".plist", prefix ? prefix : "");
  if (!prefix) launchctl("bootout", plist);
  if (remove_it) {
    if (!prefix) { set_auto(); unlink(refused_mark); }
    unlink(bin); unlink(plist);
    return 0;
  }
  FILE *in = fopen(self, "rb");
  snprintf(tmp, sizeof tmp, "%s.new", bin);
  FILE *out = in ? fopen(tmp, "wb") : NULL;
  if (!out) { if (in) fclose(in); fprintf(stderr, "cannot write %s\n", tmp); return 1; }
  char block[65536]; size_t n; int bad = 0;
  while ((n = fread(block, 1, sizeof block, in)) > 0) if (fwrite(block, 1, n, out) != n) bad = 1;
  fclose(in); if (fclose(out)) bad = 1;
  if (bad || chmod(tmp, 0755) || (!prefix && chown(tmp, 0, 0)) || rename(tmp, bin)) { unlink(tmp); fprintf(stderr, "cannot install %s\n", bin); return 1; }
  FILE *f = fopen(plist, "w");
  if (!f) { fprintf(stderr, "cannot write %s\n", plist); return 1; }
  fprintf(f, PLIST, "/Library/PrivilegedHelperTools/" LABEL);
  if (fclose(f) || chmod(plist, 0644) || (!prefix && chown(plist, 0, 0))) return 1;
  if (!prefix && launchctl("bootstrap", plist)) { fprintf(stderr, "launchctl could not start it\n"); return 1; }
  return 0;
}

// The fans refused full speed: they are left to macOS, and not tried again, until no game runs.
// Trying again every few seconds would raise and drop them over and over.
static void refuse(int *refused) {
  *refused = 1;
  FILE *f = fopen(refused_mark, "w"); if (f) fclose(f);
  say("the fans are left to macOS until no game runs");
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "";
  // The tests' stand-ins, never for root unless MGF_FANS_PREFIX says it is a test.
  if (!geteuid() && !getenv("MGF_FANS_PREFIX")) { unsetenv("MGF_FANS_FAKE_SMC"); unsetenv("MGF_FANS_HOME"); }
  if ((fake = getenv("MGF_FANS_FAKE_SMC")) && *fake) {
    snprintf(mark, sizeof mark, "%s.forced", fake);
    snprintf(refused_mark, sizeof refused_mark, "%s.refused", fake);
    test_home = getenv("MGF_FANS_HOME");
  } else fake = NULL;
  if (!strcmp(mode, "--version")) { printf("%d\n", VERSION); return 0; }
  if ((!strcmp(mode, "--asked") || !strcmp(mode, "--opted-out")) && (argc == 4 || argc == 5)) {
    time_t started = argc == 5 ? line_time(argv[4]) : 0;
    if (argc == 5 && !started) { fprintf(stderr, "not a time: %s\n", argv[4]); return 1; }
    puts(launch_says(argv[2], argv[3], started, mode[2] == 'a' ? asks : opts_out) ? "yes" : "no"); return 0;
  }
  if (!strcmp(mode, "--recomp") && argc == 4) {
    int game = nsr_game(nsr_load(argv[2]), argv[3]);
    puts(game < 0 ? "no" : nsr_globs[game]); return 0;
  }
  if ((!strcmp(mode, "--asked-recomp") || !strcmp(mode, "--opted-out-recomp")) && argc == 5) {
    time_t started = line_time(argv[4]);
    if (!started) { fprintf(stderr, "not a time: %s\n", argv[4]); return 1; }
    puts(recomp_says(argv[2], argv[3], started, mode[2] == 'a' ? asks : opts_out) ? "yes" : "no"); return 0;
  }
  if (!strcmp(mode, "--install") || !strcmp(mode, "--remove")) {
    const char *prefix = getenv("MGF_FANS_PREFIX");
    if (geteuid() && !prefix) { fprintf(stderr, "this needs root\n"); return 1; }
    char self[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(getpid(), self, sizeof self) <= 0) return 1;
    // The tests with no fake SMC open none: nothing there touches the Mac's.
    int opened = (!prefix || fake) && !open_smc();
    if (mode[2] == 'i' && opened && !fans()) { fprintf(stderr, "this Mac has no fans\n"); return 3; }
    return install(self, mode[2] == 'r');
  }
  int once = !strcmp(mode, "--once");
  if (*mode && !once && strcmp(mode, "--status") && strcmp(mode, "--fans") && strcmp(mode, "--auto") && strcmp(mode, "--test")) {
    fprintf(stderr, "unknown option: %s\n", mode); return 1;
  }
  if (open_smc()) { fprintf(stderr, "no SMC\n"); return 1; }
  if (!strcmp(mode, "--fans")) { printf("fans: %d, mode key: %s\n", fans(), lower_mode() ? "md" : "Md"); return 0; }
  if (!strcmp(mode, "--status")) {
    if (!fans()) say("this Mac has no fans");
    show(); say("a game wants the fans at full speed: %s", wanted() ? "yes" : "no"); return 0;
  }
  if (geteuid() && !fake) { fprintf(stderr, "this needs root (sudo)\n"); return 1; }
  if (!strcmp(mode, "--auto")) { set_auto(); show(); return 0; }
  if (!strcmp(mode, "--test")) {
    if (!fans()) { say("no fans: nothing to do"); return 0; }
    show(); say("full speed for 20 s: %s", set_max() ? "accepted" : "REFUSED");
    for (int i = 0; i < 4; i++) { sleep(5); show(); }
    set_auto(); say("back to automatic"); sleep(5); show(); return 0;
  }
  signal(SIGTERM, stop); signal(SIGINT, stop);
  if (!fans()) {
    // A Mac with no fans: said once. The daemon waits rather than quits, as launchd would start
    // it again at once; it looks again now and then, in case the SMC did not answer at startup.
    say("no fans: nothing to do");
    if (once) return 0;
    while (!quit && !fans()) sleep(60);
    if (quit) { say("stopped"); return 0; }
  }
  int forced = access(mark, F_OK) == 0, refused = access(refused_mark, F_OK) == 0, checks = 0;
  if (!once) say("started; fans %d, forced before: %d", fans(), forced);
  while (!quit) {
    int want = wanted();
    if (want && !forced && !refused) {
      forced = set_max(); say("a game is running: full speed %s", forced ? "on" : "REFUSED");
      if (!forced) refuse(&refused);
    }
    else if (!want && forced) { set_auto(); forced = 0; say("no game wants full speed: automatic"); }
    else if (!want && refused) { refused = 0; unlink(refused_mark); }
    else if (forced && (once || ++checks % 5 == 0)) {
      char md[8]; mode_key(md, 0, lower_mode());
      if (bytekey(md) != 1) {
        say("the forced mode was taken back; setting it again");
        if (!(forced = set_max())) { say("full speed REFUSED"); refuse(&refused); }
      }
    }
    if (once) return 0;
    sleep(2);
  }
  if (forced) set_auto();
  say("stopped");
  return 0;
}
