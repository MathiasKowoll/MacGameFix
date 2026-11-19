/*
 * d3d11-plan-recorder.c -- writes down every pipeline a Direct3D 11 game draws
 * with, so that the same list can be compiled ahead of time on any Mac.
 *
 * WHY. A Direct3D 11 game never says in advance which shaders it will draw with
 * which render state. D3DMetal finds out at the draw, and Metal then compiles
 * the functions for that exact combination on the spot: the hitch the first
 * time anything new comes on screen. Measured 2026-11-18 on Ori and the Will of
 * the Wisps (NotProton, D3DMetal 4, M4 Max): of 70 seconds with a frame gap
 * over 50 ms, 60 were seconds in which Metal compiled a shader; with the
 * combinations of a recorded list compiled beforehand, 1,123 compilations
 * became 6. What Metal compiles is not the shader but the shader in a state:
 * that game has some 19,600 shaders and some 84,000 such variants, so the list
 * of combinations is what has to be known, and only play can tell it.
 *
 * WHAT IT WRITES. One line for each new combination, in the format of
 * macprotips's ori-shader-warmer (github.com/macprotips/ori-shader-warmer),
 * whose list for that game is what showed the idea works:
 *
 *   <vertex shader> <pixel shader|-> <formats>/<depth>/<blend>/<depth state>/<samples> <input layout|-> <strides>
 *
 * A shader is named by its content -- the 16 bytes of its DXBC checksum and the
 * first four of its SHA-1 -- so the list holds no shader, only names, and a
 * warm-up finds the shaders in the player's own copy of the game. The list goes
 * to C:\mgf\plans\<exe>.txt in the game's prefix, appended as the game runs;
 * what is already in it is not written again.
 *
 * HOW. It rides in as version.dll in the game's folder, which nearly every
 * game loads at start (the installer makes Wine prefer this one for the game's
 * executable alone), and forwards every export to where Wine implements it. A
 * thread waits for d3d11.dll, makes a device of its own to reach the class
 * tables D3DMetal's device and context share with the game's, and patches them:
 * the two shader creators and the input-layout creator, to know each object by
 * what it was made from; the context's state setters, which only note what is
 * bound; and the draws, which look at the note. A draw whose bound objects were
 * seen together before costs one hash and one comparison.
 *
 * NOT COVERED: a shader or layout created before the tables were patched (its
 * draws are counted in the log and left out), deferred contexts, geometry and
 * tessellation stages, and compute.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define SLOT(type, method) (offsetof(type##Vtbl, method) / sizeof(void *))

static FILE *logf_, *planf;
static CRITICAL_SECTION lock;

static void logline(const char *fmt, ...)
{
    va_list ap;
    if (!logf_) return;
    va_start(ap, fmt); vfprintf(logf_, fmt, ap); va_end(ap);
    fputc('\n', logf_); fflush(logf_);
}

/* ---- SHA-1, for the shader's name ---- */

static unsigned rol(unsigned v, int n) { return (v << n) | (v >> (32 - n)); }

static void sha1(const unsigned char *data, size_t len, unsigned char out[20])
{
    unsigned h[5] = { 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0 };
    unsigned long long bits = (unsigned long long)len * 8;
    size_t padded = ((len + 8) / 64 + 1) * 64, off;
    unsigned char block[64];
    for (off = 0; off < padded; off += 64)
    {
        unsigned w[80], a, b, c, d, e, i;
        for (i = 0; i < 64; i++)
        {
            size_t p = off + i;
            if (p < len) block[i] = data[p];
            else if (p == len) block[i] = 0x80;
            else if (p >= padded - 8) block[i] = (unsigned char)(bits >> (8 * (padded - 1 - p)));
            else block[i] = 0;
        }
        for (i = 0; i < 16; i++) w[i] = (unsigned)block[4 * i] << 24 | block[4 * i + 1] << 16 | block[4 * i + 2] << 8 | block[4 * i + 3];
        for (i = 16; i < 80; i++) w[i] = rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        a = h[0]; b = h[1]; c = h[2]; d = h[3]; e = h[4];
        for (i = 0; i < 80; i++)
        {
            unsigned f, k, t;
            if (i < 20) { f = (b & c) | (~b & d); k = 0x5a827999; }
            else if (i < 40) { f = b ^ c ^ d; k = 0x6ed9eba1; }
            else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8f1bbcdc; }
            else { f = b ^ c ^ d; k = 0xca62c1d6; }
            t = rol(a, 5) + f + e + k + w[i]; e = d; d = c; c = rol(b, 30); b = a; a = t;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e;
    }
    for (off = 0; off < 20; off++) out[off] = (unsigned char)(h[off / 4] >> (8 * (3 - off % 4)));
}

