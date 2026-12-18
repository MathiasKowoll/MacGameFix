// mgf-btlink: keeps a DualSense's Bluetooth link awake.
//
// macOS puts a game controller's Bluetooth link into its power saving mode (sniff) a moment after
// every transfer, which leaves about 5 KB/s each way: rumble then costs a game frames, haptics come
// out choppy, and the pad's input stops for about 73 ms every 3 s. bluetoothd leaves one kind of
// device awake, a car stereo, and a device whose remembered name is exactly "Car Kit" counts as one
// before its Bluetooth class is looked at. So this helper gives the paired pads that name in
// bluetoothd's device list and restarts bluetoothd to read it. The HID side does not change: apps
// and games still see a DualSense, 054c:0ce6 or 054c:0df2. Measured on 2026-12-17 with a DualSense
// Edge (docs/bluetooth-link.md): input 60 -> about 600 reports a second, output about ten times,
// the 3 s gap gone. The way was found by TxCsOffc/dualsense-mac-bluetooth (MIT).
//
// The device list is protected by macOS, root or not: the helper needs Full Disk Access. It is
// given to the helper, not to MacGameFix, so the app itself never needs it: everything that reads
// or writes the list runs in the daemon, which macOS holds responsible for what it does.
//
//   mgf-btlink --pass        what the daemon runs (root): one look at the device list, then it
//                            quits. launchd starts it at the Mac's start, when the list or the
//                            helper's settings change, and every minute.
//   mgf-btlink --install <pads>   root: <pads> is "dualsense", "edge" or "dualsense,edge". Copies
//                            this program to /Library/PrivilegedHelperTools, writes the settings and
//                            the LaunchDaemon, and starts it. Run again to change the pads.
//   mgf-btlink --remove      root: the pads get their own names back (the daemon does it, as it
//                            has the access), then the daemon and its files go.
//   mgf-btlink --version     the helper's version, a number that goes up when its code changes
//
// What a pass does, for each pad model switched on (the regular DualSense, the Edge):
//   - a pad of that model under its own name is renamed "Car Kit", and its own name is kept in
//     the helper's list, so it can be given back. A pad paired again, or one whose name a macOS
//     update gave back, is renamed again the same way.
//   - a pad the helper renamed, of a model switched off, gets its own name back.
//   - it never renames a device it did not rename itself: a real car kit keeps its name.
//   - with something to change, it waits while a game runs (restarting Bluetooth drops the pad),
//     and it restarts bluetoothd at most three times an hour, so a macOS that keeps giving the
//     name back cannot set off a loop.
// It writes what it found to the status file, which MacGameFix reads (no root needed).
//
// MGF_BTLINK_PREFIX stands in for / in the tests: the device list is then a plain plist file
// there, nothing is started and bluetoothd is not touched.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

#include <CoreFoundation/CoreFoundation.h>
#include <errno.h>
#include <stdarg.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

// Raise this when the helper's code changes: two builds of one source differ byte for byte.
#define VERSION 5
#define LABEL "io.github.macgamefix.btlink"
// The helper is a bare program again from version 4, as macOS expects one in PrivilegedHelperTools:
// its own Info.plist names MacGameFix as its app, and macOS counts its file access as MacGameFix's.
// Versions 2 and 3 were an app of their own, which macOS 27 kept out of Full Disk Access.
#define BIN "/Library/PrivilegedHelperTools/" LABEL
#define OLD_BUNDLE "/Library/PrivilegedHelperTools/MacGameFix Bluetooth Link.app"

#define TRICK "Car Kit"
#define NAME_DUALSENSE "DualSense Wireless Controller"
#define NAME_EDGE "DualSense Edge Wireless Controller"
#define MAX_RESTARTS 3            // an hour

