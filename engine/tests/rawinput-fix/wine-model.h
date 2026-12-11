/*
 * wine-model.h -- the oracle of rawinput-wraptest.c: Wine's GetRawInputDeviceList as the test's
 * "real" function. It is a transcription, branch by branch, of two functions of
 * dlls/win32u/rawinput.c in the Wine 11.21 tree of CrossOver 27.0.0.41303, the tree NotProton's
 * runner notproton-fex-rosetta-41303 is built from. The file:line after each branch is where a reviewer
 * finds it there. user32's GetRawInputDeviceList forwards to NtUserGetRawInputDeviceList
 * unchanged (dlls/user32/user32.spec:662).
 *
 * What is not transcribed, and stands in the four functions the test supplies:
 *   wm_tick()            NtGetTickCount (dlls/ntdll/unix/sync.c:2661-2665), the counter the server
 *                        advances every 16 ms and GetTickCount reads too;
 *   wm_lock/wm_unlock()  rawinput_mutex (rawinput.c:67), one per process;
 *   wm_enumerate()       the rescan itself (rawinput.c:295-305): every device closed, then mice,
 *                        keyboards and HID devices read again from the registry and opened. Its
 *                        cost is what the test makes it last (read in the game on 2026-12-10: 2 to
 *                        25 ms in the game's calls without the DLL; with it, the longest call of
 *                        the DLL's thread was 57.7 ms in one run and 125.4 ms in another);
 *   wm_set_last_error()  RtlSetLastWin32Error.
 *
 * It is a model: it says what this Wine does as far as the source was read, not what a run did.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#ifndef WINE_MODEL_H
#define WINE_MODEL_H

#define WM_MAX_DEVICES 24
struct wm_device { HANDLE handle; DWORD type; };    /* struct device (rawinput.c:54-62): handle and info.dwType */

static DWORD wm_tick(void);
static void wm_lock(void);
static void wm_unlock(void);
static unsigned wm_enumerate(struct wm_device *out, unsigned max);
static void wm_set_last_error(DWORD err);

static struct wm_device wm_devices[WM_MAX_DEVICES];     /* static struct list devices                rawinput.c:66 */
static unsigned wm_device_count;
static unsigned int wm_last_check;                      /* static unsigned int last_check            rawinput.c:287 */

/* rawinput_update_device_list( BOOL force )                                                         rawinput.c:284-306 */
static void wm_update_device_list(BOOL force)
{
    unsigned int ticks = wm_tick();                                                               /* rawinput.c:286 */
    if (ticks - wm_last_check <= 2000 && !force) return;                                          /* rawinput.c:292 */
    wm_last_check = ticks;                                              /* before the rescan         rawinput.c:293 */
    wm_device_count = wm_enumerate(wm_devices, WM_MAX_DEVICES);                                   /* rawinput.c:295-305 */
}

/* NtUserGetRawInputDeviceList( device_list, device_count, size )                                    rawinput.c:327-374 */
static UINT wm_GetRawInputDeviceList(RAWINPUTDEVICELIST *device_list, UINT *device_count, UINT size)
{
    unsigned int count = 0, i;

    if (size != sizeof(*device_list))                                                             /* rawinput.c:334 */
    {
        wm_set_last_error(ERROR_INVALID_PARAMETER);                                               /* rawinput.c:336 */
        return ~0u;                                                                               /* rawinput.c:337 */
    }

    if (!device_count)                                                                            /* rawinput.c:340 */
    {
        wm_set_last_error(ERROR_NOACCESS);                                                        /* rawinput.c:342 */
        return ~0u;                                                                               /* rawinput.c:343 */
    }

    wm_lock();                                                                                    /* rawinput.c:346 */

    wm_update_device_list(FALSE);                                                                 /* rawinput.c:348 */

    for (i = 0; i < wm_device_count; i++)                                                         /* rawinput.c:350 */
    {
        if (*device_count < ++count || !device_list) continue;                                    /* rawinput.c:352 */
        device_list->hDevice = wm_devices[i].handle;                                              /* rawinput.c:353 */
        device_list->dwType = wm_devices[i].type;                                                 /* rawinput.c:354 */
        device_list++;                                                                            /* rawinput.c:355 */
    }

    wm_unlock();                                                                                  /* rawinput.c:358 */

    if (!device_list)                                                                             /* rawinput.c:360 */
    {
        *device_count = count;                                                                    /* rawinput.c:362 */
        return 0;                                                                                 /* rawinput.c:363 */
    }

    if (*device_count < count)                                                                    /* rawinput.c:366 */
    {
        wm_set_last_error(ERROR_INSUFFICIENT_BUFFER);                                             /* rawinput.c:368 */
        *device_count = count;                                                                    /* rawinput.c:369 */
        return ~0u;                                                                               /* rawinput.c:370 */
    }

    return count;                                                                                 /* rawinput.c:373 */
}

/* What NtUserRegisterRawInputDevices does to the list and the clock, and nothing else of it: the
 * lock (rawinput.c:698), a forced rescan (rawinput.c:714), the unlock (rawinput.c:743). The same
 * forced rescan is what an unknown handle gets in GetRawInputDeviceInfo (rawinput.c:316, :402). */
static void wm_forced_rescan(void)
{
    wm_lock();                                                                                    /* rawinput.c:698 */
    wm_update_device_list(TRUE);                                                                  /* rawinput.c:714 */
    wm_unlock();                                                                                  /* rawinput.c:743 */
}

#endif