/* A shader's name: its DXBC checksum (bytes 4 to 19) and the first four bytes of its SHA-1. */
static void shader_name(const void *code, SIZE_T len, char out[48])
{
    static const char hex[] = "0123456789abcdef";
    const unsigned char *b = code;
    unsigned char h[20];
    int i, n = 0;
    out[0] = 0;
    if (!code || len < 32 || memcmp(b, "DXBC", 4)) return;
    sha1(b, len, h);
    for (i = 4; i < 20; i++) { out[n++] = hex[b[i] >> 4]; out[n++] = hex[b[i] & 15]; }
    out[n++] = '_';
    for (i = 0; i < 4; i++) { out[n++] = hex[h[i] >> 4]; out[n++] = hex[h[i] & 15]; }
    out[n] = 0;
}

/* ---- what each shader and input layout was made from, by the object's address ---- */

struct known { const void *ptr; char *text; unsigned slots; };   /* slots: for a layout, the vertex-buffer slots it reads */
struct table { struct known *e; unsigned cap, used; };
static struct table shaders, layouts;
/* Bumped whenever an address is given a new meaning: what was seen with the old one says nothing of the new. */
static volatile LONG generation;

static unsigned ptr_hash(const void *p) { ULONG_PTR v = (ULONG_PTR)p; v ^= v >> 17; v *= 0x9e3779b1u; return (unsigned)(v ^ (v >> 15)); }

static struct known *find(struct table *t, const void *ptr)
{
    unsigned i;
    if (!t->cap) return NULL;
    for (i = ptr_hash(ptr) & (t->cap - 1); t->e[i].ptr; i = (i + 1) & (t->cap - 1))
        if (t->e[i].ptr == ptr) return &t->e[i];
    return NULL;
}

static void put(struct table *t, const void *ptr, const char *text, unsigned slots)
{
    struct known *k;
    unsigned i;
    if (t->used * 2 >= t->cap)
    {
        struct table bigger = { calloc(t->cap ? t->cap * 2 : 4096, sizeof(struct known)), t->cap ? t->cap * 2 : 4096, 0 };
        if (!bigger.e) return;
        for (i = 0; i < t->cap; i++) if (t->e[i].ptr)
        {
            unsigned j = ptr_hash(t->e[i].ptr) & (bigger.cap - 1);
            while (bigger.e[j].ptr) j = (j + 1) & (bigger.cap - 1);
            bigger.e[j] = t->e[i]; bigger.used++;
        }
        free(t->e); *t = bigger;
    }
    if ((k = find(t, ptr)))
    {
        if (!strcmp(k->text, text) && k->slots == slots) return;
        free(k->text); k->text = _strdup(text); k->slots = slots;
        InterlockedIncrement(&generation);
        return;
    }
    i = ptr_hash(ptr) & (t->cap - 1);
    while (t->e[i].ptr) i = (i + 1) & (t->cap - 1);
    t->e[i].ptr = ptr; t->e[i].text = _strdup(text); t->e[i].slots = slots; t->used++;
}

/* ---- the lines already written ---- */

static unsigned long long *lines;
static unsigned lines_cap, lines_used;
static LONG written, unknown_draws;

static unsigned long long fnv(const char *s) { unsigned long long h = 1469598103934665603ull; while (*s) { h ^= (unsigned char)*s++; h *= 1099511628211ull; } return h ? h : 1; }

/* TRUE when the line is new, and it is then remembered. */
static BOOL remember(unsigned long long h)
{
    unsigned i;
    if (lines_used * 2 >= lines_cap)
    {
        unsigned cap = lines_cap ? lines_cap * 2 : 1 << 16, j;
        unsigned long long *bigger = calloc(cap, sizeof(*bigger));
        if (!bigger) return FALSE;
        for (j = 0; j < lines_cap; j++) if (lines[j])
        {
            unsigned k = (unsigned)lines[j] & (cap - 1);
            while (bigger[k]) k = (k + 1) & (cap - 1);
            bigger[k] = lines[j];
        }
        free(lines); lines = bigger; lines_cap = cap;
    }
    for (i = (unsigned)h & (lines_cap - 1); lines[i]; i = (i + 1) & (lines_cap - 1)) if (lines[i] == h) return FALSE;
    lines[i] = h; lines_used++;
    return TRUE;
}

