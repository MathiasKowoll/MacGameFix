// pacer: an experiment against the stop Rosetta makes when its store of translated code fills up.
//
// Forza Horizon 6's protection rewrites code all the time. Under Rosetta every rewritten piece that runs again
// is translated again, the translator's store fills, and Rosetta empties it in one go; while it does, every
// thread that needs the translator waits. That is the 100-170 ms stop every ~10 s at rest: measured in the
// game with the system call ring, and reproduced with Rosetta alone (no Wine, no game) by
// .diag/stalltest/trapfreeze.c. There the stop lasts about 0.4 us per translation held, and one thread that
// keeps running large, always new functions makes the store empty often with little in it: the longest stop
// went from 318 ms to 6-34 ms. It also cost the other threads much of their translator time and one core.
// Whether the trade is good in the game is what this is for.
//
// Built only with -DMGF_FH6_PACER. The thread does nothing until C:\mgf\pacer.txt says otherwise; it reads
// the file four times a second, so the experiment is switched from outside while the game runs:
//   <duty> [bytes] [body]      duty 0-100, the share of each 10 ms it works (0 or no file: off)
//                              bytes of each function (64-65536, default 4096)
//                              body 0 add eax,1   1 popcnt eax,ecx (default)   2 bsr eax,ecx
// Every two seconds a line goes to C:\mgf\fh6-pacer-<pid>.log: the system time, the settings, functions made
// and the longest single function (write, translate, run), which is a stop as this thread saw it.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later
#ifndef MGF_PACER_H
#define MGF_PACER_H
#ifdef MGF_FH6_PACER

#define PACER_REGION ((SIZE_T)64 << 20)

static DWORD WINAPI pacer_thread(LPVOID unused)
{
    static const unsigned char bodies[3][5] = { {0x05, 1, 0, 0, 0}, {0xf3, 0x0f, 0xb8, 0xc1}, {0x0f, 0xbd, 0xc1} };
    static const unsigned body_len[3] = { 5, 4, 3 };
    static char path[MAX_PATH];
    unsigned char *region = NULL;
    SIZE_T offset = 0;
    unsigned duty = 0, bytes = 4096, body = 1, value = 1;
    unsigned long long made = 0, made_logged = 0;
    LONGLONG freq, last_read = 0, last_log, worst = 0;
    LARGE_INTEGER f;
    FILE *log;

    (void)unused;
    QueryPerformanceFrequency(&f); freq = f.QuadPart;
    CreateDirectoryA("C:\\mgf", NULL);
    snprintf(path, sizeof path, "C:\\mgf\\fh6-pacer-%lu.log", (unsigned long)GetCurrentProcessId());
    log = fopen(path, "w");
    if (log) { fprintf(log, "# fh6 pacer (see pacer.h): filetime duty bytes body made_since_last longest_us\n"); fflush(log); }
    last_log = ft_now();
    for (;;) {
        LONGLONG now = ft_now(), slice;
        if ((now - last_read) * 4 >= freq) {
            FILE *c = fopen("C:\\mgf\\pacer.txt", "r");
            unsigned d = 0, b = 4096, k = 1;
            if (c) { if (fscanf(c, "%u %u %u", &d, &b, &k) < 1) d = 0; fclose(c); }
            duty = d > 100 ? 100 : d; bytes = b < 64 ? 64 : b > 65536 ? 65536 : b; body = k > 2 ? 1 : k;
            last_read = now;
        }
        if (log && (now - last_log) >= 2 * freq) {
            FILETIME ft; GetSystemTimePreciseAsFileTime(&ft);
            fprintf(log, "%llu %u %u %u %llu %lld\n", ((unsigned long long)ft.dwHighDateTime << 32) | ft.dwLowDateTime, duty, bytes, body,
                    made - made_logged, (long long)(worst * 1000000 / freq));
            fflush(log); made_logged = made; worst = 0; last_log = now;
        }
        if (!duty) { Sleep(100); continue; }
        if (!region) {
            region = VirtualAlloc(NULL, PACER_REGION, MEM_RESERVE | MEM_COMMIT, PAGE_EXECUTE_READWRITE);
            if (!region) { if (log) { fprintf(log, "# no memory for the region\n"); fflush(log); } return 0; }
        }
        slice = now;
        do {      // duty percent of 10 ms
            unsigned char *p;
            unsigned n = 0;
            LONGLONG t0 = ft_now(), t;
            if (offset + bytes > PACER_REGION) offset = 0;
            p = region + offset; offset += bytes;
            p[n++] = 0xb8; memcpy(p + n, &value, 4); n += 4;       // mov eax, value: makes every function new
            while (n + body_len[body] + 1 <= bytes) { memcpy(p + n, bodies[body], body_len[body]); n += body_len[body]; }
            p[n] = 0xc3;
            ((unsigned (*)(void))p)();
            value += 3; made++;
            t = ft_now() - t0; if (t > worst) worst = t;
        } while ((ft_now() - slice) * 10000 < (LONGLONG)duty * freq);
        if (duty < 100) Sleep((100 - duty) / 10);
    }
}
static void pacer_init(void) { CloseHandle(CreateThread(NULL, 0, pacer_thread, NULL, 0, NULL)); }
#else
static void pacer_init(void) {}
#endif
#endif
