#include "notproton_plugin.h"

#include <errno.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <signal.h>
#include <string.h>
#include <sys/ucontext.h>
#include <sys/utsname.h>
#include <unistd.h>

#define TAG "mgf-linux-uname"

#define LINUX_EFAULT 14

static const struct np_plugin_api *api;
static struct sigaction before;
static struct {
    char sysname[65], nodename[65], release[65], version[65], machine[65], domainname[65];
} answer;

static int copy(uintptr_t from, uintptr_t to, size_t len) {
    mach_vm_size_t got = 0;
    return mach_vm_read_overwrite(mach_task_self(), from, len, to, &got) == KERN_SUCCESS && got == len;
}

static uint64_t fill(uintptr_t buffer) {
    return copy((uintptr_t)&answer, buffer, sizeof(answer)) ? 0 : (uint64_t)-LINUX_EFAULT;
}

#if defined(__x86_64__)

static int answered(ucontext_t *uc) {
    _STRUCT_X86_THREAD_STATE64 *ss = &uc->uc_mcontext->__ss;
    unsigned char insn[2];
    if (ss->__rax != 0x3f || !copy(ss->__rip - 2, (uintptr_t)insn, 2) || insn[0] != 0x0f || insn[1] != 0x05) return 0;
    ss->__rax = fill(ss->__rdi);
    return 1;
}

#else

#define SVC_0 0xd4000001u
#define CARRY 0x20000000u

static int answered(ucontext_t *uc) {
    _STRUCT_ARM_THREAD_STATE64 *ss = &uc->uc_mcontext->__ss;
    uint32_t insn;
    if (ss->__x[8] != 160 || !copy(ss->__pc - 4, (uintptr_t)&insn, 4) || insn != SVC_0) return 0;
    int lost = ss->__x[0] == ENOSYS && (ss->__cpsr & CARRY);
    ss->__x[0] = fill(ss->__x[lost ? 2 : 0]);
    ss->__cpsr &= ~CARRY;
    return 1;
}

#endif

static void on_sys(int sig, siginfo_t *info, void *context) {
    if (answered(context)) return;
    if (before.sa_flags & SA_SIGINFO) before.sa_sigaction(sig, info, context);
    else if (before.sa_handler == SIG_DFL) {
        signal(sig, SIG_DFL);
        kill(getpid(), sig);
    } else if (before.sa_handler != SIG_IGN) before.sa_handler(sig);
}

static void arm(const struct mach_header_64 *mh, intptr_t slide, const char *image) {
    struct sigaction mine;
    struct utsname mac;
    (void)mh; (void)slide; (void)image;
    if (uname(&mac) || sigaction(SIGSYS, NULL, &before)) {
        api->log(TAG, "not armed: %s", strerror(errno));
        return;
    }
    strlcpy(answer.sysname, mac.sysname, sizeof(answer.sysname));
    strlcpy(answer.nodename, mac.nodename, sizeof(answer.nodename));
    strlcpy(answer.release, mac.release, sizeof(answer.release));
    strlcpy(answer.version, mac.version, sizeof(answer.version));
    strlcpy(answer.machine, mac.machine, sizeof(answer.machine));
    mine = before;
    mine.sa_sigaction = on_sys;
    mine.sa_flags |= SA_SIGINFO | SA_ONSTACK | SA_RESTART;
    if (sigaction(SIGSYS, &mine, NULL)) api->log(TAG, "not armed: %s", strerror(errno));
    else api->log(TAG, "Linux's uname system call is answered");
}

__attribute__((constructor)) static void linux_uname_init(void) {
    if (!(api = np_plugin_api())) {
        fprintf(stderr, TAG ": plugin-host.dylib isn't loaded, not armed\n");
        return;
    }
    api->on_first_image("win32u.so", "-unix/", arm);
}