/* ---- what is bound, one note for each context ---- */

struct bound
{
    void *ctx;
    void *vs, *ps, *layout, *blend, *depth, *rtv[8], *dsv;
    UINT rtvs, strides[8];
    BOOL dirty;
    /* The combinations of addresses already looked at, under one generation. */
    unsigned long long seen[1 << 14];
    LONG seen_generation;
};
static struct bound *contexts[8];

static struct bound *note_of(void *ctx)
{
    int i;
    for (i = 0; i < 8; i++) if (contexts[i] && contexts[i]->ctx == ctx) return contexts[i];
    EnterCriticalSection(&lock);
    for (i = 0; i < 8; i++) if (!contexts[i])
    {
        struct bound *b = calloc(1, sizeof(*b));
        if (b) { b->ctx = ctx; b->dirty = TRUE; contexts[i] = b; }
        LeaveCriticalSection(&lock);
        if (b) logline("context %p noted", ctx);
        return b;
    }
    LeaveCriticalSection(&lock);
    return NULL;
}

static int append(char *out, int n, int max, const char *fmt, ...)
{
    va_list ap;
    int r;
    if (n >= max - 1) return n;
    va_start(ap, fmt); r = vsnprintf(out + n, max - n, fmt, ap); va_end(ap);
    return r < 0 || r >= max - n ? max - 1 : n + r;
}

/* The combination bound now, as a line of the plan. FALSE when a shader or layout is not known. */
static BOOL line_of(struct bound *b, char *out, int max)
{
    struct known *vs = find(&shaders, b->vs), *ps = b->ps ? find(&shaders, b->ps) : NULL, *il = b->layout ? find(&layouts, b->layout) : NULL;
    D3D11_BLEND_DESC bd;
    D3D11_DEPTH_STENCIL_DESC dd;
    UINT i, samples = 1, slots;
    char depth = 'N';
    int n = 0;
    if (!vs || (b->ps && !ps) || (b->layout && !il)) return FALSE;
    n = append(out, n, max, "%s %s ", vs->text, ps ? ps->text : "-");
    for (i = 0; i < b->rtvs; i++)
    {
        D3D11_RENDER_TARGET_VIEW_DESC rd;
        ID3D11Resource *res = NULL;
        ID3D11Texture2D *tex = NULL;
        if (!b->rtv[i]) continue;
        ID3D11RenderTargetView_GetDesc((ID3D11RenderTargetView *)b->rtv[i], &rd);
        ID3D11RenderTargetView_GetResource((ID3D11RenderTargetView *)b->rtv[i], &res);
        if (res && SUCCEEDED(ID3D11Resource_QueryInterface(res, &IID_ID3D11Texture2D, (void **)&tex)))
        {
            D3D11_TEXTURE2D_DESC td;
            ID3D11Texture2D_GetDesc(tex, &td);
            samples = td.SampleDesc.Count ? td.SampleDesc.Count : 1;
            ID3D11Texture2D_Release(tex);
        }
        if (res) ID3D11Resource_Release(res);
        n = append(out, n, max, "%s%u", n && out[n - 1] != ' ' ? "," : "", (unsigned)rd.Format);
    }
    if (b->dsv)
    {
        D3D11_DEPTH_STENCIL_VIEW_DESC vd;
        ID3D11DepthStencilView_GetDesc((ID3D11DepthStencilView *)b->dsv, &vd);
        depth = vd.Format == DXGI_FORMAT_D24_UNORM_S8_UINT ? 'S' : vd.Format == DXGI_FORMAT_D32_FLOAT_S8X24_UINT ? 'T' : 'D';
        if (!b->rtvs)
        {
            ID3D11Resource *res = NULL;
            ID3D11Texture2D *tex = NULL;
            ID3D11DepthStencilView_GetResource((ID3D11DepthStencilView *)b->dsv, &res);
            if (res && SUCCEEDED(ID3D11Resource_QueryInterface(res, &IID_ID3D11Texture2D, (void **)&tex)))
            {
                D3D11_TEXTURE2D_DESC td;
                ID3D11Texture2D_GetDesc(tex, &td);
                samples = td.SampleDesc.Count ? td.SampleDesc.Count : 1;
                ID3D11Texture2D_Release(tex);
            }
            if (res) ID3D11Resource_Release(res);
        }
    }
    n = append(out, n, max, "/%c/", depth);
    /* No blend state bound is Direct3D's default: off, one and zero, every channel written. */
    if (b->blend) ID3D11BlendState_GetDesc((ID3D11BlendState *)b->blend, &bd);
    else
    {
        memset(&bd, 0, sizeof(bd));
        bd.RenderTarget[0].SrcBlend = bd.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ONE;
        bd.RenderTarget[0].DestBlend = bd.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_ZERO;
        bd.RenderTarget[0].BlendOp = bd.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
        bd.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    }
    /* One entry when every target blends alike, all eight when each has its own, as the list's format has them. */
    for (i = 0; i < (bd.IndependentBlendEnable ? 8u : 1u); i++)
    {
        const D3D11_RENDER_TARGET_BLEND_DESC *t = &bd.RenderTarget[i];
        n = append(out, n, max, "%s%d,%d,%d,%d,%d,%d,%d,%d", i ? "|" : "", t->BlendEnable ? 1 : 0, t->SrcBlend, t->DestBlend, t->BlendOp,
                   t->SrcBlendAlpha, t->DestBlendAlpha, t->BlendOpAlpha, t->RenderTargetWriteMask);
    }
    /* No depth state bound is the default: on, written, less. */
    if (b->depth) ID3D11DepthStencilState_GetDesc((ID3D11DepthStencilState *)b->depth, &dd);
    else { memset(&dd, 0, sizeof(dd)); dd.DepthEnable = TRUE; dd.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ALL; dd.DepthFunc = D3D11_COMPARISON_LESS; }
    n = append(out, n, max, "/%d,%d,%d/%u", dd.DepthEnable ? 1 : 0, dd.DepthWriteMask, dd.DepthFunc, samples);
    n = append(out, n, max, " %s ", il && il->text[0] ? il->text : "-");
    /* The strides of the first four slots, as the list's format has them, or of as many as the layout reads
     * when it reads more. A slot the layout does not read is written 0 whatever is bound there: its stride is
     * no part of the pipeline, and what a draw before left in it would make one combination look like many. */
    slots = il ? il->slots : 0;
    for (i = 0; i < 8 && (i < 4 || (slots >> i)); i++)
        n = append(out, n, max, "%s%u", i ? "," : "", (slots >> i) & 1 ? b->strides[i] : 0);
    return TRUE;
}

