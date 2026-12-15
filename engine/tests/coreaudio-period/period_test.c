/*
 * Host test of winecoreaudio's period arithmetic (patch 0045), run by run.sh.
 *
 * A device has a nominal rate, a buffer frame size and a range for it, all in frames at
 * its own rate. Each stream is made as mmdevapi makes a shared one: its period is the
 * device's period (get_periods: the buffer frame size at the device's rate, 10 ms at
 * least), and winecoreaudio's unix_create_stream turns it into the stream's frames and the
 * device's new buffer frame size. The old arithmetic, as CrossOver Preview 20261006 to
 * 20261211 have it, is run beside the new one: it must still fail where the new one passes,
 * so that the test can tell the two apart.
 *
 * Checked for every device and every sequence of streams:
 *   - the device's buffer frame size does not change after the first stream;
 *   - every stream is given the same period by mmdevapi;
 *   - two streams' periods differ by less than one frame of the faster rate;
 *   - each stream's frames over its period are its rate, within one frame a second.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <stdio.h>
#include <stdlib.h>

typedef long long LONGLONG;
typedef LONGLONG REFERENCE_TIME;
typedef unsigned int UINT32;
#define max(a, b) ((a) > (b) ? (a) : (b))
#define min(a, b) ((a) < (b) ? (a) : (b))

#include "muldiv.h"
#include "period.h"

struct device { const char *name; unsigned int rate, frames, min_frames, max_frames; };
struct stream { UINT32 frames; REFERENCE_TIME period, asked; unsigned int rate; };

/* mmdevapi's get_periods, then adjust_timing for a shared stream (force_def_period). */
static REFERENCE_TIME default_period(const struct device *dev)
{
    REFERENCE_TIME period = muldiv(dev->frames, 10000000, dev->rate);
    return max(period, 100000);
}

/* unix_create_stream as CrossOver 20261211 has it. */
static void create_old(struct device *dev, struct stream *s)
{
    s->frames = muldiv(s->asked, s->rate, 10000000);
    s->frames = max(dev->min_frames, min(s->frames, dev->max_frames));
    s->period = muldiv(s->frames, 10000000, s->rate);
    dev->frames = s->frames;
}

/* unix_create_stream with 0045. */
static void create_new(struct device *dev, struct stream *s)
{
    dev->frames = period_at_device_rate(s->asked, s->rate, dev->rate, dev->min_frames,
                                        dev->max_frames, &s->frames, &s->period);
}

static int failures, checks, old_run;

static void check(int ok, const char *what, const char *dev, int n, const char *detail)
{
    checks++;
    if (ok) return;
    failures++;
    printf("%s %s: %s, stream %d: %s\n", old_run ? "  old, as expected, fails" : "FAIL", dev, what, n, detail);
}

/* Makes the streams in turn on a fresh copy of the device; returns how many checks failed. */
static int run(struct device start, const unsigned int *rates, int count, int new_code, int quiet)
{
    struct stream s[8];
    struct device dev = start;
    unsigned int size_after_first = 0;
    int before = failures, i, j;
    char detail[160];

    for (i = 0; i < count; i++)
    {
        s[i].rate = rates[i];
        s[i].asked = default_period(&dev);
        if (new_code) create_new(&dev, &s[i]); else create_old(&dev, &s[i]);
        if (!quiet)
            printf("  %s %-16s stream %d at %5u Hz: asked %6lld, %4u frames, period %6lld; device %4u frames\n",
                   new_code ? "new" : "old", start.name, i, s[i].rate, s[i].asked, s[i].frames,
                   s[i].period, dev.frames);
        if (i == 0) size_after_first = dev.frames;
    }
    for (i = 0; i < count; i++)
    {
        double per_second = s[i].frames * 1e7 / s[i].period;

        snprintf(detail, sizeof(detail), "device %u frames, first stream left %u", dev.frames, size_after_first);
        check(dev.frames == size_after_first, "the device's buffer size stays", start.name, i, detail);
        snprintf(detail, sizeof(detail), "asked %lld, stream 0 asked %lld", s[i].asked, s[0].asked);
        check(s[i].asked == s[0].asked, "every stream is given one period", start.name, i, detail);
        snprintf(detail, sizeof(detail), "%.2f frames a second at %u Hz", per_second, s[i].rate);
        check(per_second > s[i].rate - 1 && per_second < s[i].rate + 1, "frames a second are the rate",
              start.name, i, detail);
        for (j = 0; j < i; j++)
        {
            unsigned int faster = max(s[i].rate, s[j].rate);
            LONGLONG gap = llabs(s[i].period - s[j].period);

            snprintf(detail, sizeof(detail), "periods %lld and %lld (stream %d)", s[i].period, s[j].period, j);
            check(gap * faster < 10000000, "two streams' periods differ by less than a frame",
                  start.name, i, detail);
        }
    }
    return failures - before;
}

int main(void)
{
    static const struct device devices[] =
    {
        { "44.1 kHz, 512", 44100, 512, 14, 4096 },
        { "48 kHz, 512", 48000, 512, 14, 4096 },
        { "96 kHz, 512", 96000, 512, 14, 4096 },
        { "88.2 kHz, 512", 88200, 512, 14, 4096 },
        { "88.2 kHz, 1024", 88200, 1024, 14, 4096 },
        { "96 kHz, 1024", 96000, 1024, 14, 4096 },
        { "176.4 kHz, 512", 176400, 512, 14, 4096 },
        { "192 kHz, 512", 192000, 512, 14, 4096 },
        { "192 kHz, 2048", 192000, 2048, 14, 4096 },
        { "44.1 kHz, 256", 44100, 256, 14, 4096 },
        { "22.05 kHz, 512", 22050, 512, 14, 4096 },
        { "44.1 kHz, min 512", 44100, 512, 512, 4096 },
        { "48 kHz, max 256", 48000, 256, 14, 256 },
    };
    static const unsigned int seq_48[] = { 48000, 48000, 48000, 48000 };
    static const unsigned int seq_mixed[] = { 48000, 44100, 48000, 96000, 44100 };
    static const unsigned int seq_441[] = { 44100, 44100, 48000 };
    static const struct { const unsigned int *rates; int count; } seqs[] =
    {
        { seq_48, 4 }, { seq_mixed, 5 }, { seq_441, 3 },
    };
    int d, q, old_failed;

    for (d = 0; d < (int)(sizeof(devices) / sizeof(devices[0])); d++)
        for (q = 0; q < (int)(sizeof(seqs) / sizeof(seqs[0])); q++)
            run(devices[d], seqs[q].rates, seqs[q].count, 1, q != 0);

    /* The old arithmetic on Horizon Forbidden West's case: two 48 kHz streams on a 44.1 kHz
     * device. It has to fail, or this test could not see the bug. Its failures are not
     * counted against the new code. */
    {
        int before = failures, checks_before = checks;
        old_run = 1;
        old_failed = run(devices[0], seq_48, 2, 0, 0);
        old_run = 0;
        failures = before;
        checks = checks_before;
    }
    if (!old_failed)
    {
        printf("FAIL the old arithmetic passed on a 44.1 kHz device: the test cannot see the bug\n");
        failures++;
    }
    else printf("  the old arithmetic fails on a 44.1 kHz device, as it should (%d checks)\n", old_failed);

    printf("%d checks, %d failed\n", checks + 1, failures);
    return failures ? 1 : 0;
}
