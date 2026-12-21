// OpenScroll Kindle embedder.
//
// A minimal Flutter embedder for e-ink Linux devices (Kindle Paperwhite 6 and
// friends). Flutter renders with its CPU (software) backend; each finished
// frame is diffed against what is on screen and only the changed rectangle is
// pushed to the display, so the e-ink controller can do a partial refresh.
//
// Two display/input backends:
//   x11  The Kindle framework runs an X server and refreshes the panel for its
//        X clients, so the app is just a window. libX11 is dlopen()ed, so the
//        binary builds without a Kindle SDK sysroot. Also the desktop preview.
//   fb   With the framework stopped: frames go straight to the e-ink panel
//        through FBInk (libfbink.so, dlopen()ed), with our own waveform
//        choice, and touch is read from evdev.
// In both, FBInk (when present) also does the full flashing refreshes that
// clear ghosting, requested by the app over the `openscroll/eink` channel.
//
// E-ink pacing: the engine's vsync is driven from here and capped at a few
// frames per second (more while the app reports typing or dragging), since
// the panel cannot show more and every extra frame costs CPU and a refresh.
//
// Bundle layout (paths relative to the executable):
//   lib/libflutter_engine.so   engine (release for AOT, debug for JIT)
//   lib/libapp.so              AOT snapshot (release only)
//   lib/libpdfium.so           PDFium, loaded by pdfium_dart via FFI
//   lib/libfbink.so.1          FBInk (optional on x11; needed for fb)
//   data/flutter_assets/       `flutter build bundle` output
//   data/icudtl.dat            ICU data
//
// Environment:
//   OPENSCROLL_BACKEND x11 (default) or fb
//   OPENSCROLL_EINK    1 on e-ink: frame cap, and tells the app (it reads it too)
//   OPENSCROLL_FPS     frame cap, default 8 on e-ink (16 while fast), else none
//   OPENSCROLL_SCALE   device pixel ratio (default 1.0; ~2.0 on a PW6)
//   OPENSCROLL_INPUT   "touch" (default) or "mouse"
//   OPENSCROLL_TOUCH   fb: override touch mapping, e.g. "swap,mirrorx" or "none"
//   OPENSCROLL_FLASH_EVERY  fb: full flash after this many large updates (16)
//   OPENSCROLL_TITLE   X window title (Kindle WM uses it for placement)
//   OPENSCROLL_SIZE    WxH initial window size on desktops (default 632x840)
//   OPENSCROLL_GRAY    1 to force grayscale conversion (preview e-ink on a PC)
//   OPENSCROLL_GRAY8   render in 8-bit gray (default on e-ink; 0 to disable)
//   OPENSCROLL_SMOOTH  fb: 1 enables smooth motion (dithered A2 while dragging)
//   OPENSCROLL_MOTION_FPS  frame cap during smooth motion (default 30)
//   OPENSCROLL_SCRIPT  scripted input for smoke tests (see script_step)
//   OPENSCROLL_DEBUG_INPUT  log pointer down/up events

#define _GNU_SOURCE
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <linux/input.h>
#include <sys/eventfd.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include "fbink.h"  // types only; the library is dlopen()ed
#include "flutter_embedder.h"

// ---------------------------------------------------------------------------
// Logging

static void logf_(const char* fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  fputs("[openscroll] ", stderr);
  vfprintf(stderr, fmt, ap);
  fputc('\n', stderr);
  va_end(ap);
}

// ---------------------------------------------------------------------------
// Global state

static FlutterEngine g_engine;
static pthread_t g_main_thread;
static int g_wake_fd = -1;
static volatile sig_atomic_t g_quit;

// Device sleep (sent by the launcher on powerd's events): SIGUSR1 before the
// Kindle shows its sleep screen, SIGUSR2 once it is back. Asleep, nothing is
// drawn and touch is released; awake, everything is redrawn with a flash.
static volatile sig_atomic_t g_sig_sleep, g_sig_wake;
static bool g_display_off;

static const char* g_bundle;  // directory holding the executable
static double g_scale = 1.0;
static bool g_touch = true;
static bool g_force_gray;

// Latest frame from the raster thread (BGRA, premultiplied, tightly packed).
static pthread_mutex_t g_frame_lock = PTHREAD_MUTEX_INITIALIZER;
static uint8_t* g_frame;
static size_t g_frame_w, g_frame_h;
static bool g_frame_dirty;

// Counters, logged at exit: how much the e-ink path actually does.
static unsigned long g_stat_frames, g_stat_pushes;
static unsigned long long g_stat_pixels, g_stat_flush_ns, g_stat_present_ns;
static unsigned long long g_stat_render_ns, g_stat_render_max, g_stat_renders;
static unsigned long g_stat_a2;  // frames sent as dithered A2 (smooth motion)

// What is currently on screen, for dirty-rect diffing.
static uint8_t* g_shown;
static size_t g_shown_w, g_shown_h;

// Bytes per pixel of g_frame / g_shown: 4 (BGRA, the plain software
// renderer) or 1 (8-bit gray, rendered so by the Gray8 compositor on e-ink).
static size_t g_frame_bpp = 4, g_shown_bpp = 4;

// ---------------------------------------------------------------------------
// Platform task runner: a min-heap of engine tasks serviced by the main loop.

typedef struct {
  uint64_t target;
  FlutterTask task;
  intptr_t vsync_baton;  // non-zero: a paced vsync reply, not an engine task
} pending_task;

// Frame pacing (see vsync_cb).
static uint64_t g_frame_interval;       // ns; 0 = uncapped
static uint64_t g_fast_frame_interval;  // ns, while the app reports fast mode
static volatile bool g_fast_mode;
static uint64_t g_last_vsync;

// Smooth motion (fb backend): while a finger is down (or the app reports fast
// mode) frames are dithered to black and white and sent as A2 updates without
// waiting. The panel pipelines them: each lands ~145 ms after submission, but
// a new one can start every ~20 ms, so motion runs at the frame rate we can
// render. When motion settles, the touched area is redrawn in gray (GL16).
static volatile bool g_motion;           // set by the main thread
static uint64_t g_motion_interval;       // ns frame cap while in motion
static bool g_smooth;                    // OPENSCROLL_SMOOTH=1 enables

// Render timing: vsync handed to the engine -> frame presented to us.
static volatile uint64_t g_vsync_sent;

static pthread_mutex_t g_task_lock = PTHREAD_MUTEX_INITIALIZER;
static pending_task* g_tasks;
static size_t g_task_count, g_task_cap;

static void wake_main(void) {
  uint64_t one = 1;
  ssize_t r = write(g_wake_fd, &one, sizeof one);
  (void)r;
}

static void heap_push(pending_task t) {
  if (g_task_count == g_task_cap) {
    g_task_cap = g_task_cap ? g_task_cap * 2 : 64;
    g_tasks = realloc(g_tasks, g_task_cap * sizeof *g_tasks);
  }
  size_t i = g_task_count++;
  while (i > 0) {
    size_t p = (i - 1) / 2;
    if (g_tasks[p].target <= t.target) break;
    g_tasks[i] = g_tasks[p];
    i = p;
  }
  g_tasks[i] = t;
}

static pending_task heap_pop(void) {
  pending_task top = g_tasks[0];
  pending_task last = g_tasks[--g_task_count];
  size_t i = 0;
  for (;;) {
    size_t l = 2 * i + 1, r = l + 1, m = i;
    uint64_t mt = last.target;
    if (l < g_task_count && g_tasks[l].target < mt) m = l, mt = g_tasks[l].target;
    if (r < g_task_count && g_tasks[r].target < mt) m = r;
    if (m == i) break;
    g_tasks[i] = g_tasks[m];
    i = m;
  }
  if (g_task_count) g_tasks[i] = last;
  return top;
}

static bool runs_on_main(void* ud) {
  (void)ud;
  return pthread_equal(pthread_self(), g_main_thread);
}

static void post_task(FlutterTask task, uint64_t target, void* ud) {
  (void)ud;
  pthread_mutex_lock(&g_task_lock);
  heap_push((pending_task){.target = target, .task = task});
  pthread_mutex_unlock(&g_task_lock);
  wake_main();
}

static uint64_t current_interval(void) {
  if (g_motion && g_motion_interval) return g_motion_interval;
  return g_fast_mode ? g_fast_frame_interval : g_frame_interval;
}

// The engine asks for a vsync whenever it wants to draw. Answering on a
// schedule caps the frame rate: the reply is queued for no earlier than one
// interval after the previous frame, and the main loop sends it when due.
static void vsync_cb(void* ud, intptr_t baton) {
  (void)ud;
  uint64_t now = FlutterEngineGetCurrentTime();
  uint64_t interval = current_interval();
  pthread_mutex_lock(&g_task_lock);
  uint64_t due = g_last_vsync + interval;
  if (due < now) due = now;
  g_last_vsync = due;
  heap_push((pending_task){.target = due, .vsync_baton = baton});
  pthread_mutex_unlock(&g_task_lock);
  wake_main();
}

// Runs every task that is due; returns the poll timeout (ms) until the next.
static int run_due_tasks(void) {
  for (;;) {
    uint64_t now = FlutterEngineGetCurrentTime();
    pthread_mutex_lock(&g_task_lock);
    if (g_task_count == 0) {
      pthread_mutex_unlock(&g_task_lock);
      return -1;
    }
    if (g_tasks[0].target > now) {
      uint64_t ms = (g_tasks[0].target - now + 999999) / 1000000;
      pthread_mutex_unlock(&g_task_lock);
      return ms > INT_MAX ? INT_MAX : (int)ms;
    }
    pending_task t = heap_pop();
    pthread_mutex_unlock(&g_task_lock);
    if (!g_engine) continue;
    if (t.vsync_baton) {
      uint64_t interval = current_interval();
      g_vsync_sent = now;
      FlutterEngineOnVsync(g_engine, t.vsync_baton, now,
                           now + (interval ? interval : 16666667));
    } else {
      FlutterEngineRunTask(g_engine, &t.task);
    }
  }
}