static void drawn(void *ctx)
{
    struct bound *b = note_of(ctx);
    unsigned long long key;
    char line[4096];
    unsigned i;
    if (!b || !b->dirty) return;
    b->dirty = FALSE;
    if (!b->vs) return;
    if (b->seen_generation != generation) { memset(b->seen, 0, sizeof(b->seen)); b->seen_generation = generation; }
    key = 1469598103934665603ull;
#define MIX(v) do { key ^= (unsigned long long)(ULONG_PTR)(v); key *= 1099511628211ull; } while (0)
    MIX(b->vs); MIX(b->ps); MIX(b->layout); MIX(b->blend); MIX(b->depth); MIX(b->dsv); MIX(b->rtvs);
    for (i = 0; i < b->rtvs; i++) MIX(b->rtv[i]);
    for (i = 0; i < 8; i++) MIX(b->strides[i]);
#undef MIX
    if (!key) key = 1;
    i = (unsigned)(key >> 20) & ((1 << 14) - 1);
    if (b->seen[i] == key) return;
    b->seen[i] = key;

    EnterCriticalSection(&lock);
    if (!line_of(b, line, sizeof(line))) InterlockedIncrement(&unknown_draws);
    else if (remember(fnv(line)) && planf)
    {
        fputs(line, planf); fputc('\n', planf); fflush(planf);
        InterlockedIncrement(&written);
    }
    LeaveCriticalSection(&lock);
}

/* ---- the device: what each shader and layout is made from ---- */

static HRESULT (WINAPI *o_CreateVertexShader)(ID3D11Device *, const void *, SIZE_T, ID3D11ClassLinkage *, ID3D11VertexShader **);
static HRESULT (WINAPI *o_CreatePixelShader)(ID3D11Device *, const void *, SIZE_T, ID3D11ClassLinkage *, ID3D11PixelShader **);
static HRESULT (WINAPI *o_CreateInputLayout)(ID3D11Device *, const D3D11_INPUT_ELEMENT_DESC *, UINT, const void *, SIZE_T, ID3D11InputLayout **);