static const char *PLIST =
  "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
  "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
  "<plist version=\"1.0\"><dict>\n"
  "  <key>Label</key><string>" LABEL "</string>\n"
  "  <key>ProgramArguments</key><array><string>%s</string><string>--pass</string></array>\n"
  "  <key>RunAtLoad</key><true/>\n"
  "  <key>StartInterval</key><integer>60</integer>\n"
  "  <key>WatchPaths</key><array>\n"
  "    <string>/Library/Bluetooth/Library/Preferences/com.apple.MobileBluetooth.devices.plist</string>\n"
  "    <string>/Library/Application Support/MacGameFix/btlink/pads</string>\n"
  "  </array>\n"
  "  <key>StandardOutPath</key><string>/var/log/" LABEL ".log</string>\n"
  "  <key>StandardErrorPath</key><string>/var/log/" LABEL ".log</string>\n"
  "</dict></plist>\n";

static const char *prefix(void) { const char *p = getenv("MGF_BTLINK_PREFIX"); return p ? p : ""; }
static int testing(void) { return getenv("MGF_BTLINK_PREFIX") != NULL; }

static void path(char *out, size_t n, const char *rest) { snprintf(out, n, "%s%s", prefix(), rest); }
#define DIR_ "/Library/Application Support/MacGameFix/btlink"

static void say(const char *fmt, ...) {
  time_t t = time(NULL); char when[32];
  strftime(when, sizeof when, "%Y-%m-%d %H:%M:%S", localtime(&t));
  printf("%s ", when);
  va_list a; va_start(a, fmt); vprintf(fmt, a); va_end(a);
  printf("\n"); fflush(stdout);
}

// ------------------------------------------------------------ small helpers