// ---------------------------------------------------------------------------
// Backend interface

typedef struct {
  // Opens the display; returns false on failure. Sets *w, *h to its size.
  bool (*open)(size_t* w, size_t* h);
  // File descriptor to poll for input, or -1.
  int (*fd)(void);
  // Handles all pending input; may call send_metrics / pointer helpers.
  void (*pump)(void);
  // Pushes the given BGRA rectangle of `frame` (stride w*4) to the screen.
  void (*present)(const uint8_t* frame, size_t w, size_t h, size_t x0,
                  size_t y0, size_t x1, size_t y1);
} backend;

static void send_metrics(size_t w, size_t h) {
  FlutterWindowMetricsEvent ev = {
      .struct_size = sizeof ev,
      .width = w,
      .height = h,
      .pixel_ratio = g_scale,
  };
  FlutterEngineSendWindowMetricsEvent(g_engine, &ev);
}

// Pointer state per Flutter device id: one for the mouse/X pointer (0), one
// per touchscreen contact (its multitouch slot), so pinches work.
#define MAX_POINTERS 10
static bool g_added[MAX_POINTERS], g_down[MAX_POINTERS];
static double g_last_x[MAX_POINTERS], g_last_y[MAX_POINTERS];

static bool g_debug_input;
static bool g_x_pointer_off;  // x11 with evdev touch: ignore X's pointer

static void send_pointer(int dev, FlutterPointerPhase phase, double x,
                         double y, int64_t buttons) {
  if (g_debug_input && phase != kMove && phase != kHover)
    logf_("pointer %d %s %.0f,%.0f", dev,
          phase == kDown ? "down" : phase == kUp ? "up"
          : phase == kAdd ? "add" : phase == kRemove ? "remove" : "?", x, y);
  FlutterPointerEvent ev = {
      .struct_size = sizeof ev,
      .phase = phase,
      .timestamp = FlutterEngineGetCurrentTime() / 1000,
      .x = x,
      .y = y,
      .device = dev,
      .device_kind = g_touch ? kFlutterPointerDeviceKindTouch
                             : kFlutterPointerDeviceKindMouse,
      .buttons = g_touch ? 0 : buttons,
  };
  FlutterEngineSendPointerEvent(g_engine, &ev, 1);
}

static void dev_down(int dev, double x, double y) {
  if (!g_added[dev]) {
    send_pointer(dev, kAdd, x, y, 0);
    g_added[dev] = true;
  }
  send_pointer(dev, kDown, x, y, kFlutterPointerButtonMousePrimary);
  g_down[dev] = true;
  g_last_x[dev] = x, g_last_y[dev] = y;
}

static void dev_move(int dev, double x, double y) {
  if (g_down[dev]) {
    if (x == g_last_x[dev] && y == g_last_y[dev]) return;
    send_pointer(dev, kMove, x, y, kFlutterPointerButtonMousePrimary);
  } else if (!g_touch) {
    if (!g_added[dev]) {
      send_pointer(dev, kAdd, x, y, 0);
      g_added[dev] = true;
    }
    send_pointer(dev, kHover, x, y, 0);
  }
  g_last_x[dev] = x, g_last_y[dev] = y;
}

static void dev_up(int dev, double x, double y) {
  if (!g_down[dev]) return;
  // A quick swipe can arrive as down ... up with no move in between. Flutter
  // only rejects a tap when a *move* leaves the slop, so always deliver the
  // final position as a move first; otherwise the swipe counts as a tap.
  dev_move(dev, x, y);
  send_pointer(dev, kUp, x, y, 0);
  g_down[dev] = false;
  if (g_touch) {
    // Touch pointers exist only while in contact, as on Android.
    send_pointer(dev, kRemove, x, y, 0);
    g_added[dev] = false;
  }
}

static void pointer_down(double x, double y) { dev_down(0, x, y); }
static void pointer_move(double x, double y) { dev_move(0, x, y); }
static void pointer_up(double x, double y) { dev_up(0, x, y); }

static void pointer_scroll(double x, double y, double dy) {
  if (!g_added[0]) {
    send_pointer(0, kAdd, x, y, 0);
    g_added[0] = true;
  }
  FlutterPointerEvent ev = {
      .struct_size = sizeof ev,
      .phase = g_down[0] ? kMove : kHover,
      .timestamp = FlutterEngineGetCurrentTime() / 1000,
      .x = x,
      .y = y,
      .signal_kind = kFlutterPointerSignalKindScroll,
      .scroll_delta_y = dy,
      .device_kind = kFlutterPointerDeviceKindMouse,
  };
  FlutterEngineSendPointerEvent(g_engine, &ev, 1);
}

// ---------------------------------------------------------------------------
// X11 backend (libX11 loaded at runtime)

static struct {
  Display* (*OpenDisplay)(const char*);
  Window (*CreateSimpleWindow)(Display*, Window, int, int, unsigned, unsigned,
                               unsigned, unsigned long, unsigned long);
  int (*SelectInput)(Display*, Window, long);
  int (*MapWindow)(Display*, Window);
  int (*StoreName)(Display*, Window, const char*);
  int (*Pending)(Display*);
  int (*NextEvent)(Display*, XEvent*);
  int (*Flush)(Display*);
  XImage* (*CreateImage)(Display*, Visual*, unsigned, int, int, char*,
                         unsigned, unsigned, int, int);
  int (*PutImage)(Display*, Drawable, GC, XImage*, int, int, int, int,
                  unsigned, unsigned);
  int (*Free)(void*);
  Atom (*InternAtom)(Display*, const char*, Bool);
  Status (*SetWMProtocols)(Display*, Window, Atom*, int);
  int (*LookupString)(XKeyEvent*, char*, int, KeySym*, XComposeStatus*);
} X;

static Display* x_dpy;
static Window x_win;
static GC x_gc;
static Visual* x_visual;
static int x_depth;
static Atom x_wm_delete;
static size_t x_w, x_h;
static uint8_t* x_conv;  // conversion buffer for non-32bpp visuals
static size_t x_conv_cap;