static void know_shader(const void *obj, const void *code, SIZE_T len)
{
    char name[48];
    shader_name(code, len, name);
    if (!name[0]) return;
    EnterCriticalSection(&lock);
    put(&shaders, obj, name, 0);
    LeaveCriticalSection(&lock);
}

static HRESULT WINAPI my_CreateVertexShader(ID3D11Device *dev, const void *code, SIZE_T len, ID3D11ClassLinkage *link, ID3D11VertexShader **out)
{
    HRESULT hr = o_CreateVertexShader(dev, code, len, link, out);
    if (SUCCEEDED(hr) && out && *out) know_shader(*out, code, len);
    return hr;
}

static HRESULT WINAPI my_CreatePixelShader(ID3D11Device *dev, const void *code, SIZE_T len, ID3D11ClassLinkage *link, ID3D11PixelShader **out)
{
    HRESULT hr = o_CreatePixelShader(dev, code, len, link, out);
    if (SUCCEEDED(hr) && out && *out) know_shader(*out, code, len);
    return hr;
}

static HRESULT WINAPI my_CreateInputLayout(ID3D11Device *dev, const D3D11_INPUT_ELEMENT_DESC *e, UINT count, const void *code, SIZE_T len, ID3D11InputLayout **out)
{
    HRESULT hr = o_CreateInputLayout(dev, e, count, code, len, out);
    if (SUCCEEDED(hr) && out && *out)
    {
        char text[2048];
        UINT i, slots = 0;   /* the slots it reads, a bit for each */
        int n = 0;
        text[0] = 0;
        for (i = 0; i < count; i++)
        {
            n = append(text, n, sizeof(text), "%s%s,%u,%u,%u,%u,%u,%u", i ? ";" : "", e[i].SemanticName ? e[i].SemanticName : "", e[i].SemanticIndex,
                       (unsigned)e[i].Format, e[i].InputSlot, e[i].AlignedByteOffset, (unsigned)e[i].InputSlotClass, e[i].InstanceDataStepRate);
            if (e[i].InputSlot < 8) slots |= 1u << e[i].InputSlot;
        }
        EnterCriticalSection(&lock);
        put(&layouts, *out, text, slots);
        LeaveCriticalSection(&lock);
    }
    return hr;
}

/* ---- the context: what is bound, and the draws ---- */

static void (WINAPI *o_VSSetShader)(ID3D11DeviceContext *, ID3D11VertexShader *, ID3D11ClassInstance *const *, UINT);
static void (WINAPI *o_PSSetShader)(ID3D11DeviceContext *, ID3D11PixelShader *, ID3D11ClassInstance *const *, UINT);
static void (WINAPI *o_IASetInputLayout)(ID3D11DeviceContext *, ID3D11InputLayout *);
static void (WINAPI *o_IASetVertexBuffers)(ID3D11DeviceContext *, UINT, UINT, ID3D11Buffer *const *, const UINT *, const UINT *);
static void (WINAPI *o_OMSetRenderTargets)(ID3D11DeviceContext *, UINT, ID3D11RenderTargetView *const *, ID3D11DepthStencilView *);
static void (WINAPI *o_OMSetRenderTargetsAndUAV)(ID3D11DeviceContext *, UINT, ID3D11RenderTargetView *const *, ID3D11DepthStencilView *, UINT, UINT,
                                                 ID3D11UnorderedAccessView *const *, const UINT *);
static void (WINAPI *o_OMSetBlendState)(ID3D11DeviceContext *, ID3D11BlendState *, const FLOAT *, UINT);
static void (WINAPI *o_OMSetDepthStencilState)(ID3D11DeviceContext *, ID3D11DepthStencilState *, UINT);
static void (WINAPI *o_ClearState)(ID3D11DeviceContext *);
static void (WINAPI *o_Draw)(ID3D11DeviceContext *, UINT, UINT);
static void (WINAPI *o_DrawIndexed)(ID3D11DeviceContext *, UINT, UINT, INT);
static void (WINAPI *o_DrawInstanced)(ID3D11DeviceContext *, UINT, UINT, UINT, UINT);
static void (WINAPI *o_DrawIndexedInstanced)(ID3D11DeviceContext *, UINT, UINT, UINT, INT, UINT);
static void (WINAPI *o_DrawInstancedIndirect)(ID3D11DeviceContext *, ID3D11Buffer *, UINT);
static void (WINAPI *o_DrawIndexedInstancedIndirect)(ID3D11DeviceContext *, ID3D11Buffer *, UINT);

