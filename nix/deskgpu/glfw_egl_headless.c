/* A stand-in for libglfw.so.3 that gives raylib an OpenGL context with no
 * window and no display server: an EGL pbuffer on a device chosen through
 * EGL_EXT_device_enumeration and EGL_EXT_platform_device (plan 1857,
 * DESKGPU). It exists so the shader-icon bench can run inside a nix
 * derivation, where there is no X server, on a real GPU when the builder
 * exposes one and on Mesa's software device otherwise.
 *
 * NVIDIA's libEGL advertises EGL_EXT_device_base, which contains device
 * enumeration, and not EGL_EXT_device_enumeration by name; either will do.
 *
 * It is loaded with LD_PRELOAD under the soname libglfw.so.3, so raylib's
 * own dependency on GLFW resolves to it and the real GLFW is never loaded.
 * It implements the 74 GLFW functions raylib 6.0 imports (`nm -D
 * --undefined-only libraylib.so`); input, monitors and cursors are inert.
 *
 * BURL_EGL_DEVICE picks the device: "hardware" (the default) takes the
 * first device that is not Mesa's software one, "software" takes Mesa's
 * software device. When the asked-for kind is not there it exits 1 and
 * lists what was, rather than falling back: a bench that silently ran on
 * the wrong device would report a number about the wrong thing. The
 * device it chose is printed to stderr, and raylib's own INFO lines print
 * GL_VENDOR and GL_RENDERER.
 *
 * Only the bench uses this; burl-ui always links the real GLFW. */

#define _POSIX_C_SOURCE 199309L
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define GLFW_CONTEXT_VERSION_MAJOR 0x00022002
#define GLFW_CONTEXT_VERSION_MINOR 0x00022003
#define GLFW_OPENGL_FORWARD_COMPAT 0x00022006
#define GLFW_OPENGL_PROFILE 0x00022008
#define GLFW_OPENGL_CORE_PROFILE 0x00032001
#define GLFW_FOCUSED 0x00020001
#define GLFW_VISIBLE 0x00020004
#define GLFW_PLATFORM_X11 0x00060004

typedef struct { int width, height, redBits, greenBits, blueBits, refreshRate; } GLFWvidmode;
typedef struct { float axes[6]; unsigned char buttons[15]; } GLFWgamepadstate;
typedef void (*cb)(void);

typedef struct {
  int width, height;
  EGLSurface surface;
  EGLContext context;
} Window;

static EGLDisplay display = EGL_NO_DISPLAY;
static EGLConfig config;
static int hint_major = 3, hint_minor = 3, hint_core = 1, hint_forward = 0;
static struct timespec started;
static int monitor_token;
static void *monitors[1] = { &monitor_token };
static GLFWvidmode mode = { 1920, 1080, 8, 8, 8, 60 };
static int cursor_token;

static void die(const char *what) {
  fprintf(stderr, "glfw-egl-headless: %s (EGL error 0x%x)\n", what, eglGetError());
  exit(1);
}

static int has(const char *list, const char *name) {
  if (!list) return 0;
  size_t n = strlen(name);
  for (const char *p = list; (p = strstr(p, name)); p += n)
    if ((p == list || p[-1] == ' ') && (p[n] == ' ' || p[n] == '\0')) return 1;
  return 0;
}