// Runs a program, its output into *out (malloc'd, may be NULL). Its exit status, or -1.
static int run(char *const argv[], char **out, size_t *len) {
  int fd[2];
  if (out && pipe(fd)) return -1;
  pid_t pid = fork();
  if (pid < 0) return -1;
  if (!pid) {
    int null = open("/dev/null", O_WRONLY);
    if (out) { dup2(fd[1], 1); close(fd[0]); close(fd[1]); } else if (null >= 0) dup2(null, 1);
    if (null >= 0) dup2(null, 2);
    execv(argv[0], argv);
    _exit(127);
  }
  size_t cap = 0, used = 0; char *buf = NULL;
  if (out) {
    close(fd[1]);
    char block[16384]; ssize_t r;
    while ((r = read(fd[0], block, sizeof block)) > 0) {
      if (used + r + 1 > cap) { cap = (used + r + 1) * 2; buf = realloc(buf, cap); }
      memcpy(buf + used, block, r); used += r;
    }
    close(fd[0]);
    if (buf) buf[used] = 0;
    *out = buf; if (len) *len = used;
  }
  int status = 0;
  if (waitpid(pid, &status, 0) < 0) return -1;
  return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

// The pid of the first process whose name is exactly `name` (or contains it, with `part`), or 0.
static pid_t find_process(const char *name, int part) {
  int mib[3] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
  size_t size = 0;
  if (sysctl(mib, 3, NULL, &size, NULL, 0)) return 0;
  struct kinfo_proc *procs = malloc(size);
  if (!procs || sysctl(mib, 3, procs, &size, NULL, 0)) { free(procs); return 0; }
  pid_t found = 0;
  for (size_t i = 0; i < size / sizeof *procs && !found; i++) {
    const char *comm = procs[i].kp_proc.p_comm;
    if (part ? strstr(comm, name) != NULL : !strcmp(comm, name)) found = procs[i].kp_proc.p_pid;
  }
  free(procs);
  return found;
}

// A Wine game of anybody's: the same test the installers make.
static int game_running(void) {
  if (testing()) return getenv("MGF_BTLINK_GAME") != NULL;
  return find_process("wineserver", 1) != 0;
}

static char *read_file(const char *p) {
  FILE *f = fopen(p, "rb");
  if (!f) return NULL;
  fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
  char *buf = malloc(n + 1);
  if (buf && fread(buf, 1, n, f) != (size_t)n) { free(buf); buf = NULL; }
  if (buf) buf[n] = 0;
  fclose(f);
  return buf;
}

static int write_file(const char *p, const char *text, mode_t mode) {
  char tmp[1200]; snprintf(tmp, sizeof tmp, "%s.new", p);
  FILE *f = fopen(tmp, "w");
  if (!f) return -1;
  fputs(text, f);
  if (fclose(f) || chmod(tmp, mode) || rename(tmp, p)) { unlink(tmp); return -1; }
  return 0;
}

static void make_dirs(const char *p) {
  char buf[1024]; snprintf(buf, sizeof buf, "%s", p);
  for (char *s = buf + 1; *s; s++) if (*s == '/') { *s = 0; mkdir(buf, 0755); *s = '/'; }
  mkdir(buf, 0755);
}

// ------------------------------------------------------------ the device list

static void devices_path(char *out, size_t n) {
  path(out, n, "/Library/Bluetooth/Library/Preferences/com.apple.MobileBluetooth.devices.plist");
}

// The helper reads and writes the device list itself, not through `defaults`: macOS 27 gives a new
// app access to the Bluetooth folder only (Files & Folders), and that access is the helper's own:
// cfprefsd, which `defaults` asks, is still refused the file (measured 2026-12-17).
static CFDictionaryRef read_devices(int *denied) {
  *denied = 0;
  char file[1100]; devices_path(file, sizeof file);
  struct stat st;
  if (stat(file, &st)) return NULL;
  if (testing() && getenv("MGF_BTLINK_DENY")) { *denied = 1; return NULL; }
  int fd = open(file, O_RDONLY);
  if (fd < 0) { if (errno == EPERM || errno == EACCES) *denied = 1; return NULL; }
  CFMutableDataRef data = CFDataCreateMutable(NULL, 0);
  UInt8 block[65536]; ssize_t r;
  while ((r = read(fd, block, sizeof block)) > 0) CFDataAppendBytes(data, block, r);
  int bad = r < 0;
  close(fd);
  if (bad && (errno == EPERM || errno == EACCES)) { *denied = 1; CFRelease(data); return NULL; }
  CFPropertyListRef plist = CFPropertyListCreateWithData(NULL, data, kCFPropertyListMutableContainersAndLeaves, NULL, NULL);
  CFRelease(data);
  if (plist && CFGetTypeID(plist) == CFDictionaryGetTypeID()) return plist;
  if (plist) CFRelease(plist);
  return NULL;
}

// The list with the new names, written whole beside the old one and moved over it.
static int write_devices(CFDictionaryRef devices) {
  char file[1100], tmp[1200]; devices_path(file, sizeof file);
  snprintf(tmp, sizeof tmp, "%s.mgf-new", file);
  struct stat st; if (stat(file, &st)) return -1;
  CFDataRef data = CFPropertyListCreateData(NULL, devices, kCFPropertyListBinaryFormat_v1_0, 0, NULL);
  if (!data) return -1;
  int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, st.st_mode & 07777);
  int bad = fd < 0;
  if (!bad) {
    const UInt8 *p = CFDataGetBytePtr(data); CFIndex left = CFDataGetLength(data);
    while (left > 0) { ssize_t w = write(fd, p, left); if (w <= 0) { bad = 1; break; } p += w; left -= w; }
    if (fsync(fd)) bad = 1;
    if (close(fd)) bad = 1;
  }
  CFRelease(data);
  if (!bad && !testing() && chown(tmp, st.st_uid, st.st_gid)) bad = 1;
  if (bad || rename(tmp, file)) { unlink(tmp); return -1; }
  return 0;
}

static int set_name(CFDictionaryRef devices, const char *address, const char *name) {
  CFStringRef key = CFStringCreateWithCString(NULL, address, kCFStringEncodingUTF8);
  CFMutableDictionaryRef device = (CFMutableDictionaryRef)CFDictionaryGetValue(devices, key);
  CFRelease(key);
  if (!device || CFGetTypeID(device) != CFDictionaryGetTypeID()) return -1;
  CFStringRef value = CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
  CFDictionarySetValue(device, CFSTR("Name"), value);
  CFRelease(value);
  return 0;
}