static void WINAPI my_VSSetShader(ID3D11DeviceContext *c, ID3D11VertexShader *s, ID3D11ClassInstance *const *ci, UINT n)
{
    struct bound *b = note_of(c);
    if (b && b->vs != s) { b->vs = s; b->dirty = TRUE; }
    o_VSSetShader(c, s, ci, n);
}

static void WINAPI my_PSSetShader(ID3D11DeviceContext *c, ID3D11PixelShader *s, ID3D11ClassInstance *const *ci, UINT n)
{
    struct bound *b = note_of(c);
    if (b && b->ps != s) { b->ps = s; b->dirty = TRUE; }
    o_PSSetShader(c, s, ci, n);
}

static void WINAPI my_IASetInputLayout(ID3D11DeviceContext *c, ID3D11InputLayout *l)
{
    struct bound *b = note_of(c);
    if (b && b->layout != l) { b->layout = l; b->dirty = TRUE; }
    o_IASetInputLayout(c, l);
}

static void WINAPI my_IASetVertexBuffers(ID3D11DeviceContext *c, UINT start, UINT count, ID3D11Buffer *const *vb, const UINT *strides, const UINT *offsets)
{
    struct bound *b = note_of(c);
    UINT i;
    if (b && strides) for (i = 0; i < count && start + i < 8; i++)
        if (b->strides[start + i] != strides[i]) { b->strides[start + i] = strides[i]; b->dirty = TRUE; }
    o_IASetVertexBuffers(c, start, count, vb, strides, offsets);
}

static void targets(struct bound *b, UINT count, ID3D11RenderTargetView *const *rtv, ID3D11DepthStencilView *dsv)
{
    UINT i;
    if (!b || count > 8) return;
    b->rtvs = count;
    for (i = 0; i < 8; i++) b->rtv[i] = i < count && rtv ? rtv[i] : NULL;
    b->dsv = dsv;
    b->dirty = TRUE;
}

static void WINAPI my_OMSetRenderTargets(ID3D11DeviceContext *c, UINT count, ID3D11RenderTargetView *const *rtv, ID3D11DepthStencilView *dsv)
{
    targets(note_of(c), count, rtv, dsv);
    o_OMSetRenderTargets(c, count, rtv, dsv);
}

static void WINAPI my_OMSetRenderTargetsAndUAV(ID3D11DeviceContext *c, UINT count, ID3D11RenderTargetView *const *rtv, ID3D11DepthStencilView *dsv,
                                               UINT start, UINT uavs, ID3D11UnorderedAccessView *const *uav, const UINT *initial)
{
    /* D3D11_KEEP_RENDER_TARGETS_AND_DEPTH_STENCIL leaves the targets as they are. */
    if (count != 0xffffffff) targets(note_of(c), count, rtv, dsv);
    o_OMSetRenderTargetsAndUAV(c, count, rtv, dsv, start, uavs, uav, initial);
}

static void WINAPI my_OMSetBlendState(ID3D11DeviceContext *c, ID3D11BlendState *s, const FLOAT *factor, UINT mask)
{
    struct bound *b = note_of(c);
    if (b && b->blend != s) { b->blend = s; b->dirty = TRUE; }
    o_OMSetBlendState(c, s, factor, mask);
}

static void WINAPI my_OMSetDepthStencilState(ID3D11DeviceContext *c, ID3D11DepthStencilState *s, UINT ref)
{
    struct bound *b = note_of(c);
    if (b && b->depth != s) { b->depth = s; b->dirty = TRUE; }
    o_OMSetDepthStencilState(c, s, ref);
}

static void WINAPI my_ClearState(ID3D11DeviceContext *c)
{
    struct bound *b = note_of(c);
    if (b)
    {
        b->vs = b->ps = b->layout = b->blend = b->depth = b->dsv = NULL;
        memset(b->rtv, 0, sizeof(b->rtv)); memset(b->strides, 0, sizeof(b->strides));
        b->rtvs = 0; b->dirty = TRUE;
    }
    o_ClearState(c);
}

