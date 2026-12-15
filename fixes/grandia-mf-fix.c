/*
 * 32-bit mf.dll proxy for GRANDIA HD Remaster (grandia.exe).
 *
 * grandia.exe inserts C:\windows\system32\vidreszr.dll as an
 * MF_TOPOLOGY_TRANSFORM_NODE between the H.264 source and its
 * IMFSampleGrabberSinkCallback, which fails topology resolution under
 * Wine/CrossOver with MF_E_NO_MORE_TYPES (0xc00d36b9). Bypassing that
 * transform node lets winegstreamer deliver RGB32 frames directly to
 * the sample grabber; restoring the original IMFMediaSession vtable
 * before Shutdown avoids a teardown crash at end-of-stream.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#define COBJMACROS
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>

static const char MGF_MARKER[] = "mgf grandia mf.dll";
static const char * volatile g_marker_keep = MGF_MARKER;

static HMODULE real_mf = NULL;
static IMFMediaSessionVtbl *orig_sess_vtbl = NULL;
static IMFMediaSessionVtbl hooked_sess_vtbl;
static CRITICAL_SECTION g_lock;
static INIT_ONCE g_init_once = INIT_ONCE_STATIC_INIT;

static BOOL CALLBACK init_once_cb(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once; (void)param; (void)ctx; (void)g_marker_keep;
    InitializeCriticalSection(&g_lock);
    real_mf = LoadLibraryA("C:\\windows\\syswow64\\mf.dll");
    return TRUE;
}

static FARPROC get_real(const char *name) {
    InitOnceExecuteOnce(&g_init_once, init_once_cb, NULL, NULL);
    return real_mf ? GetProcAddress(real_mf, name) : NULL;
}

static HRESULT STDMETHODCALLTYPE my_SetTopology(
    IMFMediaSession *This, DWORD flags, IMFTopology *pTopo)
{
    WORD count = 0;
    IMFTopologyNode *transform_node = NULL;

    if (pTopo && SUCCEEDED(IMFTopology_GetNodeCount(pTopo, &count))) {
        for (WORD i = 0; i < count; i++) {
            IMFTopologyNode *node = NULL;
            if (SUCCEEDED(IMFTopology_GetNode(pTopo, i, &node)) && node) {
                MF_TOPOLOGY_TYPE ntype = 0;
                IMFTopologyNode_GetNodeType(node, &ntype);
                if (ntype == MF_TOPOLOGY_TRANSFORM_NODE && !transform_node) {
                    transform_node = node;
                    IMFTopologyNode_AddRef(transform_node);
                }
                IMFTopologyNode_Release(node);
            }
        }
    }

    if (transform_node) {
        IMFTopologyNode *upstream = NULL, *downstream = NULL;
        DWORD up_idx = 0, down_idx = 0;
        if (SUCCEEDED(IMFTopologyNode_GetInput(transform_node, 0, &upstream, &up_idx)) &&
            SUCCEEDED(IMFTopologyNode_GetOutput(transform_node, 0, &downstream, &down_idx)) &&
            upstream && downstream) {
            IMFTopologyNode_DisconnectOutput(upstream, up_idx);
            IMFTopologyNode_DisconnectOutput(transform_node, 0);
            IMFTopologyNode_ConnectOutput(upstream, up_idx, downstream, down_idx);
            IMFTopology_RemoveNode(pTopo, transform_node);
        }
        if (upstream) IMFTopologyNode_Release(upstream);
        if (downstream) IMFTopologyNode_Release(downstream);
        IMFTopologyNode_Release(transform_node);
    }

    return orig_sess_vtbl->SetTopology(This, flags, pTopo);
}

static HRESULT STDMETHODCALLTYPE my_Shutdown(IMFMediaSession *This) {
    This->lpVtbl = orig_sess_vtbl;
    return orig_sess_vtbl->Shutdown(This);
}

HRESULT WINAPI MFCreateMediaSession(IMFAttributes *pConfig, IMFMediaSession **ppSession) {
    typedef HRESULT (WINAPI *fn_t)(IMFAttributes*, IMFMediaSession**);
    fn_t fn = (fn_t)get_real("MFCreateMediaSession");
    HRESULT hr = fn ? fn(pConfig, ppSession) : E_FAIL;
    if (SUCCEEDED(hr) && ppSession && *ppSession) {
        EnterCriticalSection(&g_lock);
        if ((*ppSession)->lpVtbl != &hooked_sess_vtbl) {
            if (!orig_sess_vtbl) {
                orig_sess_vtbl = (*ppSession)->lpVtbl;
                hooked_sess_vtbl = *orig_sess_vtbl;
                hooked_sess_vtbl.SetTopology = my_SetTopology;
                hooked_sess_vtbl.Shutdown = my_Shutdown;
            }
            (*ppSession)->lpVtbl = &hooked_sess_vtbl;
        }
        LeaveCriticalSection(&g_lock);
    }
    return hr;
}

HRESULT WINAPI MFCreateTopology(IMFTopology **ppTopo) {
    typedef HRESULT (WINAPI *fn_t)(IMFTopology**);
    fn_t fn = (fn_t)get_real("MFCreateTopology");
    return fn ? fn(ppTopo) : E_FAIL;
}

HRESULT WINAPI MFCreateTopologyNode(MF_TOPOLOGY_TYPE NodeType, IMFTopologyNode **ppNode) {
    typedef HRESULT (WINAPI *fn_t)(MF_TOPOLOGY_TYPE, IMFTopologyNode**);
    fn_t fn = (fn_t)get_real("MFCreateTopologyNode");
    return fn ? fn(NodeType, ppNode) : E_FAIL;
}

HRESULT WINAPI MFCreateSampleGrabberSinkActivate(
    IMFMediaType *pIMFMediaType,
    IMFSampleGrabberSinkCallback *pCB,
    IMFActivate **ppIActivate)
{
    typedef HRESULT (WINAPI *fn_t)(IMFMediaType*, IMFSampleGrabberSinkCallback*, IMFActivate**);
    fn_t fn = (fn_t)get_real("MFCreateSampleGrabberSinkActivate");
    return fn ? fn(pIMFMediaType, pCB, ppIActivate) : E_FAIL;
}

HRESULT WINAPI MFCreateAudioRendererActivate(IMFActivate **ppActivate) {
    typedef HRESULT (WINAPI *fn_t)(IMFActivate**);
    fn_t fn = (fn_t)get_real("MFCreateAudioRendererActivate");
    return fn ? fn(ppActivate) : E_FAIL;
}
