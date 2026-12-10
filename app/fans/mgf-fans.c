// mgf-fans: runs the Mac's fans at full speed while a game that asked for it is running.
//
// macOS raises the fans about a minute after a game starts to load its world. By then the chip
// is at 73-78 C and the kernel's power manager cuts the processor to 40% of its speed for
// minutes (engine/README.md). With the fans already turning the chip stays under that.
//
//   mgf-fans              the daemon (root): every 2 s, looks for a game of the console user
//                         that asked. While one runs both fans are forced to their maximum;
//                         when none is left they go back to automatic.
//   mgf-fans --version    the helper's version, a number that goes up when its code changes
//   mgf-fans --status     read only: fan mode, target, speed, and whether a game asks (no root)
//   mgf-fans --test       root: full speed for 20 s, then automatic again, printing the speeds
//   mgf-fans --auto       root: back to automatic now
//   mgf-fans --install    root: copies this program to /Library/PrivilegedHelperTools, writes its
//                         LaunchDaemon and starts it (again, when it was there already)
//   mgf-fans --remove     root: fans back to automatic, the daemon stopped, both files removed
//   mgf-fans --asked <log> <exe> [<started>]   the NotProton rule against a log file, for the
//                         tests; <started> is the launch's start, "YYYY-MM-DD HH:MM:SS"
//   mgf-fans --recomp <games.conf> <program>   the Windows program glob nsr_proton's games.conf
//                         lists for the program, or "no", for the tests
//   mgf-fans --asked-recomp <log> <glob> <started>   the recomp rule against a log file
//
// A game asks by NotProton starting it with MGF_FANS=max in its launch options, or with
// NOTPROTON_MGF_FANS=1, which is what NotProton's panel writes when its "Fans at full speed"
// row is switched on (a panel row's id has to start with NOTPROTON_). macOS gives nobody
// another process's environment, root included, so that is read from NotProton's log: the
// "[launch] handed to /bin/sh -c:" line of the running `run` script. That is the last one
// written when the script started, by the two clocks: NotProton stamps the line in the second
// Steam starts the command (measured 2026-11-23, same second). The program the script runs
// does not say which line is its own: a launch option that puts a script of its own before
// %command% has the tool run something else (cmd.exe for a batch file, in the F1 25 fix),
// which the line, written with Steam's own command, never names. Only when no line has a
// time near the script's start does the last line naming that program decide, as it did
// before version 3.
// The log is a file the user can write. All it can ask for is more cooling.
//
// A recomp (a native port, version 4) is started the same way by NightSight Recomp's tool,
// nsr_proton: NotProton writes the same line, with the tool's `run` and the Windows program Steam
// names, and `run` puts the port's own app in its place with exec. No script is left, so the
// helper looks for a process whose program is one of the apps nsr_proton/games.conf lists, and
// the line is one stamped near its start that hands that tool a Windows program the game's glob
// names. With no such line nothing asks (a port opened from the Finder). The panel writes
// MGF_FANS=max there, the row's env line, as it writes a row's env for a tool not its own.
//
// It can only raise the fans. SMC keys: FNum, F<i>Md (0 automatic, 1 forced), F<i>Tg (target rpm),
// F<i>Mx (maximum), Ftst (the unlock some Apple Silicon needs before a forced mode is taken).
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
static const char *MARK = "/var/run/io.github.macgamefix.fans.forced";

