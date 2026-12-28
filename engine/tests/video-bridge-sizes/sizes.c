/*
 * The video bridge (fixes/p5s-video-bridge.c) with movies of more than one size.
 *
 * Does what a game with this player does, without a movie: a D3D9Ex device makes a shared
 * render target, a D3D11 device opens its handle, and an NV12 surface is blitted into the
 * target. Then it reads the D3D11 texture back and compares every pixel with the picture that
 * went in. The sizes are those of STRANGER OF PARADISE in issue 434: 1920x1080, then 1352x764,
 * then 1920x1080 again.
 *
 *   sizes.exe <bridge.dll>        exit 0 when every picture is right
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <d3d9.h>
#include <d3d11.h>
#include <stdio.h>
#include <stdlib.h>

#define NV12 ((D3DFORMAT)MAKEFOURCC('N','V','1','2'))
#define NEED(x) do { HRESULT h_ = (x); if (FAILED(h_)) { printf("%s -> %#lx\n", #x, h_); fflush(stdout); return 2; } } while (0)

static BYTE luma(UINT x, UINT y, UINT n) { return (BYTE)(16 + (x / 8 * 3 + y / 8 * 5 + n * 40) % 220); }

static IDirect3DDevice9Ex *d9;
static ID3D11Device *d11;
static ID3D11DeviceContext *ctx;

/* One movie of one frame. The game keeps nothing from the movie before. */
static int movie(UINT w, UINT h, UINT n)
{
    IDirect3DSurface9 *target, *source;
    ID3D11Texture2D *opened, *staging;
    D3D11_TEXTURE2D_DESC desc;
    D3D11_MAPPED_SUBRESOURCE map;
    D3DLOCKED_RECT lock;
    HANDLE shared = NULL;
    UINT x, y, wrong = 0;

    NEED(IDirect3DDevice9Ex_CreateRenderTarget(d9, w, h, D3DFMT_X8R8G8B8, D3DMULTISAMPLE_NONE, 0, FALSE, &target, &shared));
    if (!shared) { printf("movie %u: no shared handle\n", n); return 2; }
    NEED(ID3D11Device_OpenSharedResource(d11, shared, &IID_ID3D11Texture2D, (void **)&opened));
    NEED(IDirect3DDevice9Ex_CreateOffscreenPlainSurface(d9, w, h, NV12, D3DPOOL_DEFAULT, &source, NULL));
    NEED(IDirect3DSurface9_LockRect(source, &lock, NULL, 0));
    for (y = 0; y < h; y++)
        for (x = 0; x < w; x++) ((BYTE *)lock.pBits)[y * lock.Pitch + x] = luma(x, y, n);
    memset((BYTE *)lock.pBits + h * lock.Pitch, 128, h / 2 * lock.Pitch);
    IDirect3DSurface9_UnlockRect(source);
    NEED(IDirect3DDevice9Ex_StretchRect(d9, source, NULL, target, NULL, D3DTEXF_NONE));

    ID3D11Texture2D_GetDesc(opened, &desc);
    printf("movie %u: %ux%u, the game's texture is %ux%u", n, w, h, desc.Width, desc.Height);
    desc.Usage = D3D11_USAGE_STAGING; desc.BindFlags = 0; desc.MiscFlags = 0; desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    NEED(ID3D11Device_CreateTexture2D(d11, &desc, NULL, &staging));
    ID3D11DeviceContext_CopyResource(ctx, (ID3D11Resource *)staging, (ID3D11Resource *)opened);
    NEED(ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)staging, 0, D3D11_MAP_READ, 0, &map));
    /* What the game samples is the whole texture, stretched: another size is wrong by itself. */
    for (y = 0; y < h && y < desc.Height; y++)
        for (x = 0; x < w && x < desc.Width; x++)
        {
            const BYTE *p = (const BYTE *)map.pData + y * map.RowPitch + x * 4;
            int want = (298 * (luma(x, y, n) - 16) + 128) >> 8, i;
            if (want > 255) want = 255;
            for (i = 0; i < 3; i++) if (abs(p[i] - want) > 2) { wrong++; break; }
        }
    ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)staging, 0);
    x = desc.Width == w && desc.Height == h && !wrong;
    printf(", %u of %u pixels wrong  %s\n", wrong, w * h, x ? "ok" : "WRONG"); fflush(stdout);
    ID3D11Texture2D_Release(staging); ID3D11Texture2D_Release(opened);
    IDirect3DSurface9_Release(source); IDirect3DSurface9_Release(target);
    return !x;
}

int main(int argc, char **argv)
{
    D3DPRESENT_PARAMETERS pp = { .Windowed = TRUE, .SwapEffect = D3DSWAPEFFECT_DISCARD, .BackBufferWidth = 64, .BackBufferHeight = 64 };
    IDirect3D9Ex *d3d9;
    HWND wnd;
    static const UINT sizes[][2] = { {1920, 1080}, {1352, 764}, {1920, 1080}, {1352, 764}, {640, 360}, {1920, 1080},
        /* more sizes than the bridge keeps (8), then the first two again */
        {800, 600}, {1024, 576}, {1280, 720}, {2560, 1440}, {3840, 2160}, {854, 480}, {1600, 900}, {1920, 1080}, {1352, 764} };
    UINT i;
    int bad = 0;

    if (argc < 2 || !LoadLibraryA(argv[1])) { printf("cannot load the bridge: %lu\n", GetLastError()); return 2; }
    Sleep(3000);        /* its worker thread hooks this program's imports */
    wnd = CreateWindowA("static", "", WS_POPUP, 0, 0, 64, 64, NULL, NULL, NULL, NULL);   /* never shown */
    NEED(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &d11, NULL, &ctx));
    NEED(Direct3DCreate9Ex(D3D_SDK_VERSION, &d3d9));
    NEED(IDirect3D9Ex_CreateDeviceEx(d3d9, 0, D3DDEVTYPE_HAL, wnd, D3DCREATE_HARDWARE_VERTEXPROCESSING | D3DCREATE_MULTITHREADED, &pp, NULL, &d9));
    for (i = 0; i < sizeof(sizes) / sizeof(sizes[0]); i++) bad |= movie(sizes[i][0], sizes[i][1], i + 1);
    printf("%s\n", bad ? "FAILED" : "passed"); fflush(stdout);
    TerminateProcess(GetCurrentProcess(), bad ? 1 : 0);
}