// cfprefsd keeps its own copy of the list and would write it back over ours: it starts again,
// and reads the file anew when bluetoothd asks for it.
static void restart_cfprefsd(void) {
  if (testing()) return;
  char *argv[] = {"/bin/launchctl", "kickstart", "-k", "system/com.apple.cfprefsd.xpc.daemon", NULL};
  run(argv, NULL, NULL);
}

static void cstr(CFStringRef s, char *out, size_t n) {
  out[0] = 0;
  if (s && CFGetTypeID(s) == CFStringGetTypeID()) CFStringGetCString(s, out, n, kCFStringEncodingUTF8);
}

// ------------------------------------------------------------ the helper's own lists

// The pads switched on, from the settings file: bit 1 the regular DualSense, bit 2 the Edge.
static int wanted_pads(void) {
  char p[1024]; path(p, sizeof p, DIR_ "/pads");
  char *text = read_file(p);
  int pads = 0;
  if (text) {
    if (strstr(text, "dualsense")) pads |= 1;
    if (strstr(text, "edge")) pads |= 2;
    free(text);
  }
  return pads;
}

// The pads the helper renamed: "address<TAB>own name" a line.
#define MAX_RENAMED 32
struct renamed { char address[64]; char name[128]; };
static int read_renamed(struct renamed *list) {
  char p[1024]; path(p, sizeof p, DIR_ "/renamed");
  char *text = read_file(p);
  int n = 0;
  for (char *line = text ? strtok(text, "\n") : NULL; line && n < MAX_RENAMED; line = strtok(NULL, "\n")) {
    char *tab = strchr(line, '\t');
    if (!tab) continue;
    *tab = 0;
    snprintf(list[n].address, sizeof list[n].address, "%s", line);
    snprintf(list[n].name, sizeof list[n].name, "%s", tab + 1);
    n++;
  }
  free(text);
  return n;
}

static void write_renamed(struct renamed *list, int n) {
  char p[1024]; path(p, sizeof p, DIR_ "/renamed");
  char text[MAX_RENAMED * 200] = "";
  for (int i = 0; i < n; i++) {
    if (!list[i].address[0]) continue;
    size_t used = strlen(text);
    snprintf(text + used, sizeof text - used, "%s\t%s\n", list[i].address, list[i].name);
  }
  write_file(p, text, 0600);
}

// How many restarts of bluetoothd in the last hour, keeping only those; with `add`, one more now.
static int restarts(int add) {
  char p[1024]; path(p, sizeof p, DIR_ "/restarts");
  char *text = read_file(p);
  time_t now = time(NULL), keep[64]; int n = 0;
  for (char *line = text ? strtok(text, "\n") : NULL; line && n < 63; line = strtok(NULL, "\n")) {
    time_t t = (time_t)atoll(line);
    if (now - t < 3600) keep[n++] = t;
  }
  free(text);
  if (add) keep[n++] = now;
  char out[64 * 24] = "";
  for (int i = 0; i < n; i++) { size_t u = strlen(out); snprintf(out + u, sizeof out - u, "%lld\n", (long long)keep[i]); }
  write_file(p, out, 0600);
  return n;
}

static void write_status(const char *state, int awake, int asleep, const char *note) {
  char p[1024]; path(p, sizeof p, DIR_ "/status");
  char text[1024];
  snprintf(text, sizeof text, "state=%s\nawake=%d\nasleep=%d\nversion=%d\nwhen=%lld\nnote=%s\n",
           state, awake, asleep, VERSION, (long long)time(NULL), note ? note : "");
  write_file(p, text, 0644);
}