static void WINAPI my_Draw(ID3D11DeviceContext *c, UINT a, UINT b) { drawn(c); o_Draw(c, a, b); }
static void WINAPI my_DrawIndexed(ID3D11DeviceContext *c, UINT a, UINT b, INT d) { drawn(c); o_DrawIndexed(c, a, b, d); }
static void WINAPI my_DrawInstanced(ID3D11DeviceContext *c, UINT a, UINT b, UINT d, UINT e) { drawn(c); o_DrawInstanced(c, a, b, d, e); }
static void WINAPI my_DrawIndexedInstanced(ID3D11DeviceContext *c, UINT a, UINT b, UINT d, INT e, UINT f) { drawn(c); o_DrawIndexedInstanced(c, a, b, d, e, f); }
static void WINAPI my_DrawInstancedIndirect(ID3D11DeviceContext *c, ID3D11Buffer *a, UINT b) { drawn(c); o_DrawInstancedIndirect(c, a, b); }
static void WINAPI my_DrawIndexedInstancedIndirect(ID3D11DeviceContext *c, ID3D11Buffer *a, UINT b) { drawn(c); o_DrawIndexedInstancedIndirect(c, a, b); }

static BOOL patch(void **vtbl, size_t slot, void *mine, void *was)
{
    DWORD old;
    if (vtbl[slot] == mine) return TRUE;
    if (!VirtualProtect(&vtbl[slot], sizeof(void *), PAGE_READWRITE, &old)) return FALSE;
    *(void **)was = vtbl[slot];
    vtbl[slot] = mine;
    VirtualProtect(&vtbl[slot], sizeof(void *), old, &old);
    return TRUE;
}

/* A device of our own, for the tables its class and its immediate context's class share with the game's. */
static BOOL hook_classes(void)
{
    typedef HRESULT (WINAPI *create_fn)(IDXGIAdapter *, D3D_DRIVER_TYPE, HMODULE, UINT, const D3D_FEATURE_LEVEL *, UINT, UINT,
                                        ID3D11Device **, D3D_FEATURE_LEVEL *, ID3D11DeviceContext **);
    create_fn create = (create_fn)GetProcAddress(GetModuleHandleA("d3d11.dll"), "D3D11CreateDevice");
    D3D_FEATURE_LEVEL want = D3D_FEATURE_LEVEL_11_0, got;
    ID3D11Device *dev = NULL;
    ID3D11DeviceContext *ctx = NULL;
    void **d, **c;
    HRESULT hr;
    BOOL ok = TRUE;
    if (!create) { logline("d3d11.dll has no D3D11CreateDevice"); return FALSE; }
    hr = create(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, &want, 1, D3D11_SDK_VERSION, &dev, &got, &ctx);
    if (FAILED(hr) || !dev || !ctx) { logline("a device of our own could not be made: %08lx", (unsigned long)hr); return FALSE; }
    d = *(void ***)dev; c = *(void ***)ctx;
    ok &= patch(d, SLOT(ID3D11Device, CreateVertexShader), my_CreateVertexShader, &o_CreateVertexShader);
    ok &= patch(d, SLOT(ID3D11Device, CreatePixelShader), my_CreatePixelShader, &o_CreatePixelShader);
    ok &= patch(d, SLOT(ID3D11Device, CreateInputLayout), my_CreateInputLayout, &o_CreateInputLayout);
    ok &= patch(c, SLOT(ID3D11DeviceContext, VSSetShader), my_VSSetShader, &o_VSSetShader);
    ok &= patch(c, SLOT(ID3D11DeviceContext, PSSetShader), my_PSSetShader, &o_PSSetShader);
    ok &= patch(c, SLOT(ID3D11DeviceContext, IASetInputLayout), my_IASetInputLayout, &o_IASetInputLayout);
    ok &= patch(c, SLOT(ID3D11DeviceContext, IASetVertexBuffers), my_IASetVertexBuffers, &o_IASetVertexBuffers);
    ok &= patch(c, SLOT(ID3D11DeviceContext, OMSetRenderTargets), my_OMSetRenderTargets, &o_OMSetRenderTargets);
    ok &= patch(c, SLOT(ID3D11DeviceContext, OMSetRenderTargetsAndUnorderedAccessViews), my_OMSetRenderTargetsAndUAV, &o_OMSetRenderTargetsAndUAV);
    ok &= patch(c, SLOT(ID3D11DeviceContext, OMSetBlendState), my_OMSetBlendState, &o_OMSetBlendState);
    ok &= patch(c, SLOT(ID3D11DeviceContext, OMSetDepthStencilState), my_OMSetDepthStencilState, &o_OMSetDepthStencilState);
    ok &= patch(c, SLOT(ID3D11DeviceContext, ClearState), my_ClearState, &o_ClearState);
    ok &= patch(c, SLOT(ID3D11DeviceContext, Draw), my_Draw, &o_Draw);
    ok &= patch(c, SLOT(ID3D11DeviceContext, DrawIndexed), my_DrawIndexed, &o_DrawIndexed);
    ok &= patch(c, SLOT(ID3D11DeviceContext, DrawInstanced), my_DrawInstanced, &o_DrawInstanced);
    ok &= patch(c, SLOT(ID3D11DeviceContext, DrawIndexedInstanced), my_DrawIndexedInstanced, &o_DrawIndexedInstanced);
    ok &= patch(c, SLOT(ID3D11DeviceContext, DrawInstancedIndirect), my_DrawInstancedIndirect, &o_DrawInstancedIndirect);
    ok &= patch(c, SLOT(ID3D11DeviceContext, DrawIndexedInstancedIndirect), my_DrawIndexedInstancedIndirect, &o_DrawIndexedInstancedIndirect);
    logline("device class %p and context class %p %s", (void *)d, (void *)c, ok ? "patched" : "could not be patched whole");
    ID3D11DeviceContext_Release(ctx);
    ID3D11Device_Release(dev);
    return ok;
}

