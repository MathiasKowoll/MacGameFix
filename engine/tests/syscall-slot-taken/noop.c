/* A DLL that does nothing: what a NotProton row loads so that plugin-host takes the map calls. */
#include <windows.h>
BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, void *reserved)
{
    (void)inst, (void)reason, (void)reserved;
    return TRUE;
}