// Which models macOS keeps asleep now: bluetoothd decides the type when it starts and keeps it
// while it runs, whatever the file says later. It writes the pad's own name back into the file when
// the pad connects, so a name in the file is not a sleeping pad (measured 2026-12-17: three restarts
// in a row, each one dropping the pad, until the hourly limit held it).
static void walk_types(CFTypeRef v, int *asleep, int *seen) {
  if (!v) return;
  if (CFGetTypeID(v) == CFArrayGetTypeID()) {
    for (CFIndex i = 0; i < CFArrayGetCount(v); i++) walk_types(CFArrayGetValueAtIndex(v, i), asleep, seen);
    return;
  }
  if (CFGetTypeID(v) != CFDictionaryGetTypeID()) return;
  CFStringRef pid = CFDictionaryGetValue(v, CFSTR("device_productID"));
  if (pid && CFGetTypeID(pid) == CFStringGetTypeID()) {
    char p[32], t[64]; cstr(pid, p, sizeof p);
    cstr(CFDictionaryGetValue(v, CFSTR("device_minorType")), t, sizeof t);
    int model = !strcasecmp(p, "0x0CE6") ? 1 : !strcasecmp(p, "0x0DF2") ? 2 : 0;
    if (model) { *seen |= model; if (strcmp(t, "Car Stereo")) *asleep |= model; }
  }
  CFIndex n = CFDictionaryGetCount(v);
  const void **vals = calloc(n, sizeof *vals);
  CFDictionaryGetKeysAndValues(v, NULL, vals);
  for (CFIndex i = 0; i < n; i++) walk_types(vals[i], asleep, seen);
  free(vals);
}

static int models_asleep(void) {
  if (testing()) {
    const char *a = getenv("MGF_BTLINK_AWAKE"); int awake = 0;
    if (a && strstr(a, "dualsense")) awake |= 1;
    if (a && strstr(a, "edge")) awake |= 2;
    return 3 & ~awake;
  }
  char *argv[] = {"/usr/sbin/system_profiler", "-xml", "SPBluetoothDataType", NULL};
  char *out = NULL; size_t len = 0;
  int asleep = 0, seen = 0;
  if (!run(argv, &out, &len) && out && len) {
    CFDataRef data = CFDataCreate(NULL, (const UInt8 *)out, len);
    CFPropertyListRef plist = CFPropertyListCreateWithData(NULL, data, kCFPropertyListImmutable, NULL, NULL);
    CFRelease(data);
    walk_types(plist, &asleep, &seen);
    if (plist) CFRelease(plist);
  }
  free(out);
  return asleep | (3 & ~seen);      // a model macOS does not list: as if asleep
}

// ------------------------------------------------------------ one pass

static int restart_bluetooth(void) {
  if (testing()) { say("would restart bluetoothd"); return 0; }
  pid_t old = find_process("bluetoothd", 0);
  if (!old || kill(old, SIGTERM)) return -1;
  for (int i = 0; i < 15; i++) {
    sleep(1);
    pid_t now = find_process("bluetoothd", 0);
    if (now && now != old) return 0;
  }
  return -1;
}

