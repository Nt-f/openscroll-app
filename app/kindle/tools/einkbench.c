// E-ink panel latency/throughput benchmark via FBInk (Kindle, MTK hwtcon).
// Run with the Kindle UI paused. Prints one line per (waveform, size, mode).
// Build: arm-kindlehf-linux-gnueabihf-gcc -O2 -I<FBInk src> einkbench.c -L<FBInk>/Release -lfbink
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "fbink.h"

static double now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static int fd;
static FBInkState st;
static unsigned char* buf;

// A frame of the moving-bar animation: white, with a black bar at `pos`.
static void frame(int w, int h, int pos, int bar) {
  memset(buf, 0xff, (size_t)w * h);
  for (int y = 0; y < h; y++)
    for (int x = pos; x < pos + bar && x < w; x++) buf[y * w + x] = 0;
}

static void run(const char* name, uint8_t wfm, int w, int h, int n, bool pen) {
  FBInkConfig cfg = {.is_quiet = true, .ignore_alpha = true, .wfm_mode = wfm};
  if (pen) fbink_mtk_toggle_pen_mode(fd, true);
  // Latency: one update, submit -> complete.
  frame(w, h, 0, w / 8);
  fbink_print_raw_data(fd, buf, w, h, (size_t)w * h, 0, 0, &cfg);
  fbink_wait_for_complete(fd, LAST_MARKER);
  double lat = 0;
  for (int i = 0; i < 3; i++) {
    frame(w, h, (i + 1) * w / 8, w / 8);
    double t0 = now_ms();
    fbink_print_raw_data(fd, buf, w, h, (size_t)w * h, 0, 0, &cfg);
    fbink_wait_for_complete(fd, LAST_MARKER);
    lat += now_ms() - t0;
  }
  lat /= 3;
  // Throughput: n frames back to back, then wait for the last.
  double t0 = now_ms(), submit = 0;
  for (int i = 0; i < n; i++) {
    frame(w, h, (i * w / n), w / 8);
    double s = now_ms();
    fbink_print_raw_data(fd, buf, w, h, (size_t)w * h, 0, 0, &cfg);
    submit += now_ms() - s;
  }
  double sub_done = now_ms() - t0;
  fbink_wait_for_complete(fd, LAST_MARKER);
  double total = now_ms() - t0;
  if (pen) fbink_mtk_toggle_pen_mode(fd, false);
  printf("%-6s %4dx%-4d %-4s latency %6.1f ms | %2d frames: submit %6.1f ms (%.1f/frame), all done %6.1f ms -> %5.1f fps\n",
         name, w, h, pen ? "pen" : "", lat, n, sub_done, submit / n, total, n * 1000.0 / total);
  fflush(stdout);
}

int main(void) {
  FBInkConfig cfg = {.is_quiet = true};
  fd = fbink_open();
  if (fd < 0 || fbink_init(fd, &cfg) < 0) return 1;
  fbink_get_state(&cfg, &st);
  int W = (int)st.screen_width, H = (int)st.screen_height;
  buf = malloc((size_t)W * H);
  printf("device %s (%s) %dx%d MTK=%d\n", st.device_name, st.device_codename, W, H, st.is_kindle_mtk);
  struct { const char* n; uint8_t w; } wf[] = {
      {"A2", WFM_A2}, {"DU", WFM_DU}, {"GL16", WFM_GL16}, {"REAGL", WFM_REAGL}, {"GC16", WFM_GC16}};
  int sizes[][2] = {{W, H}, {W, H / 4}, {400, 300}};
  for (size_t s = 0; s < 3; s++)
    for (size_t i = 0; i < sizeof wf / sizeof wf[0]; i++)
      run(wf[i].n, wf[i].w, sizes[s][0], sizes[s][1], 20, false);
  // MTK "fast mode": no automatic upgrade of large DU/GL16/GC16 to REAGL.
  printf("-- auto-REAGL off (MTK fast mode): %d\n", fbink_mtk_toggle_auto_reagl(fd, false));
  for (size_t s = 0; s < 2; s++)
    for (size_t i = 0; i < 3; i++)
      run(wf[i].n, wf[i].w, sizes[s][0], sizes[s][1], 20, false);
  fbink_mtk_toggle_auto_reagl(fd, true);
  // MTK pen mode (low-latency stylus path) with the fast waveforms.
  printf("-- pen mode\n");
  run("A2", WFM_A2, W, H / 4, 20, true);
  run("A2", WFM_A2, 400, 300, 20, true);
  run("DU", WFM_DU, 400, 300, 20, true);
  FBInkConfig c2 = {.is_quiet = true, .is_flashing = true, .wfm_mode = WFM_GC16};
  fbink_refresh(fd, 0, 0, 0, 0, &c2);
  fbink_close(fd);
  return 0;
}
