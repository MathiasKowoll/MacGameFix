/* A check for a second view of hid.dll, as FH6 build 498592 maps one: the file mapped again as an
 * image, then unmapped, and hid.dll's five exports that xinput.c holds called after it.
 *
 * Before pe.c left a second view of a taken DLL alone, the library took hid.dll's exports again
 * in that view and kept its pointers to hid.dll's own functions there: once the view was unmapped
 * the next HidD_GetPreparsedData jumped into memory that was no longer hid.dll, and FH6 stopped
 * with FHE21 as it opened the game pads. Here each export is asked what checks/hid.c asks, and
 * has to give hid.dll's own refusal: with the library and without it, exit 0.
 * 1: an answer was not hid.dll's, or the second view could not be made; the line says which.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: LGPL-2.1-or-later */

#include <windows.h>
#include <hidsdi.h>
#include <stdio.h>

#ifndef HIDP_STATUS_INVALID_PREPARSED_DATA
#define HIDP_STATUS_INVALID_PREPARSED_DATA ((NTSTATUS)0xC0110001)
#endif

int main(void)
{
    char none[256] = {0}, report[64] = {0};
    PHIDP_PREPARSED_DATA parsed = (PHIDP_PREPARSED_DATA)none, got = NULL;
    HIDP_VALUE_CAPS caps[4];
    USHORT caps_count = 4;
    USAGE usages[8];
    ULONG usage_count = 8, value = 0;
    NTSTATUS status;
    WCHAR path[MAX_PATH];
    HANDLE file, section;
    void *view;
    int i;

    /* hid.dll is loaded (this program imports it): map its file a second time, as an image. */
    if (!GetModuleFileNameW(GetModuleHandleW(L"hid.dll"), path, MAX_PATH))
        return printf("hid.dll is not loaded\n"), 1;
    for (i = 0; i < 2; i++) {
        file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
        if (file == INVALID_HANDLE_VALUE) return printf("hid.dll could not be opened\n"), 1;
        section = CreateFileMappingW(file, NULL, PAGE_READONLY | SEC_IMAGE, 0, 0, NULL);
        view = section ? MapViewOfFile(section, FILE_MAP_READ, 0, 0, 0) : NULL;
        if (!view) return printf("hid.dll could not be mapped a second time\n"), 1;
        UnmapViewOfFile(view);
        CloseHandle(section);
        CloseHandle(file);
    }
    /* The second view's place, taken by memory that is no hid.dll, as it was in FH6. */
    VirtualAlloc(view, 0x10000, MEM_RESERVE | MEM_COMMIT, PAGE_EXECUTE_READWRITE);

    if (HidD_GetPreparsedData(INVALID_HANDLE_VALUE, &got))
        return printf("HidD_GetPreparsedData gave parsed data for no device\n"), 1;
    if ((status = HidP_GetValueCaps(HidP_Input, caps, &caps_count, parsed)) != HIDP_STATUS_INVALID_PREPARSED_DATA)
        return printf("HidP_GetValueCaps answered %#lx\n", (unsigned long)status), 1;
    if ((status = HidP_GetUsageValue(HidP_Input, 1, 0, 0x30, &value, parsed, report, sizeof(report)))
            != HIDP_STATUS_INVALID_PREPARSED_DATA)
        return printf("HidP_GetUsageValue answered %#lx\n", (unsigned long)status), 1;
    if ((status = HidP_GetUsages(HidP_Input, 9, 0, usages, &usage_count, parsed, report, sizeof(report)))
            != HIDP_STATUS_INVALID_PREPARSED_DATA)
        return printf("HidP_GetUsages answered %#lx\n", (unsigned long)status), 1;
    if (!HidD_FreePreparsedData(NULL))
        return printf("HidD_FreePreparsedData refused nothing to free\n"), 1;
    printf("hid.dll answered as itself after a second view came and went\n");
    return 0;
}