static int pass(void) {
  int pads = wanted_pads();
  int denied = 0;
  CFDictionaryRef devices = read_devices(&denied);
  if (denied) {
    write_status("no-access", 0, 0, "MacGameFix needs Full Disk Access");
    return 0;
  }
  struct renamed list[MAX_RENAMED]; int n = read_renamed(list);
  if (!devices) {
    write_status(pads ? "no-list" : "off", 0, 0, "no Bluetooth device list");
    return 0;
  }

  // What to change: renames to "Car Kit" and names to give back.
  struct { char address[64]; char name[128]; int model; } change[MAX_RENAMED]; int changes = 0;
  int awake = 0, asleep = 0;
  CFIndex count = CFDictionaryGetCount(devices);
  const void **keys = calloc(count, sizeof *keys), **values = calloc(count, sizeof *values);
  CFDictionaryGetKeysAndValues(devices, keys, values);
  for (CFIndex i = 0; i < count; i++) {
    if (CFGetTypeID(values[i]) != CFDictionaryGetTypeID()) continue;
    char address[64], name[128];
    cstr(keys[i], address, sizeof address);
    cstr(CFDictionaryGetValue(values[i], CFSTR("Name")), name, sizeof name);
    if (!address[0]) continue;
    int ours = -1;
    for (int k = 0; k < n; k++) if (!strcmp(list[k].address, address)) ours = k;
    int model = !strcmp(name, NAME_DUALSENSE) ? 1 : !strcmp(name, NAME_EDGE) ? 2 : 0;
    if (ours >= 0 && !strcmp(name, TRICK)) {
      // Ours, still renamed: kept, or given back when its model was switched off.
      int its = !strcmp(list[ours].name, NAME_EDGE) ? 2 : 1;
      if (pads & its) { awake++; continue; }
      if (changes < MAX_RENAMED) {
        snprintf(change[changes].address, 64, "%s", address);
        snprintf(change[changes].name, 128, "%s", list[ours].name);
        change[changes].model = 0;    // a name given back: only a restart makes it a gamepad again
        changes++;
      }
    } else if (model && (pads & model)) {
      // A pad under its own name, of a model switched on: renamed (again).
      asleep++;
      if (changes < MAX_RENAMED) {
        snprintf(change[changes].address, 64, "%s", address);
        snprintf(change[changes].name, 128, "%s", TRICK);
        change[changes].model = model;
        changes++;
      }
      if (ours < 0 && n < MAX_RENAMED) {
        snprintf(list[n].address, sizeof list[n].address, "%s", address);
        snprintf(list[n].name, sizeof list[n].name, "%s", name);
        n++;
      } else if (ours >= 0) {
        snprintf(list[ours].name, sizeof list[ours].name, "%s", name);
      }
    } else if (ours >= 0) {
      // Ours, but macOS gave it another name, or it is switched off and was given back: forgotten.
      list[ours].address[0] = 0;
    }
  }
  free(keys); free(values);
  // A pad that was forgotten by macOS (unpaired): forgotten here too.
  for (int k = 0; k < n; k++) {
    if (!list[k].address[0]) continue;
    CFStringRef key = CFStringCreateWithCString(NULL, list[k].address, kCFStringEncodingUTF8);
    if (!CFDictionaryContainsKey(devices, key)) list[k].address[0] = 0;
    CFRelease(key);
  }

  if (!changes) {
    CFRelease(devices);
    write_renamed(list, n);
    write_status(pads ? (awake ? "awake" : "no-pad") : "off", awake, asleep, "");
    return 0;
  }
  // No restart when every pad to rename is awake already: the name goes back into the file for
  // bluetoothd's next start (the next boot), and nothing drops.
  int asleep_now = models_asleep(), restart = 0;
  for (int c = 0; c < changes; c++) if (!change[c].model || (asleep_now & change[c].model)) restart = 1;
  if (!restart) {
    for (int c = 0; c < changes; c++) set_name(devices, change[c].address, change[c].name);
    int bad = write_devices(devices);
    CFRelease(devices);
    write_renamed(list, n);
    write_status(bad ? "error" : "awake", awake + changes, 0, bad ? "the device list could not be written" : "");
    say(bad ? "could not write the device list" : "wrote the name again; the pad is awake, so no restart");
    return bad;
  }
  if (game_running()) {
    CFRelease(devices);
    write_status("waiting-game", awake, asleep, "waits until no game runs: restarting Bluetooth drops the pad");
    return 0;
  }
  // A change the person asked for (--install or --remove wrote the "asked" mark) is never held:
  // the limit is there for a macOS that keeps giving the name back, not for the switch.
  char asked[1100]; path(asked, sizeof asked, DIR_ "/asked");
  int by_hand = access(asked, F_OK) == 0;
  unlink(asked);
  if (!by_hand && restarts(0) >= MAX_RESTARTS) {
    CFRelease(devices);
    write_status("held", awake, asleep, "Bluetooth was restarted three times this hour; it waits");
    say("held: %d restarts in the last hour", MAX_RESTARTS);
    return 0;
  }
  // A copy of the list as it was before the helper's first change, kept until it is removed.
  char backup[1100]; path(backup, sizeof backup, DIR_ "/devices-before.plist");
  if (access(backup, F_OK)) {
    char file[1100]; devices_path(file, sizeof file);
    char *argv[] = {"/bin/cp", "-p", file, backup, NULL};
    if (!run(argv, NULL, NULL)) chmod(backup, 0600);
  }
  int failed = 0;
  for (int c = 0; c < changes; c++) {
    if (set_name(devices, change[c].address, change[c].name)) { failed = 1; continue; }
    say("%s %s", !strcmp(change[c].name, TRICK) ? "renamed a pad" : "gave a pad its name back:",
        !strcmp(change[c].name, TRICK) ? "" : change[c].name);
    if (strcmp(change[c].name, TRICK)) {
      for (int k = 0; k < n; k++) if (!strcmp(list[k].address, change[c].address)) list[k].address[0] = 0;
    }
  }
  if (write_devices(devices)) {
    CFRelease(devices);
    write_status("error", awake, asleep, "the device list could not be written");
    say("could not write the device list");
    return 1;
  }
  CFRelease(devices);
  restart_cfprefsd();
  write_renamed(list, n);
  restarts(1);
  if (restart_bluetooth()) {
    write_status("error", awake, asleep, "Bluetooth did not come back by itself; restart the Mac");
    return 1;
  }
  int now_awake = 0;
  for (int k = 0; k < n; k++) if (list[k].address[0]) now_awake++;
  write_status(failed ? "error" : (pads ? "awake" : "off"), pads ? now_awake : 0, 0,
               failed ? "a name could not be written" : "Bluetooth restarted: press PS on the pad");
  return failed;
}

