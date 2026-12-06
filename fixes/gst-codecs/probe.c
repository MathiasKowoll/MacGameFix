/* Runs one GStreamer pipeline in a GStreamer loaded by path, and says which file each named
 * plugin came from and how many buffers reached the sinks named "v" and "a".
 *
 *   probe <library that brings GStreamer in> <pipeline, or "-" for none> [<plugin name>...]
 *
 * GST_PLUGIN_PATH, GST_PLUGIN_SYSTEM_PATH and GST_REGISTRY come from the environment, and
 * MGF_PROBE_WAIT, the seconds to wait for the end (60): a stream with no decoder never ends.
 * check.sh builds it, puts it where NotProton runs Wine from, and runs it: it stands in for
 * Wine there, so that a decoder is seen to load and decode in CrossOver's GStreamer without
 * a game. Nothing links GStreamer: the symbols are looked up once the library is loaded,
 * the way winegstreamer's unix side brings GStreamer into Wine.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <gst/gst.h>

static int video, audio;
static void on_v(GstElement *e, GstBuffer *b, GstPad *p, gpointer u) { video++; }
static void on_a(GstElement *e, GstBuffer *b, GstPad *p, gpointer u) { audio++; }

int main(int argc, char **argv)
{
    if (!dlopen(argv[1], RTLD_NOW | RTLD_GLOBAL)) { printf("dlopen: %s\n", dlerror()); return 2; }
    GError *err = NULL;
    if (!gst_init_check(NULL, NULL, &err)) { printf("gst_init: %s\n", err->message); return 2; }
    printf("gstreamer %s\n", gst_version_string());
    GstRegistry *reg = gst_registry_get();
    for (int i = 3; i < argc; i++) {
        GstPlugin *pl = gst_registry_find_plugin(reg, argv[i]);
        printf("plugin %s: %s %s\n", argv[i], pl ? gst_plugin_get_filename(pl) : "NOT IN THE REGISTRY",
               pl ? gst_plugin_get_version(pl) : "");
    }
    if (!strcmp(argv[2], "-")) return 0;
    GstElement *pipe = gst_parse_launch(argv[2], &err);
    if (!pipe || err) { printf("pipeline: %s\n", err ? err->message : "?"); return 3; }
    GstElement *v = gst_bin_get_by_name(GST_BIN(pipe), "v"), *a = gst_bin_get_by_name(GST_BIN(pipe), "a");
    if (v) g_signal_connect_data(v, "handoff", G_CALLBACK(on_v), NULL, NULL, 0);
    if (a) g_signal_connect_data(a, "handoff", G_CALLBACK(on_a), NULL, NULL, 0);
    gst_element_set_state(pipe, GST_STATE_PLAYING);
    GstBus *bus = gst_element_get_bus(pipe);
    int wait = getenv("MGF_PROBE_WAIT") ? atoi(getenv("MGF_PROBE_WAIT")) : 60;
    GstClockTime until = gst_util_get_timestamp() + wait * GST_SECOND;
    GstMessage *m;
    for (;;) {   /* decodebin says which decoder it lacks in an element message, and goes on */
        GstClockTime now = gst_util_get_timestamp();
        m = gst_bus_timed_pop_filtered(bus, now < until ? until - now : 0,
                                       GST_MESSAGE_EOS | GST_MESSAGE_ERROR | GST_MESSAGE_ELEMENT);
        if (!m || GST_MESSAGE_TYPE(m) != GST_MESSAGE_ELEMENT) break;
        const GstStructure *st = gst_message_get_structure(m);
        if (st && gst_structure_has_name(st, "missing-plugin"))
            printf("no decoder for: %s\n", gst_structure_get_string(st, "name"));
    }
    int rc = 0;
    if (!m) { printf("no end after %d s\n", wait); rc = 4; }
    else if (GST_MESSAGE_TYPE(m) == GST_MESSAGE_ERROR) {
        gchar *dbg = NULL; gst_message_parse_error(m, &err, &dbg);
        printf("ERROR: %s (%s)\n", err->message, dbg ? dbg : ""); rc = 5;
    } else printf("end of stream\n");
    if (v) { GstPad *p = gst_element_get_static_pad(v, "sink"); GstCaps *c = gst_pad_get_current_caps(p);
             gchar *s = c ? gst_caps_to_string(c) : NULL; printf("video caps: %s\n", s ? s : "none"); }
    if (a) { GstPad *p = gst_element_get_static_pad(a, "sink"); GstCaps *c = gst_pad_get_current_caps(p);
             gchar *s = c ? gst_caps_to_string(c) : NULL; printf("audio caps: %s\n", s ? s : "none"); }
    printf("buffers: video %d, audio %d\n", video, audio);
    gst_element_set_state(pipe, GST_STATE_NULL);
    return rc;
}
