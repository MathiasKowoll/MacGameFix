/* Loads the Windows modules the controls change, so the controls' map hook sees them. */
#include <windows.h>
#include <stdio.h>
int main(void)
{
    static const char *const mods[] = {"setupapi.dll", "hid.dll", "mmdevapi.dll"};
    unsigned i;
    for (i = 0; i < 3; i++) printf("%s: %p\n", mods[i], (void *)LoadLibraryA(mods[i]));
    Sleep(1500);
    return 0;
}