// ------------------------------------------------------------ install and remove

static int launchctl(const char *verb, const char *what) {
  char *argv[] = {"/bin/launchctl", (char *)verb, "system", (char *)what, NULL};
  char *kick[] = {"/bin/launchctl", "kickstart", "-k", "system/" LABEL, NULL};
  return run(!strcmp(verb, "kickstart") ? kick : argv, NULL, NULL);
}

static int rm_rf(const char *p) {
  char *argv[] = {"/bin/rm", "-rf", (char *)p, NULL};
  return run(argv, NULL, NULL);
}

static int install(const char *self, const char *pads) {
  char bin[1024], tmp[1100], plist[1024], dir[1024], conf[1100], old[1024];
  path(bin, sizeof bin, BIN);
  path(plist, sizeof plist, "/Library/LaunchDaemons/" LABEL ".plist");
  path(old, sizeof old, OLD_BUNDLE);
  path(dir, sizeof dir, DIR_);
  make_dirs(dir);
  char parent[1024]; path(parent, sizeof parent, "/Library/PrivilegedHelperTools"); make_dirs(parent);
  path(parent, sizeof parent, "/Library/LaunchDaemons"); make_dirs(parent);
  if (!testing()) launchctl("bootout", plist);
  snprintf(tmp, sizeof tmp, "%s.new", bin);
  unlink(tmp);
  char *cp[] = {"/bin/cp", (char *)self, tmp, NULL};
  if (run(cp, NULL, NULL) || chmod(tmp, 0755) || (!testing() && chown(tmp, 0, 0)) || rename(tmp, bin)) {
    unlink(tmp); fprintf(stderr, "cannot install %s\n", bin); return 1;
  }
  rm_rf(old);                       // versions 2 and 3, an app of its own
  snprintf(conf, sizeof conf, "%s/pads", dir);
  char text[128]; snprintf(text, sizeof text, "%s\n", pads);
  if (write_file(conf, text, 0644)) { fprintf(stderr, "cannot write %s\n", conf); return 1; }
  char asked[1100]; snprintf(asked, sizeof asked, "%s/asked", dir); write_file(asked, "", 0600);
  FILE *f = fopen(plist, "w");
  if (!f) { fprintf(stderr, "cannot write %s\n", plist); return 1; }
  fprintf(f, PLIST, BIN);
  if (fclose(f) || chmod(plist, 0644) || (!testing() && chown(plist, 0, 0))) return 1;
  if (!testing() && launchctl("bootstrap", plist)) { fprintf(stderr, "launchctl could not start it\n"); return 1; }
  return 0;
}