/* The lines of an earlier session are not written again. */
static void read_plan(const char *path)
{
    FILE *f = fopen(path, "r");
    char line[4096];
    unsigned n = 0;
    if (!f) return;
    while (fgets(line, sizeof(line), f))
    {
        size_t l = strlen(line);
        while (l && (line[l - 1] == '\n' || line[l - 1] == '\r')) line[--l] = 0;
        if (l && remember(fnv(line))) n++;
    }
    fclose(f);
    logline("%u combinations already in the plan", n);
}

static DWORD WINAPI worker(void *unused)
{
    char exe[MAX_PATH], path[MAX_PATH + 64], *name;
    DWORD t, last = 0;
    (void)unused;
    GetModuleFileNameA(NULL, exe, sizeof(exe));
    name = strrchr(exe, '\\'); name = name ? name + 1 : exe;
    CreateDirectoryA("C:\\mgf", NULL);
    CreateDirectoryA("C:\\mgf\\plans", NULL);
    logf_ = fopen("C:\\mgf\\d3d11-plan-recorder.log", "w");
    logline("d3d11-plan-recorder loaded in %s", name);
    snprintf(path, sizeof(path), "C:\\mgf\\plans\\%s.txt", name);
    read_plan(path);
    planf = fopen(path, "a");
    if (!planf) logline("the plan %s could not be opened", path);
    /* The moment d3d11.dll is there: a shader created before the tables are patched is one this never knows. */
    for (t = 0; t < 600000; t++)
    {
        if (GetModuleHandleA("d3d11.dll")) { hook_classes(); break; }
        Sleep(1);
    }
    if (t == 600000) { logline("d3d11.dll was never loaded: nothing to record"); return 0; }
    for (;;)
    {
        Sleep(10000);
        if ((DWORD)written != last)
        {
            last = written;
            logline("%ld combinations written this session; %u shaders and %u layouts known; %ld draws left out for an object made before the patch",
                    (long)written, shaders.used, layouts.used, (long)unknown_draws);
        }
    }
}

/* The two of version.dll's exports Wine implements in version.dll itself, where a forward cannot reach.
 * No game is known to install files with them; they answer that the source could not be read. */
DWORD WINAPI VerInstallFileA(DWORD flags, LPSTR src, LPSTR dst, LPSTR srcdir, LPSTR dstdir, LPSTR curdir, LPSTR tmp, PUINT len)
{
    (void)flags; (void)src; (void)dst; (void)srcdir; (void)dstdir; (void)curdir; (void)tmp; (void)len;
    return 0x00010000; /* VIF_CANNOTREADSRC */
}

DWORD WINAPI VerInstallFileW(DWORD flags, LPWSTR src, LPWSTR dst, LPWSTR srcdir, LPWSTR dstdir, LPWSTR curdir, LPWSTR tmp, PUINT len)
{
    (void)flags; (void)src; (void)dst; (void)srcdir; (void)dstdir; (void)curdir; (void)tmp; (void)len;
    return 0x00010000;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, void *reserved)
{
    (void)reserved;
    if (reason != DLL_PROCESS_ATTACH) return TRUE;
    DisableThreadLibraryCalls(inst);
    InitializeCriticalSection(&lock);
    CloseHandle(CreateThread(NULL, 0, worker, NULL, 0, NULL));
    return TRUE;
}