/* Opens the display on the device BURL_EGL_DEVICE names. */
static void open_display(void) {
  const char *want = getenv("BURL_EGL_DEVICE");
  int software = want && strcmp(want, "software") == 0;
  if (want && !software && strcmp(want, "hardware") != 0) {
    fprintf(stderr, "glfw-egl-headless: BURL_EGL_DEVICE is %s; it takes hardware or software\n", want);
    exit(1);
  }
  const char *client = eglQueryString(EGL_NO_DISPLAY, EGL_EXTENSIONS);
  if (!(has(client, "EGL_EXT_device_enumeration") || has(client, "EGL_EXT_device_base")) ||
      !has(client, "EGL_EXT_platform_device")) {
    fprintf(stderr, "glfw-egl-headless: EGL lacks device enumeration or the device platform; client extensions: %s\n",
            client ? client : "(none)");
    exit(1);
  }
  PFNEGLQUERYDEVICESEXTPROC query_devices = (PFNEGLQUERYDEVICESEXTPROC)eglGetProcAddress("eglQueryDevicesEXT");
  PFNEGLQUERYDEVICESTRINGEXTPROC device_string =
      (PFNEGLQUERYDEVICESTRINGEXTPROC)eglGetProcAddress("eglQueryDeviceStringEXT");
  PFNEGLGETPLATFORMDISPLAYEXTPROC platform_display =
      (PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
  if (!query_devices || !device_string || !platform_display) die("the device entry points are missing");

  EGLDeviceEXT devices[16];
  EGLint count = 0;
  if (!query_devices(16, devices, &count)) die("eglQueryDevicesEXT failed");
  int chosen = -1;
  for (EGLint i = 0; i < count; i++) {
    const char *ext = device_string(devices[i], EGL_EXTENSIONS);
    int is_software = has(ext, "EGL_MESA_device_software");
    const char *drm = has(ext, "EGL_EXT_device_drm") ? device_string(devices[i], EGL_DRM_DEVICE_FILE_EXT) : NULL;
    fprintf(stderr, "glfw-egl-headless: device %d of %d: %s, drm %s, extensions: %s\n", i, count,
            is_software ? "software" : "hardware", drm ? drm : "(none)", ext ? ext : "(none)");
    if (chosen < 0 && is_software == software) chosen = i;
  }
  if (chosen < 0) {
    fprintf(stderr, "glfw-egl-headless: no %s device among the %d above\n", software ? "software" : "hardware", count);
    exit(1);
  }
  fprintf(stderr, "glfw-egl-headless: using device %d (%s)\n", chosen, software ? "software" : "hardware");
  display = platform_display(EGL_PLATFORM_DEVICE_EXT, devices[chosen], NULL);
  if (display == EGL_NO_DISPLAY) die("eglGetPlatformDisplayEXT failed");
  EGLint major, minor;
  if (!eglInitialize(display, &major, &minor)) die("eglInitialize failed");
  fprintf(stderr, "glfw-egl-headless: EGL %d.%d, vendor %s\n", major, minor, eglQueryString(display, EGL_VENDOR));
  if (!eglBindAPI(EGL_OPENGL_API)) die("eglBindAPI(EGL_OPENGL_API) failed");
  const EGLint attribs[] = { EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_BIT,
                             EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
                             EGL_DEPTH_SIZE, 24, EGL_NONE };
  EGLint found = 0;
  if (!eglChooseConfig(display, attribs, &config, 1, &found) || found < 1) die("no RGBA8 pbuffer config");
}

int glfwInit(void) {
  clock_gettime(CLOCK_MONOTONIC, &started);
  open_display();
  return 1;
}
void glfwTerminate(void) {
  if (display != EGL_NO_DISPLAY) eglTerminate(display);
  display = EGL_NO_DISPLAY;
}
void glfwInitAllocator(const void *allocator) { (void)allocator; }
int glfwGetPlatform(void) { return GLFW_PLATFORM_X11; }
int glfwGetError(const char **description) {
  if (description) *description = NULL;
  return 0;
}
cb glfwSetErrorCallback(cb f) { (void)f; return NULL; }

void glfwDefaultWindowHints(void) { hint_major = 3; hint_minor = 3; hint_core = 1; hint_forward = 0; }
void glfwWindowHint(int hint, int value) {
  switch (hint) {
    case GLFW_CONTEXT_VERSION_MAJOR: hint_major = value; break;
    case GLFW_CONTEXT_VERSION_MINOR: hint_minor = value; break;
    case GLFW_OPENGL_PROFILE: hint_core = value == GLFW_OPENGL_CORE_PROFILE; break;
    case GLFW_OPENGL_FORWARD_COMPAT: hint_forward = value; break;
    default: break;
  }
}

void *glfwCreateWindow(int width, int height, const char *title, void *monitor, void *share) {
  (void)title; (void)monitor; (void)share;
  Window *w = calloc(1, sizeof *w);
  w->width = width;
  w->height = height;
  const EGLint surface_attribs[] = { EGL_WIDTH, width, EGL_HEIGHT, height, EGL_NONE };
  w->surface = eglCreatePbufferSurface(display, config, surface_attribs);
  if (w->surface == EGL_NO_SURFACE) die("eglCreatePbufferSurface failed");
  const EGLint context_attribs[] = {
    EGL_CONTEXT_MAJOR_VERSION, hint_major, EGL_CONTEXT_MINOR_VERSION, hint_minor,
    EGL_CONTEXT_OPENGL_PROFILE_MASK,
    hint_core ? EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT : EGL_CONTEXT_OPENGL_COMPATIBILITY_PROFILE_BIT,
    EGL_CONTEXT_OPENGL_FORWARD_COMPATIBLE, hint_forward ? EGL_TRUE : EGL_FALSE, EGL_NONE };
  w->context = eglCreateContext(display, config, EGL_NO_CONTEXT, context_attribs);
  if (w->context == EGL_NO_CONTEXT) die("eglCreateContext failed");
  fprintf(stderr, "glfw-egl-headless: %dx%d pbuffer, OpenGL %d.%d %s\n", width, height, hint_major, hint_minor,
          hint_core ? "core" : "compatibility");
  return w;
}
void glfwDestroyWindow(void *window) {
  Window *w = window;
  if (!w) return;
  eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  eglDestroyContext(display, w->context);
  eglDestroySurface(display, w->surface);
  free(w);
}
void glfwMakeContextCurrent(void *window) {
  Window *w = window;
  if (!w) {
    eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    return;
  }
  if (!eglMakeCurrent(display, w->surface, w->surface, w->context)) die("eglMakeCurrent failed");
}
void glfwSwapBuffers(void *window) {
  Window *w = window;
  /* glFinish before the swap: a pbuffer's eglSwapBuffers does not wait for
     the GPU the way a window's swap does, so without it the bench's frame
     timer sees no GPU work. Measured 2026-11-28 on the desk's RTX 3060
     (driver 595.99.02): the bench's slow control moved +0.001 ms without the
     finish and +3.438 ms with it (plan 1857, GPUFINISH). */
  static void (*finish)(void);
  if (!finish) finish = (void (*)(void))eglGetProcAddress("glFinish");
  if (finish) finish();
  if (w) eglSwapBuffers(display, w->surface);
}
void glfwSwapInterval(int interval) { eglSwapInterval(display, interval); }
void *glfwGetProcAddress(const char *name) { return (void *)eglGetProcAddress(name); }
double glfwGetTime(void) {
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return (double)(now.tv_sec - started.tv_sec) + (double)(now.tv_nsec - started.tv_nsec) / 1e9;
}

void glfwGetFramebufferSize(void *window, int *width, int *height) {
  Window *w = window;
  if (width) *width = w ? w->width : 0;
  if (height) *height = w ? w->height : 0;
}
void glfwSetWindowSize(void *window, int width, int height) { (void)window; (void)width; (void)height; }
void glfwGetWindowPos(void *window, int *x, int *y) { (void)window; if (x) { *x = 0; } if (y) { *y = 0; } }
void glfwGetWindowContentScale(void *window, float *x, float *y) { (void)window; if (x) { *x = 1; } if (y) { *y = 1; } }
int glfwGetWindowAttrib(void *window, int attrib) {
  (void)window;
  return attrib == GLFW_FOCUSED || attrib == GLFW_VISIBLE;
}
void *glfwGetWindowMonitor(void *window) { (void)window; return NULL; }
int glfwWindowShouldClose(void *window) { (void)window; return 0; }
unsigned long glfwGetX11Window(void *window) { (void)window; return 0; }

void **glfwGetMonitors(int *count) { if (count) *count = 1; return monitors; }
void *glfwGetPrimaryMonitor(void) { return monitors[0]; }
const GLFWvidmode *glfwGetVideoMode(void *monitor) { (void)monitor; return &mode; }
const char *glfwGetMonitorName(void *monitor) { (void)monitor; return "headless"; }
void glfwGetMonitorPos(void *monitor, int *x, int *y) { (void)monitor; if (x) { *x = 0; } if (y) { *y = 0; } }
void glfwGetMonitorWorkarea(void *monitor, int *x, int *y, int *w, int *h) {
  (void)monitor;
  if (x) { *x = 0; }
  if (y) { *y = 0; }
  if (w) { *w = mode.width; }
  if (h) { *h = mode.height; }
}
void glfwGetMonitorPhysicalSize(void *monitor, int *w, int *h) { (void)monitor; if (w) { *w = 527; } if (h) { *h = 296; } }

void *glfwCreateStandardCursor(int shape) { (void)shape; return &cursor_token; }
void glfwSetCursor(void *window, void *cursor) { (void)window; (void)cursor; }
const char *glfwGetClipboardString(void *window) { (void)window; return NULL; }
void glfwSetClipboardString(void *window, const char *s) { (void)window; (void)s; }
const char *glfwGetKeyName(int key, int scancode) { (void)key; (void)scancode; return NULL; }
int glfwGetKeyScancode(int key) { (void)key; return -1; }
int glfwGetGamepadState(int jid, GLFWgamepadstate *state) { (void)jid; (void)state; return 0; }
const char *glfwGetJoystickName(int jid) { (void)jid; return NULL; }
int glfwJoystickPresent(int jid) { (void)jid; return 0; }
int glfwUpdateGamepadMappings(const char *s) { (void)s; return 1; }
int glfwRawMouseMotionSupported(void) { return 0; }
void glfwPollEvents(void) {}
void glfwWaitEvents(void) {}

/* Window state, input modes and callbacks: nothing to show and nothing to
 * hear from, so each is accepted and has no effect. */
#define NOOP_WINDOW(name) void name(void *window) { (void)window; }
NOOP_WINDOW(glfwFocusWindow)
NOOP_WINDOW(glfwHideWindow)
NOOP_WINDOW(glfwShowWindow)
NOOP_WINDOW(glfwIconifyWindow)
NOOP_WINDOW(glfwMaximizeWindow)
NOOP_WINDOW(glfwRestoreWindow)
void glfwSetCursorPos(void *window, double x, double y) { (void)window; (void)x; (void)y; }
void glfwSetInputMode(void *window, int mode_, int value) { (void)window; (void)mode_; (void)value; }
void glfwSetWindowAttrib(void *window, int attrib, int value) { (void)window; (void)attrib; (void)value; }
void glfwSetWindowIcon(void *window, int count, const void *images) { (void)window; (void)count; (void)images; }
void glfwSetWindowMonitor(void *window, void *monitor, int x, int y, int w, int h, int rate) {
  (void)window; (void)monitor; (void)x; (void)y; (void)w; (void)h; (void)rate;
}
void glfwSetWindowOpacity(void *window, float opacity) { (void)window; (void)opacity; }
void glfwSetWindowPos(void *window, int x, int y) { (void)window; (void)x; (void)y; }
void glfwSetWindowShouldClose(void *window, int value) { (void)window; (void)value; }
void glfwSetWindowSizeLimits(void *window, int a, int b, int c, int d) {
  (void)window; (void)a; (void)b; (void)c; (void)d;
}
void glfwSetWindowTitle(void *window, const char *title) { (void)window; (void)title; }

#define NOOP_CALLBACK(name) cb name(void *window, cb f) { (void)window; (void)f; return NULL; }
NOOP_CALLBACK(glfwSetCharCallback)
NOOP_CALLBACK(glfwSetCursorEnterCallback)
NOOP_CALLBACK(glfwSetCursorPosCallback)
NOOP_CALLBACK(glfwSetDropCallback)
NOOP_CALLBACK(glfwSetFramebufferSizeCallback)
NOOP_CALLBACK(glfwSetKeyCallback)
NOOP_CALLBACK(glfwSetMouseButtonCallback)
NOOP_CALLBACK(glfwSetScrollCallback)
NOOP_CALLBACK(glfwSetWindowContentScaleCallback)
NOOP_CALLBACK(glfwSetWindowFocusCallback)
NOOP_CALLBACK(glfwSetWindowIconifyCallback)
NOOP_CALLBACK(glfwSetWindowMaximizeCallback)
NOOP_CALLBACK(glfwSetWindowPosCallback)
NOOP_CALLBACK(glfwSetWindowSizeCallback)
cb glfwSetJoystickCallback(cb f) { (void)f; return NULL; }