// The names go back first, by the daemon, which has the access; then the daemon and its files.
static int remove_it(void) {
  char bin[1024], bundle[1024], plist[1024], dir[1024], conf[1100], status[1100];
  path(bin, sizeof bin, BIN);
  path(bundle, sizeof bundle, OLD_BUNDLE);
  path(plist, sizeof plist, "/Library/LaunchDaemons/" LABEL ".plist");
  path(dir, sizeof dir, DIR_);
  snprintf(conf, sizeof conf, "%s/pads", dir);
  snprintf(status, sizeof status, "%s/status", dir);
  struct renamed list[MAX_RENAMED];
  int left = 0, n = read_renamed(list);
  for (int k = 0; k < n; k++) if (list[k].address[0]) left++;
  if (left) {
    char asked[1100]; snprintf(asked, sizeof asked, "%s/asked", dir); write_file(asked, "", 0600);
    write_file(conf, "\n", 0644);
    if (testing()) pass();
    else {
      launchctl("kickstart", NULL);
      // Up to 30 s for the daemon's pass, which waits for nothing but bluetoothd's restart.
      for (int i = 0; i < 30; i++) {
        sleep(1);
        n = read_renamed(list); left = 0;
        for (int k = 0; k < n; k++) if (list[k].address[0]) left++;
        if (!left) break;
      }
    }
    n = read_renamed(list); left = 0;
    for (int k = 0; k < n; k++) if (list[k].address[0]) left++;
    if (left) {
      char *st = read_file(status);
      int no_access = st && strstr(st, "state=no-access");
      int waiting = st && strstr(st, "state=waiting-game");
      free(st);
      fprintf(stderr, "%s\n", no_access ? "MacGameFix has no Full Disk Access, so the helper could not give the pads their names back. "
                                          "Turn it on in System Settings, then remove the helper again."
                              : waiting ? "A game is running. Close it, then remove the helper again."
                                        : "The pads did not get their names back yet. Try again in a minute.");
      return 1;
    }
  }
  if (!testing()) launchctl("bootout", plist);
  unlink(bin); rm_rf(bundle); unlink(plist);
  char p[1100];
  const char *files[] = {"pads", "renamed", "restarts", "status", "asked", "devices-before.plist", NULL};
  for (int i = 0; files[i]; i++) { snprintf(p, sizeof p, "%s/%s", dir, files[i]); unlink(p); }
  rmdir(dir);
  return 0;
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "";
  if (!strcmp(mode, "--version")) { printf("%d\n", VERSION); return 0; }
  if (geteuid() && !testing()) { fprintf(stderr, "this needs root\n"); return 1; }
  if (!strcmp(mode, "--pass")) {
    char dir[1024]; path(dir, sizeof dir, DIR_); make_dirs(dir);
    return pass();
  }
  if (!strcmp(mode, "--install") && argc > 2) {
    const char *pads = argv[2];
    if (!strstr(pads, "dualsense") && !strstr(pads, "edge")) { fprintf(stderr, "pads: dualsense, edge or both\n"); return 2; }
    char self[1024]; uint32_t size = sizeof self;
    extern int _NSGetExecutablePath(char *, uint32_t *);
    if (_NSGetExecutablePath(self, &size)) return 1;
    return install(self, pads);
  }
  if (!strcmp(mode, "--remove")) return remove_it();
  fprintf(stderr, "usage: mgf-btlink --pass | --install dualsense,edge | --remove | --version\n");
  return 2;
}