static uint32_t k4(const char *s) { return ((uint32_t)s[0] << 24) | (s[1] << 16) | (s[2] << 8) | s[3]; }
static int call(SMCParam *in, SMCParam *out) {
  size_t o = sizeof *out;
  memset(out, 0, sizeof *out);
  return IOConnectCallStructMethod(smc, 2, in, sizeof *in, out, &o) || out->result;
}
static int smc_read(const char *key, unsigned char *buf, uint32_t *size) {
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
  SMCParam in = {0}, out;
  in.key = k4(key); in.data8 = 9;
  if (call(&in, &out) || out.keyInfo.dataSize != size) return -1;
  memset(&in, 0, sizeof in); in.key = k4(key); in.keyInfo.dataSize = size; in.data8 = 6;
  memcpy(in.bytes, data, size);
  return call(&in, &out) ? -1 : 0;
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

static int fans(void) { int n = bytekey("FNum"); return n < 1 ? 0 : n > 8 ? 8 : n; }

static void show(void) {
  for (int i = 0; i < fans(); i++) {
    char md[8], tg[8], ac[8], mx[8];
    snprintf(md, 8, "F%dMd", i); snprintf(tg, 8, "F%dTg", i); snprintf(ac, 8, "F%dAc", i); snprintf(mx, 8, "F%dMx", i);
    say("fan %d: mode %d, target %.0f, speed %.0f, max %.0f", i, bytekey(md), fltkey(tg), fltkey(ac), fltkey(mx));
  }
}

static int set_max(void) {
  unsigned char one = 1; int n = fans(), ok = 1;
  for (int i = 0; i < n; i++) {
    char md[8]; snprintf(md, 8, "F%dMd", i);
    if (smc_write(md, &one, 1)) {
      // Apple Silicon: the forced mode is refused until Ftst says the fans are under test.
      if (bytekey("Ftst") >= 0) smc_write("Ftst", &one, 1);
      int tries = 0;
      while (smc_write(md, &one, 1) && ++tries < 100) usleep(100000);
      if (tries >= 100) { say("fan %d: the forced mode was refused", i); ok = 0; continue; }
    }
    char tg[8], mx[8]; snprintf(tg, 8, "F%dTg", i); snprintf(mx, 8, "F%dMx", i);
    float top = (float)fltkey(mx);
    if (top < 1000 || smc_write(tg, &top, 4)) { say("fan %d: the target was refused", i); ok = 0; }
  }
  if (ok) { FILE *f = fopen(MARK, "w"); if (f) fclose(f); }
  return ok;
}

static void set_auto(void) {
  unsigned char zero = 0;
  for (int i = 0; i < fans(); i++) {
    char md[8]; snprintf(md, 8, "F%dMd", i);
    if (smc_write(md, &zero, 1)) say("fan %d: could not go back to automatic", i);
  }
  if (bytekey("Ftst") > 0) smc_write("Ftst", &zero, 1);
  unlink(MARK);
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

// The launch line of NotProton's log for a `run` script that started at `started` and runs exe:
// did it carry MGF_FANS=max, or the panel row's NOTPROTON_MGF_FANS=1? The line is the last one
// stamped near that start. With no start given (0), or no line near it, it is the last line
// that names exe.
static int asked_in_log(const char *path, const char *exe, time_t started) {
  if (!log_tail(path)) return 0;
  int by_name = 0, by_time = 0, timed = 0;
  for (char *line = tail; line && *line; ) {
    char *nl = strchr(line, '\n'); if (nl) *nl = 0;
    if (strstr(line, "handed to /bin/sh -c:") && strstr(line, "waitforexitandrun")) {
      int asks = has_word(line, "MGF_FANS=max") || has_word(line, "NOTPROTON_MGF_FANS=1");
      time_t at = started ? line_time(line) : 0;
      if (at && at <= started + LINE_AFTER && at >= started - LINE_BEFORE) { by_time = asks; timed = 1; }
      if (strstr(line, exe)) by_name = asks;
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
// alone, case ignored), carrying MGF_FANS=max. No such line, no ask: a port opened from the Finder
// is not started through Steam, and another game's line does not speak for it.
static int asked_for_recomp(const char *path, const char *globs, time_t started) {
  if (!started || !log_tail(path)) return 0;
  int asked = 0;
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
      if (match) asked = has_word(line, "MGF_FANS=max") || has_word(line, "NOTPROTON_MGF_FANS=1");
    }
    line = nl ? nl + 1 : NULL;
  }
  return asked;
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

static int wanted(void) {
  struct stat st; uid_t user = stat("/dev/console", &st) ? (uid_t)-1 : st.st_uid;
  static pid_t pids[8192]; static char buf[262144];
  static pid_t known; static int known_asked;
  struct passwd *pw = user == (uid_t)-1 ? NULL : getpwuid(user);
  if (!pw) return 0;
  char log[1024], nsr[1024];
  snprintf(log, sizeof log, "%s/Library/Application Support/notproton/notproton.log", pw->pw_dir);
  snprintf(nsr, sizeof nsr, "%s/Library/Application Support/Steam" NSR_TOOL "games.conf", pw->pw_dir);
  int recomps = nsr_load(nsr);
  int n = proc_listallpids(pids, sizeof pids), found = 0;
  for (int i = 0; i < n; i++) {
    struct proc_bsdshortinfo info;
    if (proc_pidinfo(pids[i], PROC_PIDT_SHORTBSDINFO, 0, &info, sizeof info) != sizeof info) continue;
    if (info.pbsi_uid != user) continue;
    if (strcmp(info.pbsi_comm, "sh") && strcmp(info.pbsi_comm, "bash")) {
      // A recomp: its own app, which nsr_proton's run became.
      char path[PROC_PIDPATHINFO_MAXSIZE];
      int game = recomps && proc_pidpath(pids[i], path, sizeof path) > 0 ? nsr_game(recomps, path) : -1;
      if (game < 0) continue;
      found = 1;
      if (pids[i] != known) {
        struct proc_bsdinfo full;
        time_t started = proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0, &full, sizeof full) == sizeof full ? (time_t)full.pbi_start_tvsec : 0;
        known = pids[i]; known_asked = asked_for_recomp(log, nsr_globs[game], started);
      }
      if (known_asked) return 1;
      continue;
    }
    int argc; char *p, *end;
    if (argv0(pids[i], NULL, 0, buf, sizeof buf, &argc, &p, &end)) continue;
    const char *exe = NULL; int tool = 0, run = 0;
    for (int a = 0; a < argc && p < end; a++) {
      if (strstr(p, "/compatibilitytools.d/")) tool = 1;
      if (run && !exe) exe = p;
      if (!strcmp(p, "waitforexitandrun")) run = 1;
      while (p < end && *p) p++;
      p++;
    }
    if (!tool || !exe) continue;
    found = 1;
    if (pids[i] != known) {
      struct proc_bsdinfo full;
      time_t started = proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0, &full, sizeof full) == sizeof full ? (time_t)full.pbi_start_tvsec : 0;
      known = pids[i]; known_asked = asked_in_log(log, exe, started);
    }
    if (known_asked) return 1;
  }
  if (!found) known = 0;
  return 0;
}

static void stop(int sig) { (void)sig; quit = 1; }

// What the app compares to tell an installed helper from the one it carries. Two builds of the
// same source are signed at different times and differ byte for byte, so the bytes cannot say;
// raise this when the helper's code changes.
#define VERSION 4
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
    if (!prefix) set_auto();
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

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "";
  if (!strcmp(mode, "--version")) { printf("%d\n", VERSION); return 0; }
  if (!strcmp(mode, "--asked") && (argc == 4 || argc == 5)) {
    time_t started = argc == 5 ? line_time(argv[4]) : 0;
    if (argc == 5 && !started) { fprintf(stderr, "not a time: %s\n", argv[4]); return 1; }
    puts(asked_in_log(argv[2], argv[3], started) ? "yes" : "no"); return 0;
  }
  if (!strcmp(mode, "--recomp") && argc == 4) {
    int game = nsr_game(nsr_load(argv[2]), argv[3]);
    puts(game < 0 ? "no" : nsr_globs[game]); return 0;
  }
  if (!strcmp(mode, "--asked-recomp") && argc == 5) {
    time_t started = line_time(argv[4]);
    if (!started) { fprintf(stderr, "not a time: %s\n", argv[4]); return 1; }
    puts(asked_for_recomp(argv[2], argv[3], started) ? "yes" : "no"); return 0;
  }
  if (!strcmp(mode, "--install") || !strcmp(mode, "--remove")) {
    if (geteuid() && !getenv("MGF_FANS_PREFIX")) { fprintf(stderr, "this needs root\n"); return 1; }
    char self[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(getpid(), self, sizeof self) <= 0) return 1;
    if (!getenv("MGF_FANS_PREFIX")) {
      io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
      if (svc) IOServiceOpen(svc, mach_task_self(), 0, &smc);
    }
    return install(self, mode[2] == 'r');
  }
  io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
  if (!s || IOServiceOpen(s, mach_task_self(), 0, &smc)) { fprintf(stderr, "no SMC\n"); return 1; }
  if (!strcmp(mode, "--status")) { show(); say("a game asks for full speed: %s", wanted() ? "yes" : "no"); return 0; }
  if (geteuid()) { fprintf(stderr, "this needs root (sudo)\n"); return 1; }
  if (!strcmp(mode, "--auto")) { set_auto(); show(); return 0; }
  if (!strcmp(mode, "--test")) {
    show(); say("full speed for 20 s: %s", set_max() ? "accepted" : "REFUSED");
    for (int i = 0; i < 4; i++) { sleep(5); show(); }
    set_auto(); say("back to automatic"); sleep(5); show(); return 0;
  }
  signal(SIGTERM, stop); signal(SIGINT, stop);
  int forced = access(MARK, F_OK) == 0, checks = 0;
  say("started; fans %d, forced before: %d", fans(), forced);
  while (!quit) {
    int want = wanted();
    if (want && !forced) { forced = set_max(); say("a game asks: full speed %s", forced ? "on" : "REFUSED"); if (!forced) sleep(30); }
    else if (!want && forced) { set_auto(); forced = 0; say("no game asks: automatic"); }
    else if (forced && ++checks % 5 == 0 && bytekey("F0Md") != 1) { say("the forced mode was taken back; setting it again"); set_max(); }
    sleep(2);
  }
  if (forced) set_auto();
  say("stopped");
  return 0;
}