static bool x_load(void) {
  void* lib = dlopen("libX11.so.6", RTLD_NOW | RTLD_GLOBAL);
  if (!lib) {
    logf_("dlopen libX11: %s", dlerror());
    return false;
  }
#define L(name)                                         \
  do {                                                  \
    *(void**)&X.name = dlsym(lib, "X" #name);           \
    if (!X.name) {                                      \
      logf_("libX11 is missing X%s", #name);            \
      return false;                                     \
    }                                                   \
  } while (0)
  L(OpenDisplay);
  L(CreateSimpleWindow);
  L(SelectInput);
  L(MapWindow);
  L(StoreName);
  L(Pending);
  L(NextEvent);
  L(Flush);
  L(CreateImage);
  L(PutImage);
  L(Free);
  L(InternAtom);
  L(SetWMProtocols);
  L(LookupString);
#undef L
  return true;
}

static bool x_open(size_t* w, size_t* h) {
  if (!x_load()) return false;
  x_dpy = X.OpenDisplay(NULL);
  if (!x_dpy) {
    logf_("cannot open X display (is DISPLAY set?)");
    return false;
  }
  int screen = DefaultScreen(x_dpy);
  Window root = RootWindow(x_dpy, screen);
  x_visual = DefaultVisual(x_dpy, screen);
  x_depth = DefaultDepth(x_dpy, screen);
  x_gc = DefaultGC(x_dpy, screen);

  size_t dw = DisplayWidth(x_dpy, screen), dh = DisplayHeight(x_dpy, screen);
  const char* size = getenv("OPENSCROLL_SIZE");
  unsigned sw = 0, sh = 0;
  if (size && sscanf(size, "%ux%u", &sw, &sh) == 2 && sw && sh) {
    x_w = sw, x_h = sh;
  } else if (dw <= 1680 && dh <= 1680) {
    x_w = dw, x_h = dh;  // e-reader: take the whole screen
  } else {
    x_w = 632, x_h = 840;  // desktop preview, roughly PW6 aspect
  }
  logf_("X display %zux%zu depth %d, window %zux%zu", dw, dh, x_depth, x_w,
        x_h);

  x_win = X.CreateSimpleWindow(x_dpy, root, 0, 0, x_w, x_h, 0,
                               BlackPixel(x_dpy, screen),
                               WhitePixel(x_dpy, screen));
  const char* title = getenv("OPENSCROLL_TITLE");
  // The Kindle window manager places windows by title:
  // L:<layer>_N:<name>_PC:<persistent chrome>_ID:<id>.
  X.StoreName(x_dpy, x_win,
              title ? title : "L:A_N:application_PC:N_ID:org.openscroll");
  X.SelectInput(x_dpy, x_win,
                ExposureMask | StructureNotifyMask | ButtonPressMask |
                    ButtonReleaseMask | PointerMotionMask | KeyPressMask);
  x_wm_delete = X.InternAtom(x_dpy, "WM_DELETE_WINDOW", False);
  X.SetWMProtocols(x_dpy, x_win, &x_wm_delete, 1);
  X.MapWindow(x_dpy, x_win);
  X.Flush(x_dpy);
  *w = x_w, *h = x_h;
  return true;
}

static int x_fd(void) { return ConnectionNumber(x_dpy); }

static void x_force_redraw(void) {
  // Forget what is shown so the next present pushes the whole frame.
  pthread_mutex_lock(&g_frame_lock);
  free(g_shown);
  g_shown = NULL;
  g_shown_w = g_shown_h = 0;
  g_frame_dirty = g_frame != NULL;
  pthread_mutex_unlock(&g_frame_lock);
  wake_main();
}

static void x_pump(void) {
  while (X.Pending(x_dpy)) {
    XEvent e;
    X.NextEvent(x_dpy, &e);
    switch (e.type) {
      case ConfigureNotify:
        if ((size_t)e.xconfigure.width != x_w ||
            (size_t)e.xconfigure.height != x_h) {
          x_w = e.xconfigure.width, x_h = e.xconfigure.height;
          send_metrics(x_w, x_h);
        }
        break;
      case Expose:
        if (e.xexpose.count == 0) x_force_redraw();
        break;
      case ButtonPress:
        if (g_x_pointer_off) break;
        if (e.xbutton.button == Button1) {
          pointer_down(e.xbutton.x, e.xbutton.y);
        } else if (e.xbutton.button == Button4 || e.xbutton.button == Button5) {
          pointer_scroll(e.xbutton.x, e.xbutton.y,
                         e.xbutton.button == Button4 ? -60 : 60);
        }
        break;
      case ButtonRelease:
        if (g_x_pointer_off) break;
        if (e.xbutton.button == Button1) pointer_up(e.xbutton.x, e.xbutton.y);
        break;
      case MotionNotify:
        if (g_x_pointer_off) break;
        pointer_move(e.xmotion.x, e.xmotion.y);
        break;
      case KeyPress: {
        char buf[8];
        KeySym sym;
        X.LookupString(&e.xkey, buf, sizeof buf, &sym, NULL);
        if (sym == XK_Escape || (sym == XK_q && (e.xkey.state & ControlMask)))
          g_quit = 1;
        break;
      }
      case ClientMessage:
        if ((Atom)e.xclient.data.l[0] == x_wm_delete) g_quit = 1;
        break;
    }
  }
}

static inline uint8_t luma(const uint8_t* bgra) {
  return (uint8_t)((bgra[2] * 77 + bgra[1] * 150 + bgra[0] * 29) >> 8);
}

static void x_present(const uint8_t* frame, size_t w, size_t h, size_t x0,
                      size_t y0, size_t x1, size_t y1) {
  (void)h;
  size_t rw = x1 - x0, rh = y1 - y0;
  XImage* img;
  if (g_shown_bpp == 1 && x_depth == 8) {
    // Gray frame on an 8-bit gray visual (the Kindle): no conversion at all.
    img = X.CreateImage(x_dpy, x_visual, 8, ZPixmap, 0,
                        (char*)frame + y0 * w + x0, rw, rh, 8, w);
  } else if (g_shown_bpp == 1 && x_depth >= 24) {
    // Gray frame on a desktop: spread to BGRA.
    size_t need = rw * rh * 4;
    if (need > x_conv_cap) x_conv = realloc(x_conv, x_conv_cap = need);
    for (size_t y = 0; y < rh; y++) {
      const uint8_t* s = frame + (y0 + y) * w + x0;
      uint32_t* d = (uint32_t*)(x_conv + y * rw * 4);
      for (size_t x = 0; x < rw; x++) d[x] = 0xff000000u | s[x] * 0x010101u;
    }
    img = X.CreateImage(x_dpy, x_visual, x_depth, ZPixmap, 0, (char*)x_conv,
                        rw, rh, 32, rw * 4);
  } else if (g_shown_bpp == 1) {
    static bool warned;
    if (!warned) logf_("gray frames need an 8 or 24/32-bit X visual (have %d)", x_depth), warned = true;
    return;
  } else if (x_depth >= 24 && !g_force_gray) {
    // 24/32-bit TrueColor: BGRA in memory is exactly X's ZPixmap layout.
    img = X.CreateImage(x_dpy, x_visual, x_depth, ZPixmap, 0,
                        (char*)frame + (y0 * w + x0) * 4, rw, rh, 32, w * 4);
  } else if (x_depth >= 24) {
    // Desktop preview of the e-ink look: gray, still 32bpp.
    size_t need = rw * rh * 4;
    if (need > x_conv_cap) x_conv = realloc(x_conv, x_conv_cap = need);
    for (size_t y = 0; y < rh; y++) {
      const uint8_t* s = frame + ((y0 + y) * w + x0) * 4;
      uint8_t* d = x_conv + y * rw * 4;
      for (size_t x = 0; x < rw; x++, s += 4, d += 4) {
        uint8_t g = luma(s);
        d[0] = d[1] = d[2] = g;
        d[3] = 0xff;
      }
    }
    img = X.CreateImage(x_dpy, x_visual, x_depth, ZPixmap, 0, (char*)x_conv,
                        rw, rh, 32, rw * 4);
  } else if (x_depth == 8 || x_depth == 4) {
    // E-ink panels expose an 8-bit (or 4-bit) grayscale visual.
    size_t stride = x_depth == 8 ? rw : (rw + 1) / 2;
    size_t need = stride * rh;
    if (need > x_conv_cap) x_conv = realloc(x_conv, x_conv_cap = need);
    for (size_t y = 0; y < rh; y++) {
      const uint8_t* s = frame + ((y0 + y) * w + x0) * 4;
      uint8_t* d = x_conv + y * stride;
      if (x_depth == 8) {
        for (size_t x = 0; x < rw; x++, s += 4) d[x] = luma(s);
      } else {
        for (size_t x = 0; x < rw; x++, s += 4) {
          uint8_t g = luma(s) >> 4;
          if (x & 1) d[x / 2] = (d[x / 2] & 0xf0) | g;  // LSBFirst nibbles
          else d[x / 2] = (d[x / 2] & 0x0f) | (uint8_t)(g << 4);
        }
      }
    }
    img = X.CreateImage(x_dpy, x_visual, x_depth, ZPixmap, 0, (char*)x_conv,
                        rw, rh, 8, stride);
  } else {
    static bool warned;
    if (!warned) logf_("unsupported X depth %d", x_depth), warned = true;
    return;
  }
  if (!img) return;
  X.PutImage(x_dpy, x_win, x_gc, img, 0, 0, x0, y0, rw, rh);
  img->data = NULL;  // not ours to free
  X.Free(img);
  X.Flush(x_dpy);
}

static const backend x11_backend = {x_open, x_fd, x_pump, x_present};

// ---------------------------------------------------------------------------
// FBInk (libfbink.so, dlopen()ed): e-ink refresh control.

static struct {
  int (*open)(void);
  int (*init)(int, const FBInkConfig*);
  void (*get_state)(const FBInkConfig*, FBInkState*);
  int (*print_raw_data)(int, const unsigned char*, const int, const int,
                        const size_t, short int, short int, const FBInkConfig*);
  int (*refresh)(int, uint32_t, uint32_t, uint32_t, uint32_t,
                 const FBInkConfig*);
  int (*wait_for_complete)(int, uint32_t);
  int (*mtk_toggle_auto_reagl)(int, bool);  // optional (MTK only)
} FB;

static int fb_fd = -1;
static FBInkState fb_state;
static bool g_want_flash;     // app asked for a full flashing refresh
static bool g_want_cleanup;   // fast mode ended: redo the screen in quality
static unsigned g_big_updates;
static unsigned g_flash_every = 16;
static uint64_t g_flash_asked_at;
#define FLASH_GRACE_NS 400000000ull

// Loads and initialises FBInk; false when it is unavailable.
static bool eink_open(const char* bundle) {
  if (fb_fd >= 0) return true;
  char path[PATH_MAX];
  snprintf(path, sizeof path, "%s/lib/libfbink.so.1", bundle);
  void* lib = dlopen(path, RTLD_NOW);
  if (!lib) lib = dlopen("libfbink.so.1", RTLD_NOW);
  if (!lib) return false;
#define L(name)                                     \
  do {                                              \
    *(void**)&FB.name = dlsym(lib, "fbink_" #name); \
    if (!FB.name) {                                 \
      logf_("libfbink is missing fbink_%s", #name); \
      return false;                                 \
    }                                               \
  } while (0)
  L(open);
  L(init);
  L(get_state);
  L(print_raw_data);
  L(refresh);
  L(wait_for_complete);
#undef L
  *(void**)&FB.mtk_toggle_auto_reagl = dlsym(lib, "fbink_mtk_toggle_auto_reagl");
  FBInkConfig cfg = {.is_quiet = true};
  int fd = FB.open();
  if (fd < 0 || FB.init(fd, &cfg) < 0) {
    logf_("FBInk could not open the framebuffer");
    return false;
  }
  FB.get_state(&cfg, &fb_state);
  fb_fd = fd;
  logf_("FBInk: %s (%s), %ux%u @ %ubpp, %u dpi%s", fb_state.device_name,
        fb_state.device_codename, fb_state.screen_width,
        fb_state.screen_height, fb_state.bpp, fb_state.screen_dpi,
        fb_state.is_kindle_mtk ? ", MTK" : "");
  return true;
}

// Full-screen flashing GC16 refresh: clears accumulated ghosting.
static void eink_flash(void) {
  if (fb_fd < 0) return;
  FBInkConfig cfg = {.is_quiet = true, .is_flashing = true, .wfm_mode = WFM_GC16};
  // Let our last update land first, so the flash isn't merged into it.
  static bool refreshed_before;
  if (refreshed_before) FB.wait_for_complete(fb_fd, LAST_MARKER);
  refreshed_before = true;
  FB.refresh(fb_fd, 0, 0, 0, 0, &cfg);  // empty rect = whole screen
  g_big_updates = 0;
}

// Full-screen non-flashing quality refresh, after fast (DU) updates.
static void eink_cleanup(void) {
  if (fb_fd < 0) return;
  FBInkConfig cfg = {.is_quiet = true, .wfm_mode = WFM_GL16};
  FB.refresh(fb_fd, 0, 0, 0, 0, &cfg);
}

// Called on the main thread after each present.
static void eink_after_present(void) {
  if (g_want_flash) {
    g_want_flash = false;
    g_want_cleanup = false;
    eink_flash();
  } else if (g_want_cleanup && !g_fast_mode) {
    g_want_cleanup = false;
    eink_cleanup();
  }
}

// ---------------------------------------------------------------------------
// Framebuffer backend: FBInk for output, evdev for touch.

static int ev_fd = -1;
static int ev_min_x, ev_max_x, ev_min_y, ev_max_y;
static bool ev_swap, ev_mirror_x, ev_mirror_y;
// Per multitouch slot (slot 0 only for single-touch panels).
static int ev_raw_x[MAX_POINTERS], ev_raw_y[MAX_POINTERS];
static bool ev_down[MAX_POINTERS], ev_was_down[MAX_POINTERS];
static int ev_slot;
static bool ev_mt;  // multitouch: tracking ids say who is down
static double ev_down_x[MAX_POINTERS], ev_down_y[MAX_POINTERS];
static bool ev_dragging;  // a finger has moved past the drag slop
static uint8_t* fb_y8;
static size_t fb_y8_cap;
static uint64_t ev_corner_since;  // failsafe exit: hold top-right corner
static size_t ev_screen_w, ev_screen_h;  // touch maps onto this many pixels

static bool bit_set(const unsigned long* bits, int bit) {
  return (bits[bit / (8 * sizeof(long))] >> (bit % (8 * sizeof(long)))) & 1;
}

static int ev_find_touch(void) {
  for (int i = 0; i < 16; i++) {
    char path[32];
    snprintf(path, sizeof path, "/dev/input/event%d", i);
    int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) continue;
    unsigned long abs[(ABS_MAX + 1) / (8 * sizeof(long)) + 1] = {0};
    char name[64] = "?";
    ioctl(fd, EVIOCGNAME(sizeof name), name);
    if (ioctl(fd, EVIOCGBIT(EV_ABS, sizeof abs), abs) >= 0 &&
        (bit_set(abs, ABS_MT_POSITION_X) || bit_set(abs, ABS_X))) {
      bool mt = bit_set(abs, ABS_MT_POSITION_X);
      ev_mt = mt;
      struct input_absinfo ax, ay;
      ioctl(fd, EVIOCGABS(mt ? ABS_MT_POSITION_X : ABS_X), &ax);
      ioctl(fd, EVIOCGABS(mt ? ABS_MT_POSITION_Y : ABS_Y), &ay);
      ev_min_x = ax.minimum, ev_max_x = ax.maximum;
      ev_min_y = ay.minimum, ev_max_y = ay.maximum;
      logf_("touch: %s (%s) x %d..%d y %d..%d%s", path, name, ev_min_x,
            ev_max_x, ev_min_y, ev_max_y, mt ? " multitouch" : "");
      return fd;
    }
    close(fd);
  }
  return -1;
}

// Opens and grabs the touchscreen, mapping it onto a w x h screen. With the
// grab, nothing else (the Kindle framework, X) sees touches while we run; the
// kernel drops it when the process exits.
static bool ev_open(size_t w, size_t h) {
  ev_fd = ev_find_touch();
  if (ev_fd < 0) return false;
  if (ioctl(ev_fd, EVIOCGRAB, 1) < 0)
    logf_("touch: could not grab exclusively: %s", strerror(errno));
  ev_screen_w = w, ev_screen_h = h;
  // Default: the panel reports in screen orientation, unless its axes are
  // clearly the other way round (landscape ranges on a portrait screen).
  bool panel_landscape = (ev_max_x - ev_min_x) > (ev_max_y - ev_min_y);
  ev_swap = panel_landscape != (w > h);
  ev_mirror_x = ev_mirror_y = false;
  const char* t = getenv("OPENSCROLL_TOUCH");
  if (t) {
    ev_swap = strstr(t, "swap") != NULL;
    ev_mirror_x = strstr(t, "mirrorx") != NULL;
    ev_mirror_y = strstr(t, "mirrory") != NULL;
  }
  logf_("touch mapping onto %zux%zu:%s%s%s", w, h, ev_swap ? " swap" : "",
        ev_mirror_x ? " mirrorx" : "", ev_mirror_y ? " mirrory" : "");
  return true;
}

static bool fb_open(size_t* w, size_t* h) {
  if (!eink_open(g_bundle)) {
    logf_("fb backend needs FBInk (lib/libfbink.so.1)");
    return false;
  }
  *w = fb_state.screen_width;
  *h = fb_state.screen_height;
  if (!ev_open(*w, *h)) logf_("no touchscreen found; input disabled");
  // Start from a clean white screen.
  g_want_flash = true;
  g_flash_asked_at = FlutterEngineGetCurrentTime();
  return true;
}

static int fb_fd_for_poll(void) { return ev_fd; }

static void ev_map(int slot, double* x, double* y) {
  // Raw -> screen pixels: swap axes first, then mirror (FBInk's convention).
  double nx = (double)(ev_raw_x[slot] - ev_min_x) / (ev_max_x - ev_min_x + 1);
  double ny = (double)(ev_raw_y[slot] - ev_min_y) / (ev_max_y - ev_min_y + 1);
  if (ev_swap) {
    double tmp = nx;
    nx = ny;
    ny = tmp;
  }
  if (ev_mirror_x) nx = 1.0 - nx;
  if (ev_mirror_y) ny = 1.0 - ny;
  *x = nx * ev_screen_w, *y = ny * ev_screen_h;
}

static void ev_dispatch(void) {
  for (int slot = 0; slot < MAX_POINTERS; slot++) {
    if (!ev_down[slot] && !ev_was_down[slot]) continue;
    double x, y;
    ev_map(slot, &x, &y);
    if (slot == 0) {
      // Failsafe: a finger held in the top-right corner for 4 s quits, so a
      // stopped framework can never leave the device stuck in the app.
      uint64_t now = FlutterEngineGetCurrentTime();
      bool corner = ev_down[0] && x > ev_screen_w - 120 && y < 120;
      if (!corner) ev_corner_since = 0;
      else if (!ev_corner_since) ev_corner_since = now;
      else if (now - ev_corner_since > 4000000000ull) g_quit = 1;
    }
    // Device ids 1.. for touch contacts; 0 stays the X/scripted pointer.
    int dev = slot + 1 < MAX_POINTERS ? slot + 1 : MAX_POINTERS - 1;
    if (ev_down[slot] && !ev_was_down[slot]) {
      // Our grab hides touches from powerd, which would then count the
      // device as idle and sleep it mid-page: reset its timer (at most every
      // 30 s) the way a touch on the Kindle UI would.
      static uint64_t last_keepalive;
      uint64_t t = FlutterEngineGetCurrentTime();
      if (fb_fd >= 0 && t - last_keepalive > 30000000000ull) {
        last_keepalive = t;
        if (system("lipc-set-prop com.lab126.powerd touchScreenSaverTimeout 1 >/dev/null 2>&1 &") != 0) {}
      }
      ev_down_x[slot] = x, ev_down_y[slot] = y;
      dev_down(dev, x, y);
    } else if (ev_down[slot]) {
      // A drag, not a tap: only then does smooth motion engage, so taps on
      // buttons and menus keep their gray waveforms.
      double dx = x - ev_down_x[slot], dy = y - ev_down_y[slot];
      if (dx * dx + dy * dy > 48 * 48) ev_dragging = true;
      dev_move(dev, x, y);
    } else {
      dev_up(dev, x, y);
    }
    ev_was_down[slot] = ev_down[slot];
  }
}

static void ev_pump(void) {
  if (ev_fd < 0) return;
  struct input_event evs[64];
  ssize_t n;
  while ((n = read(ev_fd, evs, sizeof evs)) > 0) {
    for (size_t i = 0; i < (size_t)n / sizeof evs[0]; i++) {
      struct input_event* e = &evs[i];
      int sl = ev_slot;
      if (e->type == EV_ABS) {
        switch (e->code) {
          case ABS_MT_SLOT:
            ev_slot = e->value >= 0 && e->value < MAX_POINTERS - 1 ? e->value : -1;
            break;
          case ABS_MT_TRACKING_ID: if (sl >= 0) ev_down[sl] = e->value >= 0; break;
          case ABS_MT_POSITION_X: if (sl >= 0) ev_raw_x[sl] = e->value; break;
          case ABS_MT_POSITION_Y: if (sl >= 0) ev_raw_y[sl] = e->value; break;
          case ABS_X: if (!ev_mt) ev_raw_x[0] = e->value; break;
          case ABS_Y: if (!ev_mt) ev_raw_y[0] = e->value; break;
        }
      } else if (e->type == EV_KEY && e->code == BTN_TOUCH && !ev_mt) {
        ev_down[0] = e->value != 0;
      } else if (e->type == EV_SYN && e->code == SYN_REPORT) {
        ev_dispatch();
      }
    }
  }
}

// 8x8 Bayer matrix, scaled to 0..255 thresholds.
static const uint8_t bayer8[8][8] = {
    {0, 128, 32, 160, 8, 136, 40, 168},   {192, 64, 224, 96, 200, 72, 232, 104},
    {48, 176, 16, 144, 56, 184, 24, 152}, {240, 112, 208, 80, 248, 120, 216, 88},
    {12, 140, 44, 172, 4, 132, 36, 164},  {204, 76, 236, 108, 196, 68, 228, 100},
    {60, 188, 28, 156, 52, 180, 20, 148}, {252, 124, 220, 92, 244, 116, 212, 84},
};

// Area touched by A2 frames since motion began, to redraw in gray after.
static size_t mo_x0, mo_y0, mo_x1, mo_y1;
static bool mo_dirty;

static void fb_gather(const uint8_t* frame, size_t w, size_t x0, size_t y0,
                      size_t rw, size_t rh, bool dither) {
  if (rw * rh > fb_y8_cap) fb_y8 = realloc(fb_y8, fb_y8_cap = rw * rh);
  for (size_t y = 0; y < rh; y++) {
    uint8_t* d = fb_y8 + y * rw;
    if (g_shown_bpp == 1) {
      memcpy(d, frame + (y0 + y) * w + x0, rw);
    } else {
      const uint8_t* s = frame + ((y0 + y) * w + x0) * 4;
      for (size_t x = 0; x < rw; x++, s += 4) d[x] = luma(s);
    }
    if (dither) {
      // Ordered dither to pure black/white (A2 can only show those), keyed
      // to screen coordinates so a still area keeps the same pattern.
      const uint8_t* row = bayer8[(y0 + y) & 7];
      for (size_t x = 0; x < rw; x++)
        d[x] = d[x] > row[(x0 + x) & 7] ? 0xff : 0x00;
    }
  }
}

static void fb_present(const uint8_t* frame, size_t w, size_t h, size_t x0,
                       size_t y0, size_t x1, size_t y1) {
  (void)h;
  size_t rw = x1 - x0, rh = y1 - y0;
  if (g_motion) {
    fb_gather(frame, w, x0, y0, rw, rh, true);
    FBInkConfig cfg = {.is_quiet = true, .ignore_alpha = true, .wfm_mode = WFM_A2};
    FB.print_raw_data(fb_fd, fb_y8, (int)rw, (int)rh, rw * rh, (short)x0,
                      (short)y0, &cfg);
    if (!mo_dirty) mo_x0 = x0, mo_y0 = y0, mo_x1 = x1, mo_y1 = y1, mo_dirty = true;
    if (x0 < mo_x0) mo_x0 = x0;
    if (y0 < mo_y0) mo_y0 = y0;
    if (x1 > mo_x1) mo_x1 = x1;
    if (y1 > mo_y1) mo_y1 = y1;
    g_stat_a2++;
    return;
  }
  if (rw * rh > fb_y8_cap) fb_y8 = realloc(fb_y8, fb_y8_cap = rw * rh);
  if (g_shown_bpp == 1) {
    // Already gray: just gather the rectangle's rows.
    for (size_t y = 0; y < rh; y++)
      memcpy(fb_y8 + y * rw, frame + (y0 + y) * w + x0, rw);
  } else {
    for (size_t y = 0; y < rh; y++) {
      const uint8_t* s = frame + ((y0 + y) * w + x0) * 4;
      uint8_t* d = fb_y8 + y * rw;
      for (size_t x = 0; x < rw; x++, s += 4) d[x] = luma(s);
    }
  }
  // Waveforms: DU while typing/dragging (fast, B&W-ish, cleaned up after);
  // otherwise GL16 for small changes and REAGL (less ghosting, no flash) for
  // large ones like page turns. Every few large updates, a full flash.
  bool big = rw * rh * 3 > (size_t)fb_state.screen_width * fb_state.screen_height;
  FBInkConfig cfg = {.is_quiet = true, .ignore_alpha = true};
  if (g_fast_mode) {
    cfg.wfm_mode = WFM_DU;
    g_want_cleanup = true;
  } else {
    cfg.wfm_mode = big ? WFM_REAGL : WFM_GL16;
  }
  if (big && !g_fast_mode && ++g_big_updates >= g_flash_every)
    g_want_flash = true;
  // A requested flash replaces this update's own refresh.
  cfg.no_refresh = g_want_flash;
  FB.print_raw_data(fb_fd, fb_y8, (int)rw, (int)rh, rw * rh, (short)x0,
                    (short)y0, &cfg);
}

static const backend fb_backend = {fb_open, fb_fd_for_poll, ev_pump,
                                   fb_present};

static void motion_start(void) {
  if (g_motion) return;
  g_motion = true;
  // MTK otherwise upgrades large updates to REAGL (~370 ms, no pipelining).
  if (FB.mtk_toggle_auto_reagl) FB.mtk_toggle_auto_reagl(fb_fd, false);
}

// Motion has settled: redraw everything the A2 frames touched in gray.
static void motion_end(void) {
  if (!g_motion) return;
  g_motion = false;
  if (FB.mtk_toggle_auto_reagl) FB.mtk_toggle_auto_reagl(fb_fd, true);
  if (!mo_dirty || !g_shown) return;
  mo_dirty = false;
  size_t rw = mo_x1 - mo_x0, rh = mo_y1 - mo_y0;
  fb_gather(g_shown, g_shown_w, mo_x0, mo_y0, rw, rh, false);
  // REAGL: made to clear ghosting (here, A2's) without a flash.
  FBInkConfig cfg = {.is_quiet = true, .ignore_alpha = true, .wfm_mode = WFM_REAGL};
  FB.print_raw_data(fb_fd, fb_y8, (int)rw, (int)rh, rw * rh, (short)mo_x0,
                    (short)mo_y0, &cfg);
  g_big_updates++;
}

// ---------------------------------------------------------------------------
// Rendering

static bool present_cb(void* ud, const void* alloc, size_t row_bytes,
                       size_t height) {
  (void)ud;
  size_t w = row_bytes / 4;
  pthread_mutex_lock(&g_frame_lock);
  if (w != g_frame_w || height != g_frame_h) {
    free(g_frame);
    g_frame = malloc(row_bytes * height);
    g_frame_w = w, g_frame_h = height;
  }
  memcpy(g_frame, alloc, row_bytes * height);
  g_frame_bpp = 4;
  g_frame_dirty = true;
  g_stat_frames++;
  {
    uint64_t sent = g_vsync_sent, t = FlutterEngineGetCurrentTime();
    if (sent && t > sent && t - sent < 5000000000ull) {
      g_stat_render_ns += t - sent, g_stat_renders++;
      if (t - sent > g_stat_render_max) g_stat_render_max = t - sent;
    }
  }

  pthread_mutex_unlock(&g_frame_lock);
  wake_main();
  return true;
}

// Gray8 compositor (e-ink). Flutter's CPU renderer draws straight into
// 8-bit gray backing stores we allocate: a quarter of the memory and memory
// traffic of BGRA, and no colour-to-gray conversion afterwards, since the
// panel (and the Kindle's X visual) is 8-bit gray anyway.
static bool gray_create(const FlutterBackingStoreConfig* config,
                        FlutterBackingStore* out, void* ud) {
  (void)ud;
  size_t w = (size_t)config->size.width, h = (size_t)config->size.height;
  void* mem = calloc(w && h ? w * h : 1, 1);
  if (!mem) return false;
  out->type = kFlutterBackingStoreTypeSoftware2;
  out->user_data = mem;
  out->software2 = (FlutterSoftwareBackingStore2){
      .struct_size = sizeof(FlutterSoftwareBackingStore2),
      .allocation = mem,
      .row_bytes = w,
      .height = h,
      .user_data = mem,
      .destruction_callback = free,  // the store's memory goes with it
      .pixel_format = kFlutterSoftwarePixelFormatGray8,
  };
  return true;
}

static bool gray_collect(const FlutterBackingStore* store, void* ud) {
  (void)store, (void)ud;
  return true;  // freed by its destruction_callback
}

// Raster thread: copy the composed layers (with no platform views there is
// one, covering the view) into the frame for the main thread to diff.
static bool gray_present(const FlutterPresentViewInfo* info) {
  if (info->layers_count == 0) return true;
  size_t w = (size_t)info->layers[0]->size.width;
  size_t h = (size_t)info->layers[0]->size.height;
  pthread_mutex_lock(&g_frame_lock);
  if (w != g_frame_w || h != g_frame_h || g_frame_bpp != 1) {
    free(g_frame);
    g_frame = calloc(w * h, 1);
    g_frame_w = w, g_frame_h = h, g_frame_bpp = 1;
  }
  for (size_t i = 0; i < info->layers_count; i++) {
    const FlutterLayer* l = info->layers[i];
    if (l->type != kFlutterLayerContentTypeBackingStore) continue;
    const FlutterSoftwareBackingStore2* bs = &l->backing_store->software2;
    size_t ox = (size_t)l->offset.x, oy = (size_t)l->offset.y;
    size_t lw = (size_t)l->size.width, lh = (size_t)l->size.height;
    for (size_t y = 0; y < lh && oy + y < h; y++) {
      size_t n = ox + lw > w ? w - ox : lw;
      memcpy(g_frame + (oy + y) * w + ox,
             (const uint8_t*)bs->allocation + y * bs->row_bytes, n);
    }
  }
  g_frame_dirty = true;
  g_stat_frames++;
  {
    uint64_t sent = g_vsync_sent, t = FlutterEngineGetCurrentTime();
    if (sent && t > sent && t - sent < 5000000000ull) {
      g_stat_render_ns += t - sent, g_stat_renders++;
      if (t - sent > g_stat_render_max) g_stat_render_max = t - sent;
    }
  }
  pthread_mutex_unlock(&g_frame_lock);
  wake_main();
  return true;
}

// Called on the main thread: diff the latest frame against the screen and
// push the changed bounding box.
static void flush_frame(const backend* be) {
  if (g_display_off) return;  // the Kindle's sleep screen owns the panel
  pthread_mutex_lock(&g_frame_lock);
  if (!g_frame_dirty) {
    pthread_mutex_unlock(&g_frame_lock);
    return;
  }
  g_frame_dirty = false;
  uint64_t t0 = FlutterEngineGetCurrentTime();
  size_t w = g_frame_w, h = g_frame_h, bpp = g_frame_bpp;
  size_t x0 = 0, y0 = 0, x1 = w, y1 = h;
  if (g_shown && g_shown_w == w && g_shown_h == h && g_shown_bpp == bpp) {
    size_t stride = w * bpp;
    size_t top = h, bottom = 0, left = w, right = 0;
    for (size_t y = 0; y < h; y++) {
      const uint8_t* a = g_frame + y * stride;
      const uint8_t* b = g_shown + y * stride;
      if (memcmp(a, b, stride) == 0) continue;
      if (y < top) top = y;
      bottom = y + 1;
      size_t l = 0, r = stride;  // in bytes, then to whole pixels
      while (l < stride && a[l] == b[l]) l++;
      while (r > l && a[r - 1] == b[r - 1]) r--;
      l /= bpp, r = (r + bpp - 1) / bpp;
      if (l < left) left = l;
      if (r > right) right = r;
    }
    if (bottom == 0) {  // identical frame: nothing to refresh
      pthread_mutex_unlock(&g_frame_lock);
      return;
    }
    x0 = left, y0 = top, x1 = right, y1 = bottom;
  } else {
    free(g_shown);
    g_shown = malloc(w * h * bpp);
    g_shown_w = w, g_shown_h = h, g_shown_bpp = bpp;
  }
  for (size_t y = y0; y < y1; y++)
    memcpy(g_shown + (y * w + x0) * bpp, g_frame + (y * w + x0) * bpp,
           (x1 - x0) * bpp);
  pthread_mutex_unlock(&g_frame_lock);
  // g_shown is only written on this thread, so present from it unlocked.
  uint64_t tp = FlutterEngineGetCurrentTime();
  be->present(g_shown, w, h, x0, y0, x1, y1);
  eink_after_present();
  g_stat_present_ns += FlutterEngineGetCurrentTime() - tp;
  g_stat_pushes++;
  g_stat_pixels += (unsigned long long)(x1 - x0) * (y1 - y0);
  g_stat_flush_ns += FlutterEngineGetCurrentTime() - t0;
}

// ---------------------------------------------------------------------------
// Platform messages

static void reply_bytes(const FlutterPlatformMessageResponseHandle* h,
                        const uint8_t* data, size_t len) {
  if (!h) return;
  FlutterEngineSendPlatformMessageResponse(g_engine, h, data, len);
}

static void reply(const FlutterPlatformMessageResponseHandle* h,
                  const char* data) {
  reply_bytes(h, (const uint8_t*)data, data ? strlen(data) : 0);
}

static bool has(const FlutterPlatformMessage* m, const char* needle) {
  return memmem(m->message, m->message_size, needle, strlen(needle)) != NULL;
}

// ---------------------------------------------------------------------------
// Kindle device status and frontlight, for the app's status bar. The Kindle
// UI may be stopped, but powerd and wifid keep running and own these.

// First line of a command's output (trimmed), or "" on failure.
static void run_line(const char* cmd, char* out, size_t len) {
  out[0] = 0;
  FILE* f = popen(cmd, "r");
  if (!f) return;
  if (fgets(out, (int)len, f)) out[strcspn(out, "\r\n")] = 0;
  pclose(f);
}

static int read_int_file(const char* path, int fallback) {
  FILE* f = fopen(path, "r");
  if (!f) return fallback;
  int v = fallback;
  if (fscanf(f, "%d", &v) != 1) v = fallback;
  fclose(f);
  return v;
}

static int lipc_int(const char* service, const char* prop, int fallback) {
  char cmd[160], line[64];
  snprintf(cmd, sizeof cmd, "lipc-get-prop %s %s 2>/dev/null", service, prop);
  run_line(cmd, line, sizeof line);
  char* end;
  long v = strtol(line, &end, 10);
  return end == line ? fallback : (int)v;
}

// JSONMethodCodec success envelope:
// [{"battery":68,"charging":false,"wifi":"CONNECTED","signal":"5/5",
//   "light":11,"lightMax":24}]  (unknown values are null)
static void device_status_json(char* out, size_t len) {
  int battery = read_int_file("/sys/class/power_supply/bd71827_bat/capacity", -1);
  if (battery < 0) battery = lipc_int("com.lab126.powerd", "battLevel", -1);
  int charging = lipc_int("com.lab126.powerd", "isCharging", -1);
  int light = lipc_int("com.lab126.powerd", "flIntensity", -1);
  int light_max = lipc_int("com.lab126.powerd", "flMaxIntensity", -1);
  char wifi[32], signal[16];
  run_line("lipc-get-prop com.lab126.wifid cmState 2>/dev/null", wifi, sizeof wifi);
  run_line("lipc-get-prop com.lab126.wifid signalStrength 2>/dev/null", signal, sizeof signal);
  // Only [A-Z_] and digits/slash are expected; anything else is dropped.
  for (char* c = wifi; *c; c++) if (!(*c == '_' || (*c >= 'A' && *c <= 'Z'))) { *c = 0; break; }
  for (char* c = signal; *c; c++) if (!(*c == '/' || (*c >= '0' && *c <= '9'))) { *c = 0; break; }
  char b[16], ch[8], l[16], lm[16], w[48], sg[24];
  snprintf(b, sizeof b, battery >= 0 ? "%d" : "null", battery);
  snprintf(ch, sizeof ch, "%s", charging < 0 ? "null" : charging ? "true" : "false");
  snprintf(l, sizeof l, light >= 0 ? "%d" : "null", light);
  snprintf(lm, sizeof lm, light_max > 0 ? "%d" : "null", light_max);
  snprintf(w, sizeof w, *wifi ? "\"%s\"" : "null", wifi);
  snprintf(sg, sizeof sg, *signal ? "\"%s\"" : "null", signal);
  snprintf(out, len,
           "[{\"battery\":%s,\"charging\":%s,\"wifi\":%s,\"signal\":%s,"
           "\"light\":%s,\"lightMax\":%s}]",
           b, ch, w, sg, l, lm);
}

static void set_frontlight(int level) {
  int max = lipc_int("com.lab126.powerd", "flMaxIntensity", 24);
  if (level < 0) level = 0;
  if (level > max) level = max;
  char cmd[96];
  snprintf(cmd, sizeof cmd, "lipc-set-prop com.lab126.powerd flIntensity %d", level);
  if (system(cmd) != 0) logf_("frontlight: '%s' failed", cmd);
}

static void platform_message_cb(const FlutterPlatformMessage* m, void* ud) {
  (void)ud;
  const char* ch = m->channel;
  if (strcmp(ch, "openscroll/eink") == 0) {
    // JSONMethodCodec: {"method":"refresh","args":{"full":true}} or
    // {"method":"mode","args":{"fast":true|false}}.
    if (has(m, "\"method\":\"refresh\"")) {
      // Usually asked for as a route changes, before its frame exists: flash
      // after the next present, or after FLASH_GRACE if nothing changes.
      g_want_flash = true;
      g_flash_asked_at = FlutterEngineGetCurrentTime();
    } else if (has(m, "\"method\":\"mode\"")) {
      bool fast = has(m, "\"fast\":true");
      if (g_fast_mode && !fast) g_want_cleanup = true;
      g_fast_mode = fast;
    } else if (has(m, "\"method\":\"status\"")) {
      // Device status for the app's status bar. Only an e-ink device (FBInk
      // found a panel) answers; elsewhere the app sees no implementation.
      if (fb_fd < 0) {
        reply(m->response_handle, NULL);
        return;
      }
      char json[512];
      device_status_json(json, sizeof json);
      reply(m->response_handle, json);
      return;
    } else if (has(m, "\"method\":\"frontlight\"")) {
      const char* lv = memmem(m->message, m->message_size, "\"level\":", 8);
      if (fb_fd < 0 || !lv) {
        reply(m->response_handle, NULL);
        return;
      }
      set_frontlight(atoi(lv + 8));
    }
    reply(m->response_handle, "[null]");
  } else if (strcmp(ch, "flutter/platform") == 0) {
    if (has(m, "SystemNavigator.pop")) g_quit = 1;
    if (has(m, "Clipboard.hasStrings")) {
      reply(m->response_handle, "[{\"value\":false}]");
      return;
    }
    reply(m->response_handle, "[null]");
  } else if (strcmp(ch, "flutter/keyboard") == 0) {
    // StandardMethodCodec success envelope holding an empty map: the
    // getKeyboardState answer when nothing is pressed.
    static const uint8_t empty_map[] = {0x00, 0x0d, 0x00};
    reply_bytes(m->response_handle, empty_map, sizeof empty_map);
  } else if (strcmp(ch, "flutter/mousecursor") == 0 ||
             strcmp(ch, "flutter/restoration") == 0) {
    // StandardMethodCodec success envelope holding null.
    static const uint8_t ok_null[] = {0x00, 0x00};
    reply_bytes(m->response_handle, ok_null, sizeof ok_null);
  } else if (strcmp(ch, "flutter/textinput") == 0 ||
             strcmp(ch, "flutter/navigation") == 0) {
    reply(m->response_handle, "[null]");  // JSONMethodCodec success, null
  } else {
    // Anything else (url_launcher, share_plus, ...) is unimplemented here.
    // An empty reply surfaces as MissingPluginException in Dart.
    reply(m->response_handle, NULL);
  }
}

static void log_cb(const char* tag, const char* message, void* ud) {
  (void)ud;
  fprintf(stderr, "%s: %s\n", tag, message);
}

static void send_settings(void) {
  static const char settings[] =
      "{\"textScaleFactor\":1.0,\"alwaysUse24HourFormat\":false,"
      "\"platformBrightness\":\"light\"}";
  FlutterPlatformMessage msg = {
      .struct_size = sizeof msg,
      .channel = "flutter/settings",
      .message = (const uint8_t*)settings,
      .message_size = sizeof settings - 1,
  };
  FlutterEngineSendPlatformMessage(g_engine, &msg);
}

static void send_locales(void) {
  FlutterLocale en = {.struct_size = sizeof en,
                      .language_code = "en",
                      .country_code = "US"};
  FlutterLocale he = {.struct_size = sizeof he,
                      .language_code = "he",
                      .country_code = "IL"};
  const FlutterLocale* locales[] = {&en, &he};
  FlutterEngineUpdateLocales(g_engine, locales, 2);
}

// ---------------------------------------------------------------------------
// Scripted input for headless smoke tests (desktop and device alike).
//
// OPENSCROLL_SCRIPT="<ms> <cmd> [args]; ..." with times since startup and
// coordinates in physical pixels:
//   tap X Y              press and release
//   drag X0 Y0 X1 Y1     press, move in 10 steps, release
//   swipe X0 Y0 X1 Y1 MS one finger moving in real time over MS ms
//   pinch X Y D0 D1      two fingers centred on X,Y, from D0 to D1 apart
//   shot PATH            write what is on screen as a binary PPM
//   quit

static char* g_script;
static char* g_script_pos;
static uint64_t g_script_t0;

// A swipe in progress: a finger (device 7) moving in real time.
static struct {
  bool on;
  double x0, y0, x1, y1;
  uint64_t start, dur;
} g_swipe;
static volatile bool g_script_touching;  // counts as a finger for smooth motion

static void script_init(void) {
  const char* s = getenv("OPENSCROLL_SCRIPT");
  if (!s) return;
  g_script = strdup(s);
  g_script_pos = g_script;
  g_script_t0 = FlutterEngineGetCurrentTime();
}

static void write_ppm(const char* path) {
  FILE* f = fopen(path, "wb");
  if (!f) {
    logf_("shot: cannot open %s: %s", path, strerror(errno));
    return;
  }
  // g_shown is only touched on this (main) thread.
  fprintf(f, "P6\n%zu %zu\n255\n", g_shown_w, g_shown_h);
  for (size_t i = 0; g_shown && i < g_shown_w * g_shown_h; i++) {
    uint8_t rgb[3];
    if (g_shown_bpp == 1) {
      rgb[0] = rgb[1] = rgb[2] = g_shown[i];
    } else {
      const uint8_t* p = g_shown + i * 4;
      rgb[0] = p[2], rgb[1] = p[1], rgb[2] = p[0];
      if (g_force_gray) rgb[0] = rgb[1] = rgb[2] = luma(p);
    }
    fwrite(rgb, 1, 3, f);
  }
  fclose(f);
  logf_("shot: wrote %s", path);
}

// Runs every script step that is due; returns ms until the next, or -1.
static int script_step(void) {
  if (g_swipe.on) {
    uint64_t t = FlutterEngineGetCurrentTime();
    double f = (double)(t - g_swipe.start) / g_swipe.dur;
    if (f >= 1) {
      dev_up(7, g_swipe.x1, g_swipe.y1);
      g_swipe.on = false;
      g_script_touching = false;
    } else {
      dev_move(7, g_swipe.x0 + (g_swipe.x1 - g_swipe.x0) * f,
               g_swipe.y0 + (g_swipe.y1 - g_swipe.y0) * f);
      return 16;
    }
  }
  while (g_script_pos && *g_script_pos) {
    char* end = strchr(g_script_pos, ';');
    if (end) *end = 0;
    unsigned ms;
    char cmd[16], arg[PATH_MAX];
    int n = sscanf(g_script_pos, " %u %15s %4095[^\n]", &ms, cmd, arg);
    uint64_t due = g_script_t0 + (uint64_t)ms * 1000000;
    uint64_t now = FlutterEngineGetCurrentTime();
    if (n >= 2 && due > now) {
      if (end) *end = ';';
      return (int)((due - now + 999999) / 1000000);
    }
    double a[4] = {0}, d = 0;
    if (n < 2) {
      // blank entry
    } else if (strcmp(cmd, "tap") == 0 &&
               sscanf(arg, "%lf %lf", &a[0], &a[1]) == 2) {
      pointer_down(a[0], a[1]);
      pointer_up(a[0], a[1]);
    } else if (strcmp(cmd, "drag") == 0 &&
               sscanf(arg, "%lf %lf %lf %lf", &a[0], &a[1], &a[2], &a[3]) ==
                   4) {
      pointer_down(a[0], a[1]);
      for (int i = 1; i <= 10; i++)
        pointer_move(a[0] + (a[2] - a[0]) * i / 10,
                     a[1] + (a[3] - a[1]) * i / 10);
      pointer_up(a[2], a[3]);
    } else if (strcmp(cmd, "swipe") == 0 &&
               sscanf(arg, "%lf %lf %lf %lf %lf", &a[0], &a[1], &a[2], &a[3],
                      &d) == 5) {
      // Real-time: moves every 16 ms over d ms (see the top of script_step).
      dev_down(7, a[0], a[1]);
      g_swipe.on = true, g_swipe.x0 = a[0], g_swipe.y0 = a[1];
      g_swipe.x1 = a[2], g_swipe.y1 = a[3];
      g_swipe.start = FlutterEngineGetCurrentTime();
      g_swipe.dur = (uint64_t)(d > 1 ? d : 1) * 1000000;
      g_script_touching = true;
      g_script_pos = end ? end + 1 : NULL;
      return 16;
    } else if (strcmp(cmd, "pinch") == 0 &&
               sscanf(arg, "%lf %lf %lf %lf", &a[0], &a[1], &a[2], &a[3]) ==
                   4) {
      // Devices 8 and 9: clear of the X pointer (0) and touch slots (1..).
      dev_down(8, a[0] - a[2] / 2, a[1]);
      dev_down(9, a[0] + a[2] / 2, a[1]);
      for (int i = 1; i <= 10; i++) {
        double d = a[2] + (a[3] - a[2]) * i / 10;
        dev_move(8, a[0] - d / 2, a[1]);
        dev_move(9, a[0] + d / 2, a[1]);
      }
      dev_up(8, a[0] - a[3] / 2, a[1]);
      dev_up(9, a[0] + a[3] / 2, a[1]);
    } else if (strcmp(cmd, "shot") == 0 && n == 3) {
      write_ppm(arg);
    } else if (strcmp(cmd, "quit") == 0) {
      g_quit = 1;
    } else {
      logf_("script: bad step '%s'", g_script_pos);
    }
    g_script_pos = end ? end + 1 : NULL;
  }
  return -1;
}

// ---------------------------------------------------------------------------
// main

static void on_signal(int sig) {
  if (sig == SIGUSR1) g_sig_sleep = 1;
  else if (sig == SIGUSR2) g_sig_wake = 1;
  else g_quit = 1;
  if (g_wake_fd >= 0) wake_main();
}

static char* path_join(const char* a, const char* b) {
  char* p;
  if (asprintf(&p, "%s/%s", a, b) < 0) abort();
  return p;
}

int main(int argc, char** argv) {
  (void)argc;
  g_main_thread = pthread_self();
  signal(SIGINT, on_signal);
  signal(SIGTERM, on_signal);
  signal(SIGUSR1, on_signal);
  signal(SIGUSR2, on_signal);

  const char* scale = getenv("OPENSCROLL_SCALE");
  if (scale) g_scale = atof(scale) > 0 ? atof(scale) : 1.0;
  const char* input = getenv("OPENSCROLL_INPUT");
  g_touch = !(input && strcmp(input, "mouse") == 0);
  const char* gray = getenv("OPENSCROLL_GRAY");
  g_force_gray = gray && strcmp(gray, "1") == 0;
  g_debug_input = getenv("OPENSCROLL_DEBUG_INPUT") != NULL;
  const char* eink = getenv("OPENSCROLL_EINK");
  bool is_eink = eink && strcmp(eink, "1") == 0;
  const char* fps = getenv("OPENSCROLL_FPS");
  double cap = fps ? atof(fps) : (is_eink ? 8 : 0);
  if (cap > 0) {
    g_frame_interval = (uint64_t)(1e9 / cap);
    g_fast_frame_interval = g_frame_interval / 2;
  }
  // E-ink renders in 8-bit gray unless OPENSCROLL_GRAY8=0.
  const char* gray8 = getenv("OPENSCROLL_GRAY8");
  bool use_gray8 = gray8 ? strcmp(gray8, "1") == 0 : is_eink;
  // Opt-in: at the ~12 fps Flutter manages on a Kindle CPU, dithered A2
  // motion ghosts more than it smooths.
  const char* smooth = getenv("OPENSCROLL_SMOOTH");
  g_smooth = smooth && strcmp(smooth, "1") == 0;
  const char* mfps = getenv("OPENSCROLL_MOTION_FPS");
  double mcap = mfps ? atof(mfps) : 30;
  if (mcap > 0) g_motion_interval = (uint64_t)(1e9 / mcap);
  const char* every = getenv("OPENSCROLL_FLASH_EVERY");
  if (every && atoi(every) > 0) g_flash_every = (unsigned)atoi(every);

  // Resolve the bundle directory from the executable's location.
  char exe[PATH_MAX];
  ssize_t n = readlink("/proc/self/exe", exe, sizeof exe - 1);
  if (n <= 0) {
    logf_("readlink /proc/self/exe failed");
    return 1;
  }
  exe[n] = 0;
  char* slash = strrchr(exe, '/');
  *slash = 0;
  const char* bundle = exe;
  g_bundle = bundle;
  char* assets = path_join(bundle, "data/flutter_assets");
  char* icu = path_join(bundle, "data/icudtl.dat");
  char* app_so = path_join(bundle, "lib/libapp.so");

  // Kindle bundles carry a libgio stub (see gio_stub.c). Loaded now, it is
  // what path_provider_linux's later dlopen("libgio-2.0.so.0") returns.
  char* gio_stub = path_join(bundle, "lib/libgio-2.0.so.0");
  if (access(gio_stub, R_OK) == 0 && !dlopen(gio_stub, RTLD_NOW | RTLD_GLOBAL))
    logf_("cannot load %s: %s", gio_stub, dlerror());

  g_wake_fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);

  const char* which = getenv("OPENSCROLL_BACKEND");
  const backend* be =
      which && strcmp(which, "fb") == 0 ? &fb_backend : &x11_backend;
  size_t w, h;
  if (!be->open(&w, &h)) return 1;
  // On x11, FBInk is optional: it adds full flashes against ghosting.
  if (be == &x11_backend && is_eink && !eink_open(bundle))
    logf_("FBInk not available: no full-refresh flashes");
  // On the Kindle, apps under our window read the touchscreen themselves, so
  // X pointer events are not enough: read and grab it here too.
  const char* evtouch = getenv("OPENSCROLL_TOUCH_EVDEV");
  // Only on a real e-ink device (FBInk found a panel), never a desktop.
  if (be == &x11_backend && fb_fd >= 0 &&
      !(evtouch && strcmp(evtouch, "0") == 0) && ev_open(w, h))
    g_x_pointer_off = true;

  FlutterRendererConfig renderer = {
      .type = kSoftware,
      .software = {.struct_size = sizeof(FlutterSoftwareRendererConfig),
                   .surface_present_callback = present_cb},
  };

  FlutterTaskRunnerDescription platform_runner = {
      .struct_size = sizeof platform_runner,
      .runs_task_on_current_thread_callback = runs_on_main,
      .post_task_callback = post_task,
      .identifier = 1,
  };
  FlutterCustomTaskRunners runners = {
      .struct_size = sizeof runners,
      .platform_task_runner = &platform_runner,
  };

  // Keep the VM's heap modest: a PW6 has 512 MB shared with the framework.
  const char* vm_args[] = {argv[0], "--old-gen-heap-size=192"};

  FlutterProjectArgs args = {
      .struct_size = sizeof args,
      .assets_path = assets,
      .icu_data_path = icu,
      .command_line_argc = 2,
      .command_line_argv = vm_args,
      .platform_message_callback = platform_message_cb,
      .custom_task_runners = &runners,
      .log_message_callback = log_cb,
      .log_tag = "openscroll",
      // Frame pacing; uncapped uses the engine's own 60 Hz clock instead.
      .vsync_callback = g_frame_interval ? vsync_cb : NULL,
  };
  FlutterCompositor gray_compositor = {
      .struct_size = sizeof gray_compositor,
      .create_backing_store_callback = gray_create,
      .collect_backing_store_callback = gray_collect,
      .present_view_callback = gray_present,
  };
  if (use_gray8) {
    args.compositor = &gray_compositor;
    logf_("rendering in 8-bit gray");
  }

  FlutterEngineAOTData aot = NULL;
  if (FlutterEngineRunsAOTCompiledDartCode()) {
    FlutterEngineAOTDataSource src = {
        .type = kFlutterEngineAOTDataSourceTypeElfPath,
        .elf_path = app_so,
    };
    if (FlutterEngineCreateAOTData(&src, &aot) != kSuccess) {
      logf_("cannot load AOT snapshot %s", app_so);
      return 1;
    }
    args.aot_data = aot;
  }

  FlutterEngineResult r = FlutterEngineInitialize(
      FLUTTER_ENGINE_VERSION, &renderer, &args, NULL, &g_engine);
  if (r != kSuccess) {
    logf_("FlutterEngineInitialize failed: %d", r);
    return 1;
  }
  r = FlutterEngineRunInitialized(g_engine);
  if (r != kSuccess) {
    logf_("FlutterEngineRunInitialized failed: %d", r);
    return 1;
  }

  // E-ink: ask the framework to skip animations wherever it honours that.
  FlutterEngineUpdateAccessibilityFeatures(
      g_engine, kFlutterAccessibilityFeatureDisableAnimations |
                    kFlutterAccessibilityFeatureReduceMotion);
  send_locales();
  send_settings();
  send_metrics(w, h);

  struct pollfd fds[3] = {
      {.fd = g_wake_fd, .events = POLLIN},
      {.fd = be->fd(), .events = POLLIN},
      {.fd = g_x_pointer_off ? ev_fd : -1, .events = POLLIN},  // poll skips -1
  };
  script_init();
  while (!g_quit) {
    if (g_sig_sleep) {
      g_sig_sleep = 0;
      g_display_off = true;
      if (ev_fd >= 0) ioctl(ev_fd, EVIOCGRAB, 0);  // let the Kindle have touch
      logf_("sleep: display released");
    }
    if (g_sig_wake) {
      g_sig_wake = 0;
      g_display_off = false;
      if (ev_fd >= 0) ioctl(ev_fd, EVIOCGRAB, 1);
      // Whatever the sleep screen left is gone from our view of the panel:
      // push the whole next frame, flash it clean, and ask for that frame.
      pthread_mutex_lock(&g_frame_lock);
      free(g_shown);
      g_shown = NULL;
      g_shown_w = g_shown_h = 0;
      g_frame_dirty = g_frame != NULL;
      pthread_mutex_unlock(&g_frame_lock);
      g_want_flash = true;
      g_flash_asked_at = FlutterEngineGetCurrentTime();
      FlutterEngineScheduleFrame(g_engine);
      logf_("wake: redrawing");
    }
    be->pump();
    if (g_x_pointer_off) ev_pump();
    // Smooth motion follows a finger on the panel (fb backend) or the app's
    // fast mode, and lingers briefly so the last frames of a gesture (and a
    // fling's first) still go out fast.
    static uint64_t motion_until;
    if (be == &fb_backend && g_smooth) {
      bool any_down = false;
      for (int i = 0; i < MAX_POINTERS; i++) any_down = any_down || ev_down[i];
      if (!any_down) ev_dragging = false;
      bool active = g_script_touching || (any_down && ev_dragging);
      uint64_t tnow = FlutterEngineGetCurrentTime();
      if (active) {
        motion_start();
        motion_until = tnow + 300000000ull;
      } else if (g_motion && tnow >= motion_until) {
        flush_frame(be);  // anything pending still goes out as A2 first
        motion_end();
      }
    }
    int timeout = run_due_tasks();
    flush_frame(be);
    int st = script_step();
    if (st >= 0 && (timeout < 0 || st < timeout)) timeout = st;
    if (g_motion && (timeout < 0 || timeout > 50)) timeout = 50;  // to notice the end
    if (g_want_flash) {  // asked for, but no frame came along to carry it
      uint64_t now = FlutterEngineGetCurrentTime();
      if (now - g_flash_asked_at >= FLASH_GRACE_NS) {
        eink_after_present();
      } else {
        int ms = (int)((g_flash_asked_at + FLASH_GRACE_NS - now) / 1000000) + 1;
        if (timeout < 0 || ms < timeout) timeout = ms;
      }
    }
    if (g_quit) break;
    if (poll(fds, 3, timeout) > 0 &&
        (fds[0].revents & POLLIN)) {
      uint64_t v;
      ssize_t rr = read(g_wake_fd, &v, sizeof v);
      (void)rr;
    }
  }

  char hwm[64] = "?", rss[64] = "?";
  FILE* st = fopen("/proc/self/status", "r");
  if (st) {
    char line[128];
    while (fgets(line, sizeof line, st)) {
      if (!strncmp(line, "VmHWM:", 6)) sscanf(line + 6, " %63[^\n]", hwm);
      if (!strncmp(line, "VmRSS:", 6)) sscanf(line + 6, " %63[^\n]", rss);
    }
    fclose(st);
  }
  logf_("memory: peak RSS %s, now %s", hwm, rss);
  logf_("render: avg %.1f ms, max %.1f ms (vsync to frame); %lu A2 frames",
        g_stat_renders ? g_stat_render_ns / 1e6 / g_stat_renders : 0.0,
        g_stat_render_max / 1e6, g_stat_a2);
  logf_("stats: %lu frames rendered, %lu pushed, %.1f Mpx pushed, "
        "%.1f ms avg diff+present (%.1f ms present)",
        g_stat_frames, g_stat_pushes, g_stat_pixels / 1e6,
        g_stat_pushes ? g_stat_flush_ns / 1e6 / g_stat_pushes : 0.0,
        g_stat_pushes ? g_stat_present_ns / 1e6 / g_stat_pushes : 0.0);
  FlutterEngineShutdown(g_engine);
  g_engine = NULL;
  if (aot) FlutterEngineCollectAOTData(aot);
  return 0;
}
