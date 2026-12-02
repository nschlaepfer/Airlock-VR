// The OpenVR shim's platform in the Windows build: vrclient_x64.dll with a null display.
//
// For a Windows game run in the Mac's CrossOver (docs/FALLOUT4VR.md, section 4, steps 2 and 5): the game's own
// openvr_api.dll finds this runtime through openvrpaths.vrpath and loads <runtime>\bin\vrclient_x64.dll, whose front
// door is klvr_vrclient_win32.cpp. Nothing here shows a picture or touches the GPU, and everything stays inside the
// game's process (SteamVR's own compositor cannot start under CrossOver: it needs cross-process shared D3D11
// resources). It is Klepton's host mode (klvr_platform_klepton.c) on Windows:
//   - frames run on a timer at the display rate, 90 Hz; KLVR_HOST_FPS=N paces them at N per second while the display
//     still reports 90 Hz (the time-scaling test, step 5);
//   - the head is fixed: KLVR_HOST_HEAD="x,y,z,yaw_deg", default 0,1.6,0,0;
//   - two Touch-style controllers are connected and held still a forearm in front of the body, nothing pressed
//     (KLVR_HOST_HANDS=0 disconnects them; the controller type and identity strings are the shim's knobs), except for
//     scripted presses: KLVR_HOST_INPUT="<at s>:<for s>:<hand l|r>:<control>,..." holds a control from <at> seconds
//     after IVRClientCore::Init for <for> seconds, control one of a (A/X), b (B/Y), trigger, grip, stick (click), menu,
//     system, up, down, left, right (the stick pushed that way); e.g. "45:0.3:r:trigger" gets past a title screen's
//     "Press any button to start";
//   - KLVR_HOST_CONTROL=<Windows path of a text file>: a live control channel. From Init to Cleanup a thread reads the
//     file every 20 ms and runs each line appended to it: presses, holds and releases of any button, the sticks, analog
//     trigger and grip values, the head's pose, each controller's pose relative to the head, the SteamVR keyboard's
//     answer (with KLVR_KEYBOARD=1, or "keyboard 1" in the file), waits and marks (grammar in klvr_control_win32.c).
//     Every line run is logged with its frame number (WaitGetPoses calls so far) and the time since Init;
//   - KLVR_WIN_SERIAL_FLUSH=1: FlushProcessWriteBuffers made one caller at a time (a CrossOver workaround, below);
//   - Submit accepts every eye texture, D3D11 or any other type, and drops it (klvr_plat_presents() == 0). What the
//     game hands over is logged from the texture's own description (ID3D11Texture2D::GetDesc reads no pixels), at
//     first and whenever it changes; KLVR_WIN_TEXTURE_DESC=0 logs the type alone.
// The display's geometry is the headset's as the shim reported it on device (sessions/20261021-1849): 2304x1824 per
// eye, left-eye tangents L 1.732 R 1.000 U 1.000 D 1.192 (the right eye mirrored), 68.6 mm between the eyes.
// KLVR_EYE_SIZE="W,H", KLVR_TAN="L,R,U,D" and KLVR_IPD_M change them; the shim's KLVR_RENDER_SCALE scales the size.
//
// The log goes to stderr, which CrossOver's --cx-log puts into wine.log, and to a file: KLVR_LOG_FILE (a Windows path;
// "0" for none), or klvr.log beside this DLL. Each line carries Wine's own clock (GetTickCount64, which is what Wine's
// +timestamp channel prints) and the thread, so it lines up with wine.log. From Init to Cleanup a status line every
// 5 s counts WaitGetPoses calls, submits per eye, closed frames, haptic pulses and NOT IMPLEMENTED methods, says
// whether the game's window has the focus, and names the last error the shim logged.
#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../src/klvr_platform.h"
#include "klvr_control_win32.h"
#include "klvr_platform_win32.h"

static void plog(const char *fmt, ...) __attribute__((format(gnu_printf, 1, 2)));
static void emit(const char *line, int track);

// ---- configuration, read once -----------------------------------------------
typedef struct {
    uint32_t eye_w, eye_h;
    float    hz, host_fps;
    float    tan[2][4];
    float    ipd;
    float    head_p[3], head_q[4];
    int      hands;
    int      texture_desc;
    int      serial_flush;                // KLVR_WIN_SERIAL_FLUSH=1
    struct press { float at, len; int hand; char control[12]; } input[64];
    int      inputs;
    int      control;                     // KLVR_HOST_CONTROL names a file
    WCHAR    control_path[MAX_PATH];
} config;
static klvr_ctl g_ctl;                     // under g_ctl_lock; set up once with the configuration
static SRWLOCK g_ctl_lock = SRWLOCK_INIT;
static config g_cfg;
static INIT_ONCE g_cfg_once = INIT_ONCE_STATIC_INIT;

static BOOL CALLBACK cfg_init(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once; (void)param; (void)ctx;
    config *c = &g_cfg;
    c->eye_w = 2304; c->eye_h = 1824;
    c->hz = 90.0f;
    c->ipd = 0.0686f;
    float lt[4] = { 1.732f, 1.000f, 1.000f, 1.192f };
    const char *e;
    if ((e = getenv("KLVR_EYE_SIZE")) && *e) {
        unsigned w = 0, h = 0;
        if (sscanf(e, "%u,%u", &w, &h) == 2 && w >= 64 && h >= 64 && w <= 16384 && h <= 16384) { c->eye_w = w; c->eye_h = h; }
    }
    if ((e = getenv("KLVR_TAN")) && *e) {
        float t[4];
        if (sscanf(e, "%f,%f,%f,%f", &t[0], &t[1], &t[2], &t[3]) == 4 && t[0] > 0 && t[1] > 0 && t[2] > 0 && t[3] > 0)
            memcpy(lt, t, sizeof lt);
    }
    memcpy(c->tan[0], lt, sizeof lt);
    c->tan[1][0] = lt[1]; c->tan[1][1] = lt[0]; c->tan[1][2] = lt[2]; c->tan[1][3] = lt[3];
    if ((e = getenv("KLVR_IPD_M")) && *e) { float v = (float)atof(e); if (v > 0.03f && v < 0.1f) c->ipd = v; }
    if ((e = getenv("KLVR_HOST_FPS")) && *e) { float v = (float)atof(e); if (v >= 1 && v <= 1000) c->host_fps = v; }
    float x = 0, y = 1.6f, z = 0, yaw = 0;
    if ((e = getenv("KLVR_HOST_HEAD")) && *e) sscanf(e, "%f,%f,%f,%f", &x, &y, &z, &yaw);
    float a = yaw * 3.14159265f / 360;   // half the angle
    c->head_p[0] = x; c->head_p[1] = y; c->head_p[2] = z;
    c->head_q[0] = 0; c->head_q[1] = sinf(a); c->head_q[2] = 0; c->head_q[3] = cosf(a);
    c->hands = !((e = getenv("KLVR_HOST_HANDS")) && *e && atoi(e) == 0);
    c->texture_desc = !((e = getenv("KLVR_WIN_TEXTURE_DESC")) && *e && atoi(e) == 0);
    c->serial_flush = (e = getenv("KLVR_WIN_SERIAL_FLUSH")) && *e && atoi(e) != 0;
    for (e = getenv("KLVR_HOST_INPUT"); e && *e && c->inputs < 64;) {
        struct press *p = &c->input[c->inputs];
        char hand = 0;
        if (sscanf(e, "%f:%f:%c:%11[a-z]", &p->at, &p->len, &hand, p->control) == 4 && p->len > 0 &&
            (hand == 'l' || hand == 'r' || hand == '0' || hand == '1')) {
            p->hand = hand == 'r' || hand == '1';
            c->inputs++;
        }
        e = strchr(e, ',');
        if (e) e++;
    }
    DWORD n = GetEnvironmentVariableW(L"KLVR_HOST_CONTROL", c->control_path, MAX_PATH);
    c->control = n > 0 && n < MAX_PATH && wcscmp(c->control_path, L"0") != 0;
    if (c->control) klvr_ctl_init(&g_ctl, c->head_p, yaw);
    return TRUE;
}
static const config *cfg(void) {
    InitOnceExecuteOnce(&g_cfg_once, cfg_init, NULL, NULL);
    return &g_cfg;
}

// ---- counters for the status line ---------------------------------------------
static struct {
    uint64_t waits, submits[2], frames, haptics, unimplemented;
} g_n;
static uint64_t count(uint64_t *p) { return __atomic_add_fetch(p, 1, __ATOMIC_RELAXED); }
static uint64_t read_n(uint64_t *p) { return __atomic_load_n(p, __ATOMIC_RELAXED); }

// ---- the clock ----------------------------------------------------------------
double klvr_plat_now(void) {
    LARGE_INTEGER c, f;
    QueryPerformanceCounter(&c);
    QueryPerformanceFrequency(&f);
    return (double)c.QuadPart / (double)f.QuadPart;
}

// ---- display ------------------------------------------------------------------
void klvr_plat_display(klvr_display *out) {
    const config *c = cfg();
    memset(out, 0, sizeof *out);
    out->eye_w = c->eye_w;
    out->eye_h = c->eye_h;
    out->refresh_hz = c->hz;
    memcpy(out->tan, c->tan, sizeof out->tan);
    for (int e = 0; e < 2; e++) {
        out->eye_in_head[e].p[0] = (e ? 0.5f : -0.5f) * c->ipd;
        out->eye_in_head[e].q[3] = 1;
    }
}

// ---- frame pacing ---------------------------------------------------------------
// A plain timer on a fixed grid, as Klepton's host mode: a frame that took longer than a period starts the next one at
// once (sleeping a further period on top of a slow frame would halve the rate), and a late wake-up does not move the
// grid, so the rate stays the display's however coarse Sleep is.
static SRWLOCK g_pace_lock = SRWLOCK_INIT;
static double g_next;

double klvr_plat_wait_frame(void) {
    const config *c = cfg();
    count(&g_n.waits);
    double dt = c->host_fps > 0 ? 1.0 / c->host_fps : 1.0 / c->hz;
    AcquireSRWLockExclusive(&g_pace_lock);
    double now = klvr_plat_now();
    g_next += dt;
    if (g_next < now) g_next = now;
    double until = g_next;
    ReleaseSRWLockExclusive(&g_pace_lock);
    double left = until - now;
    if (left >= 0.0005) Sleep((DWORD)(left * 1000 + 0.5));
    return until + 1.0 / c->hz;   // shown one display period after the frame starts
}

// ---- tracking -----------------------------------------------------------------
static void qrot(const float q[4], const float v[3], float o[3]) {
    // v + 2 w (u x v) + 2 u x (u x v), u = q.xyz
    float ux = q[0], uy = q[1], uz = q[2], w = q[3];
    float tx = 2 * (uy * v[2] - uz * v[1]), ty = 2 * (uz * v[0] - ux * v[2]), tz = 2 * (ux * v[1] - uy * v[0]);
    o[0] = v[0] + w * tx + (uy * tz - uz * ty);
    o[1] = v[1] + w * ty + (uz * tx - ux * tz);
    o[2] = v[2] + w * tz + (ux * ty - uy * tx);
}

// The head where KLVR_HOST_HEAD puts it, or where the control file has moved it since.
void klvr_plat_head(double t, klvr_tracked *out) {
    (void)t;
    const config *c = cfg();
    memset(out, 0, sizeof *out);
    if (c->control) {
        AcquireSRWLockShared(&g_ctl_lock);
        klvr_ctl_head(&g_ctl, &out->pose);
        ReleaseSRWLockShared(&g_ctl_lock);
    } else {
        memcpy(out->pose.p, c->head_p, sizeof out->pose.p);
        memcpy(out->pose.q, c->head_q, sizeof out->pose.q);
    }
    out->valid = 1;
}

// Waist height, a forearm in front of the fixed head, pointing ahead (Klepton's host mode), unless the control file
// has put the hand somewhere else relative to the head. Each pose holds still between changes, so zero velocities
// are a measurement.
void klvr_plat_hand(int hand, double t, klvr_tracked *out) {
    (void)t;
    const config *c = cfg();
    memset(out, 0, sizeof *out);
    if (!c->hands) return;
    if (c->control) {
        AcquireSRWLockShared(&g_ctl_lock);
        klvr_ctl_hand(&g_ctl, hand, &out->pose);
        ReleaseSRWLockShared(&g_ctl_lock);
    } else {
        float off[3] = { hand ? 0.2f : -0.2f, -0.35f, -0.35f }, o[3];
        qrot(c->head_q, off, o);
        for (int i = 0; i < 3; i++) out->pose.p[i] = c->head_p[i] + o[i];
        memcpy(out->pose.q, c->head_q, sizeof out->pose.q);
    }
    out->valid = out->motion_known = 1;
}

// Whether one of the game's own windows has the focus. A game may ignore controller input while it is in the
// background (on the Mac: while another app is in front), so each scripted press says which it was.
static const char *foreground(void) {
    HWND w = GetForegroundWindow();
    DWORD pid = 0;
    if (w) GetWindowThreadProcessId(w, &pid);
    return !w ? "no window in front" : pid == GetCurrentProcessId() ? "the game's window in front"
                                                                    : "another process's window in front";
}

// KLVR_HOST_INPUT: the presses under way for one hand, on the clock that starts at IVRClientCore::Init. Each is
// logged once, as it starts.
static double g_started_at;   // set once by klvr_win_started, before the game polls input
static volatile LONG g_press_said[64];
static double started_at(void) { double t; __atomic_load(&g_started_at, &t, __ATOMIC_ACQUIRE); return t; }
static void scripted(int hand, klvr_controller *out) {
    const config *c = cfg();
    double t0;
    __atomic_load(&g_started_at, &t0, __ATOMIC_ACQUIRE);
    if (!c->inputs || t0 <= 0) return;
    double now = klvr_plat_now() - t0;
    for (int i = 0; i < c->inputs; i++) {
        const struct press *p = &c->input[i];
        if (p->hand != hand || now < p->at || now >= p->at + p->len) continue;
        const char *k = p->control;
        if (!strcmp(k, "a")) { out->buttons |= KLVR_BTN_FACE_LOWER; out->touches |= KLVR_TOUCH_FACE_LOWER; }
        else if (!strcmp(k, "b")) { out->buttons |= KLVR_BTN_FACE_UPPER; out->touches |= KLVR_TOUCH_FACE_UPPER; }
        else if (!strcmp(k, "trigger")) { out->buttons |= KLVR_BTN_TRIGGER; out->touches |= KLVR_TOUCH_TRIGGER; out->trigger = 1; }
        else if (!strcmp(k, "grip")) { out->buttons |= KLVR_BTN_GRIP; out->touches |= KLVR_TOUCH_GRIP; out->grip = 1; }
        else if (!strcmp(k, "stick")) { out->buttons |= KLVR_BTN_STICK; out->touches |= KLVR_TOUCH_STICK; }
        else if (!strcmp(k, "menu")) out->buttons |= KLVR_BTN_MENU;
        else if (!strcmp(k, "system")) out->buttons |= KLVR_BTN_SYSTEM;
        else if (!strcmp(k, "up")) { out->stick[1] = 1; out->touches |= KLVR_TOUCH_STICK; }
        else if (!strcmp(k, "down")) { out->stick[1] = -1; out->touches |= KLVR_TOUCH_STICK; }
        else if (!strcmp(k, "left")) { out->stick[0] = -1; out->touches |= KLVR_TOUCH_STICK; }
        else if (!strcmp(k, "right")) { out->stick[0] = 1; out->touches |= KLVR_TOUCH_STICK; }
        if (!InterlockedExchange(&g_press_said[i], 1))
            plog("host input: %s hand %s for %.2f s, %.1f s after Init (KLVR_HOST_INPUT); %s", hand ? "right" : "left", k,
                 p->len, now, foreground());
    }
}

void klvr_plat_controller(int hand, klvr_controller *out) {
    const config *c = cfg();
    memset(out, 0, sizeof *out);
    out->connected = c->hands;
    out->input_provenance.source_kind = KLVR_INPUT_SOURCE_HOST_UNATTRIBUTED;
    if (!out->connected) return;
    scripted(hand, out);
    if (c->control) {
        double now = klvr_plat_now();
        AcquireSRWLockShared(&g_ctl_lock);
        klvr_ctl_controller(&g_ctl, hand, now, out);
        ReleaseSRWLockShared(&g_ctl_lock);
    }
}

int klvr_plat_hand_skeleton(int hand, double t, klvr_hand_skeleton *out) {
    (void)hand; (void)t;
    memset(out, 0, sizeof *out);
    return 0;   // controllers only
}

int klvr_plat_optical_context(int hand, uint64_t *interruption) {
    (void)hand;
    if (interruption) *interruption = 0;
    return 0;
}

void klvr_plat_haptic(int hand, float amplitude, float frequency, float seconds) {
    (void)hand; (void)amplitude; (void)frequency; (void)seconds;
    count(&g_n.haptics);
}
void klvr_plat_gpu_gate_wait(void) {}

// ---- frames: none shown -----------------------------------------------------------
int klvr_plat_presents(void) { return 0; }
float klvr_plat_gpu_ms(uint32_t frames_ago, float *compositor) { (void)frames_ago; if (compositor) *compositor = 0; return 0; }
void klvr_plat_frame_closed(void) {}
float klvr_plat_gpu_report_scale(void) { return 1.0f; }
int klvr_plat_mem_free_mb(void) { const char *e = getenv("KLVR_RAISE_MEM_TEST_MB"); return e && *e ? atoi(e) : -1; }
void klvr_plat_async_frames(void) {}
int klvr_plat_stage_count(void) { return 3; }
static int g_stage;
int klvr_plat_begin_stage(void) {
    int s = __atomic_fetch_add(&g_stage, 1, __ATOMIC_RELAXED);
    return (s % 3 + 3) % 3;
}
uint64_t klvr_plat_eye_image(int stage, int eye, uint32_t w, uint32_t h, int srgb) {
    (void)stage; (void)eye; (void)w; (void)h; (void)srgb;
    return 0;
}
uint64_t klvr_plat_eye_depth_image(int stage, int eye, uint32_t w, uint32_t h) { (void)stage; (void)eye; (void)w; (void)h; return 0; }
uint64_t klvr_plat_eye_depth_half(int eye, uint32_t w, uint32_t h) { (void)eye; (void)w; (void)h; return 0; }
uint64_t klvr_plat_eye_depth_staging(int stage, int eye, uint64_t bytes, void **mapped) {
    (void)stage; (void)eye; (void)bytes;
    if (mapped) *mapped = NULL;
    return 0;
}
void klvr_plat_eye_depth_map(int stage, int eye, float m22, float m23, uint32_t w, uint32_t h, uint32_t pitch) {
    (void)stage; (void)eye; (void)m22; (void)m23; (void)w; (void)h; (void)pitch;
}
void klvr_plat_end_stage(int stage, const klvr_pose *head, const float tan[2][4]) {
    (void)stage; (void)head; (void)tan;
    count(&g_n.frames);
}
void *klvr_plat_vk_proc(const char *name) { (void)name; return NULL; }

// What the game submitted, at first and on every change (at most 40 lines, as the Vulkan path logs).
static const char *texture_type_name(int t) {
    switch (t) {
    case 0: return "DirectX (D3D11)";
    case 1: return "OpenGL";
    case 2: return "Vulkan";
    case 3: return "IOSurface";
    case 4: return "DirectX12";
    case 5: return "DXGISharedHandle";
    case 6: return "Metal";
    default: return "unknown";
    }
}
static const char *dxgi_name(unsigned f) {
    switch (f) {
    case 2: return "R32G32B32A32_FLOAT";
    case 10: return "R16G16B16A16_FLOAT";
    case 24: return "R10G10B10A2_UNORM";
    case 26: return "R11G11B10_FLOAT";
    case 27: return "R8G8B8A8_TYPELESS";
    case 28: return "R8G8B8A8_UNORM";
    case 29: return "R8G8B8A8_UNORM_SRGB";
    case 87: return "B8G8R8A8_UNORM";
    case 90: return "B8G8R8A8_TYPELESS";
    case 91: return "B8G8R8A8_UNORM_SRGB";
    default: return "?";
    }
}
static SRWLOCK g_tex_lock = SRWLOCK_INIT;
static char g_tex_last[400] = "none yet";

void klvr_plat_foreign_submit(int eye, int type, void *handle, const float bounds[4], uint32_t flags) {
    count(&g_n.submits[eye & 1]);
    unsigned w = 0, h = 0, fmt = 0, samples = 0, layers = 0, bind = 0;
    int described = 0;
    if (type == 0 && handle && cfg()->texture_desc) {
        // OpenVR's DirectX type is an ID3D11Texture2D. Ask the resource what it is first, so another kind of resource
        // is named rather than read through the wrong description.
        D3D11_RESOURCE_DIMENSION dim = D3D11_RESOURCE_DIMENSION_UNKNOWN;
        ID3D11Resource_GetType((ID3D11Resource *)handle, &dim);
        if (dim == D3D11_RESOURCE_DIMENSION_TEXTURE2D) {
            D3D11_TEXTURE2D_DESC d;
            memset(&d, 0, sizeof d);
            ID3D11Texture2D_GetDesc((ID3D11Texture2D *)handle, &d);
            w = d.Width; h = d.Height; fmt = (unsigned)d.Format; samples = d.SampleDesc.Count;
            layers = d.ArraySize; bind = d.BindFlags;
            described = 1;
        } else {
            fmt = (unsigned)dim;   // reported as the dimension below
        }
    }
    char line[400];
    if (described)
        snprintf(line, sizeof line, "%s %ux%u %s (%u) samples %u layers %u bind %#x", texture_type_name(type), w, h,
                 dxgi_name(fmt), fmt, samples, layers, bind);
    else if (type == 0 && handle && cfg()->texture_desc)
        snprintf(line, sizeof line, "%s, a resource of dimension %u (not a 2D texture)", texture_type_name(type), fmt);
    else
        snprintf(line, sizeof line, "%s (type %d)", texture_type_name(type), type);
    static int said;
    static char last[2][600];
    AcquireSRWLockExclusive(&g_tex_lock);
    char full[600];
    snprintf(full, sizeof full, "%s bounds u %.3f..%.3f v %.3f..%.3f flags %#x", line, bounds[0], bounds[2],
             bounds[1], bounds[3], (unsigned)flags);
    int changed = strcmp(full, last[eye & 1]) != 0;
    if (changed) snprintf(last[eye & 1], sizeof last[eye & 1], "%s", full);
    snprintf(g_tex_last, sizeof g_tex_last, "%s", line);
    int say = changed && said < 40;
    if (say) said++;
    ReleaseSRWLockExclusive(&g_tex_lock);
    if (say) plog("Submit %s: accepted and dropped (null display): %s", eye ? "right" : "left", full);
}

// ---- text entry: the control file's answer --------------------------------------------
// With a control file (KLVR_HOST_CONTROL), KLVR_KEYBOARD=1 keeps the game's keyboard open until a "text <answer>"
// line arrives (or "text-cancel"); a text line sent before the keyboard opens answers the next one at once. Without
// one there is no text entry, and the shim answers with the game's own text, as KLVR_KEYBOARD=default does.
static int g_ctl_text_open, g_ctl_text_secret;   // under g_ctl_lock

int klvr_plat_text_begin(const klvr_text_request *r) {
    if (!cfg()->control) return 0;
    AcquireSRWLockExclusive(&g_ctl_lock);
    g_ctl_text_open = 1;
    g_ctl_text_secret = r->input_mode == 1;
    int ready = g_ctl.text_state;
    ReleaseSRWLockExclusive(&g_ctl_lock);
    char most[32] = "any number of";
    if (r->char_max) snprintf(most, sizeof most, "up to %u", r->char_max);
    plog("SteamVR keyboard open (frame %llu, t %.2f s): \"%s\", %s characters, starting from \"%s\", input mode %u, "
         "line mode %u; %s", (unsigned long long)read_n(&g_n.waits), klvr_plat_now() - started_at(), r->description, most,
         r->input_mode == 1 ? "(a password)" : r->existing, r->input_mode, r->line_mode,
         ready > 0 ? "answered with the text the control file gave already"
         : ready < 0 ? "dismissed, as the control file said already"
                     : "waiting for a \"text <answer>\" line in the control file (KLVR_HOST_CONTROL)");
    return 1;
}

int klvr_plat_text_poll(char *out, uint32_t size) {
    if (!cfg()->control) { if (out && size) out[0] = 0; return -1; }
    AcquireSRWLockExclusive(&g_ctl_lock);
    int r = klvr_ctl_text_take(&g_ctl, out, size);
    int secret = g_ctl_text_secret;
    if (r) g_ctl_text_open = 0;
    ReleaseSRWLockExclusive(&g_ctl_lock);
    if (r > 0)
        plog("SteamVR keyboard answered from the control file (frame %llu, t %.2f s): \"%s\"",
             (unsigned long long)read_n(&g_n.waits), klvr_plat_now() - started_at(), secret ? "(a password)" : out);
    else if (r < 0)
        plog("SteamVR keyboard dismissed from the control file (frame %llu, t %.2f s)", (unsigned long long)read_n(&g_n.waits),
             klvr_plat_now() - started_at());
    return r;
}

void klvr_plat_text_end(void) {
    if (!cfg()->control) return;
    AcquireSRWLockExclusive(&g_ctl_lock);
    int was = g_ctl_text_open;
    g_ctl_text_open = 0;
    ReleaseSRWLockExclusive(&g_ctl_lock);
    if (was) plog("SteamVR keyboard taken down by the game (HideKeyboard) before an answer came");
}

// The control file's "keyboard off|default|1|launch", which the shim's keyboard asks on each call.
int klvr_plat_keyboard_mode(void) {
    if (!cfg()->control) return -1;
    AcquireSRWLockShared(&g_ctl_lock);
    int k = g_ctl.keyboard;
    ReleaseSRWLockShared(&g_ctl_lock);
    return k;
}

int klvr_plat_app_focus(void) { return KLVR_APP_FOREGROUND; }
void klvr_plat_quit_acknowledged(void) { plog("the game acknowledged VREvent_Quit"); }
void klvr_plat_quit_prompting(void) { plog("the game answered VREvent_Quit by asking the user first"); }

// klvr_input.cpp names an optional guest-stack printer that only Klepton defines.
void kl_fault_print_frames(FILE *f, void *fp);
void kl_fault_print_frames(FILE *f, void *fp) { (void)f; (void)fp; }

// ---- the log ----------------------------------------------------------------------
static SRWLOCK g_log_lock = SRWLOCK_INIT;
static HANDLE g_log_file = INVALID_HANDLE_VALUE;
static int g_log_opened;
static char g_last_error[256] = "none";
static double g_last_error_at;

static HMODULE this_module(void) {
    HMODULE m = NULL;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                       (LPCWSTR)(void *)&klvr_plat_log, &m);
    return m;
}

// Under g_log_lock.
static void open_log_file(void) {
    g_log_opened = 1;
    WCHAR path[MAX_PATH + 16];
    DWORD n = GetEnvironmentVariableW(L"KLVR_LOG_FILE", path, MAX_PATH);
    if (n > 0 && n < MAX_PATH) {
        if (!wcscmp(path, L"0")) return;
    } else {
        n = GetModuleFileNameW(this_module(), path, MAX_PATH);
        if (n == 0 || n >= MAX_PATH) return;
        WCHAR *slash = wcsrchr(path, L'\\');
        if (!slash) return;
        wcscpy(slash + 1, L"klvr.log");
    }
    g_log_file = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL,
                             OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
}

// The same line at most kRepeatsLogged times (the shim logs some answers on every call: Steam's own client asked for
// an unknown IVRSteamPrivate version hundreds of times a second); the rest are counted for the status line. Under
// g_log_lock; lines are told apart by a 64-bit hash, in a table that stops taking new lines when full.
enum { kRepeatsLogged = 20, kRepeatSlots = 4096 };
static struct { uint64_t hash; uint32_t seen; } g_repeat[kRepeatSlots];
static int g_repeat_used;
static uint64_t g_repeats_dropped;
static int repeat_drop(const char *line) {
    uint64_t h = 1469598103934665603ULL;   // FNV-1a
    for (const unsigned char *c = (const unsigned char *)line; *c; c++) h = (h ^ *c) * 1099511628211ULL;
    if (!h) h = 1;
    for (int i = 0, k = (int)(h % kRepeatSlots); i < kRepeatSlots; i++, k = (k + 1) % kRepeatSlots) {
        if (g_repeat[k].hash == h) {
            if (g_repeat[k].seen >= kRepeatsLogged) { g_repeats_dropped++; return 1; }
            g_repeat[k].seen++;
            return 0;
        }
        if (!g_repeat[k].hash) {
            if (g_repeat_used >= kRepeatSlots / 2) return 0;   // full enough: log it, untracked
            g_repeat[k].hash = h; g_repeat[k].seen = 1; g_repeat_used++;
            return 0;
        }
    }
    return 0;
}

static void emit(const char *line, int track) {
    char buf[1600];
    ULONGLONG ms = GetTickCount64();
    int n = snprintf(buf, sizeof buf, "[klvr %llu.%03llu %04lx] %s\n", ms / 1000, ms % 1000, GetCurrentThreadId(), line);
    if (n < 0) return;
    if (n >= (int)sizeof buf) { n = sizeof buf - 1; buf[n - 1] = '\n'; }
    AcquireSRWLockExclusive(&g_log_lock);
    if (track && repeat_drop(line)) { ReleaseSRWLockExclusive(&g_log_lock); return; }
    if (track) {
        if (strstr(line, "NOT IMPLEMENTED")) count(&g_n.unimplemented);
        if (strstr(line, "NOT IMPLEMENTED") || strstr(line, "unknown version") || strstr(line, "not served") ||
            strstr(line, "= false") || strstr(line, "rror") || strstr(line, "FAIL")) {
            snprintf(g_last_error, sizeof g_last_error, "%s", line);
            g_last_error_at = klvr_plat_now();
        }
    }
    HANDLE err = GetStdHandle(STD_ERROR_HANDLE);
    DWORD wrote;
    if (err && err != INVALID_HANDLE_VALUE) WriteFile(err, buf, (DWORD)n, &wrote, NULL);
    if (!g_log_opened) open_log_file();
    if (g_log_file != INVALID_HANDLE_VALUE) WriteFile(g_log_file, buf, (DWORD)n, &wrote, NULL);
    ReleaseSRWLockExclusive(&g_log_lock);
}

void klvr_plat_log(const char *line) { emit(line, 1); }

// A line of this platform's own, in the shim's form ("[openvr] ...", as klvr::logf writes them).
static void plog(const char *fmt, ...) {
    char line[1000];
    int n = snprintf(line, sizeof line, "[openvr] ");
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(line + n, sizeof line - n, fmt, ap);
    va_end(ap);
    emit(line, 1);
}

// ---- the front door's hooks: load, Init, Cleanup, and the status line ----------------
// How many times this DLL has been loaded into this process, this time included: openvr_api loads and unloads it
// (VR_IsHmdPresent, a refused Init), and Steam's own client would try again and again. Kept in a named semaphore whose
// first handle is left open, so the count outlives each load of the DLL and ends with the process.
static long g_load_count;
static long load_count(void) {
    WCHAR name[64];
    swprintf(name, 64, L"Local\\klvr-loads-%lu", GetCurrentProcessId());
    HANDLE sem = CreateSemaphoreW(NULL, 0, 0x7fffffff, name);
    if (!sem) return 1;
    int existed = GetLastError() == ERROR_ALREADY_EXISTS;
    LONG prev = 0;
    BOOL ok = ReleaseSemaphore(sem, 1, &prev);
    if (existed) CloseHandle(sem);
    return ok ? prev + 1 : 1;
}
long klvr_win_load_count(void) { return g_load_count; }

// DllMain, DLL_PROCESS_DETACH by FreeLibrary: the log file's handle would otherwise outlive the DLL, one per load.
void klvr_win_unloading(void) {
    AcquireSRWLockExclusive(&g_log_lock);
    if (g_log_file != INVALID_HANDLE_VALUE) CloseHandle(g_log_file);
    g_log_file = INVALID_HANDLE_VALUE;
    ReleaseSRWLockExclusive(&g_log_lock);
}

void klvr_win_loaded(void *module) {
    g_load_count = load_count();
    if (g_load_count > 3) return;
    WCHAR wpath[MAX_PATH], wexe[MAX_PATH];
    char path[MAX_PATH * 3], exe[MAX_PATH * 3];
    path[0] = exe[0] = 0;
    if (GetModuleFileNameW((HMODULE)module, wpath, MAX_PATH))
        WideCharToMultiByte(CP_UTF8, 0, wpath, -1, path, sizeof path, NULL, NULL);
    if (GetModuleFileNameW(NULL, wexe, MAX_PATH)) WideCharToMultiByte(CP_UTF8, 0, wexe, -1, exe, sizeof exe, NULL, NULL);
    plog("vrclient_x64.dll (Airlock klvr, null display) loaded from %s into %s, pid %lu%s", path, exe,
         GetCurrentProcessId(), g_load_count == 3 ? " (load 3 into this process; later ones are not logged)" : "");
}

// IVRClientCore::Init from Steam's own client (VRApplication_SteamWatchdog): refused, so Steam does not take the null
// display for a running headset. Said for the first loads into the process only.
void klvr_win_refused(int application_type, const char *startup_info, const char *why) {
    if (g_load_count > 3) return;
    plog("IVRClientCore::Init(application type %d%s%s): refused, %s", application_type,
         startup_info && *startup_info ? ", " : "", startup_info ? startup_info : "", why);
}

// ---- KLVR_WIN_SERIAL_FLUSH: FlushProcessWriteBuffers, one caller at a time -----------------------------------------
// Under CrossOver 26.3 on the Mac (x86-64 code under Rosetta), four or more threads calling FlushProcessWriteBuffers at
// once deadlock inside it for good: each waits in the Mach call that stands in for the cross-processor barrier
// (task_threads, thread_get_register_pointer_values) on the others. Microsoft's Concurrency Runtime calls it from its
// worker threads, so Fallout 4 VR with Microsoft's msvcr110 (which a NEW game needs: Wine's own lacks the task
// collections) stops for good in its first load: the main thread waits on a condition variable, the workers sit in
// the flush, nothing runs (2026-10-22; a 16-thread test deadlocks after 22 calls, the same serialised makes 32000).
// With this knob, at IVRClientCore::Init ntdll!NtFlushProcessWriteBuffers (kernel32's and kernelbase's exports both
// forward to it) is turned into a jump to a wrapper that takes a lock and runs a copy of the original stub. The copy
// is only made of Wine's own 32-byte syscall stub, which uses no RIP-relative address; anything else is left alone
// and logged. The DLL is pinned while the jump points into it. Windows build only, and only when asked for.
static LONG (WINAPI *g_flush_orig)(void);
static SRWLOCK g_flush_lock = SRWLOCK_INIT;
static uint64_t g_flushes;
static LONG WINAPI serial_flush(void) {
    AcquireSRWLockExclusive(&g_flush_lock);
    LONG r = g_flush_orig();
    ReleaseSRWLockExclusive(&g_flush_lock);
    count(&g_flushes);
    return r;
}

static void serialize_flush(void) {
    static int done;
    if (done++) return;
    unsigned char *t = (unsigned char *)(void *)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtFlushProcessWriteBuffers");
    // Wine's stub: mov r10, rcx; mov eax, N; test byte [0x7ffe0308], 1; jne +3; syscall; ret; jmp +1; ret;
    // call [0x7ffe1000]; ret -- 32 bytes, all addresses absolute.
    static const unsigned char head[] = { 0x4c, 0x8b, 0xd1, 0xb8 }, mid[] = { 0xf6, 0x04, 0x25, 0x08, 0x03, 0xfe, 0x7f, 0x01 },
                               tail[] = { 0xff, 0x14, 0x25, 0x00, 0x10, 0xfe, 0x7f, 0xc3 };
    if (!t || memcmp(t, head, sizeof head) || memcmp(t + 8, mid, sizeof mid) || memcmp(t + 24, tail, sizeof tail)) {
        plog("KLVR_WIN_SERIAL_FLUSH: NtFlushProcessWriteBuffers%s is not Wine's syscall stub; left alone",
             t ? "" : " (not found)");
        return;
    }
    unsigned num;
    memcpy(&num, t + 4, sizeof num);
    unsigned char *copy = VirtualAlloc(NULL, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!copy) { plog("KLVR_WIN_SERIAL_FLUSH: no memory for the stub's copy; left alone"); return; }
    memcpy(copy, t, 32);
    DWORD old;
    if (!VirtualProtect(copy, 4096, PAGE_EXECUTE_READ, &old)) { plog("KLVR_WIN_SERIAL_FLUSH: copy not executable; left alone"); return; }
    FlushInstructionCache(GetCurrentProcess(), copy, 32);
    g_flush_orig = (LONG (WINAPI *)(void))(void *)copy;
    HMODULE self = NULL;   // the jump points into this DLL: it must never be unloaded now
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN, (LPCWSTR)(void *)&serial_flush, &self);
    unsigned char jump[12] = { 0x48, 0xb8 };   // mov rax, serial_flush; jmp rax
    uint64_t to = (uint64_t)(uintptr_t)&serial_flush;
    memcpy(jump + 2, &to, 8);
    jump[10] = 0xff;
    jump[11] = 0xe0;
    if (!VirtualProtect(t, 32, PAGE_EXECUTE_READWRITE, &old)) { plog("KLVR_WIN_SERIAL_FLUSH: stub not writable; left alone"); return; }
    memcpy(t, jump, sizeof jump);
    VirtualProtect(t, 32, old, &old);
    FlushInstructionCache(GetCurrentProcess(), t, 32);
    plog("KLVR_WIN_SERIAL_FLUSH: FlushProcessWriteBuffers now runs one caller at a time (ntdll stub at %p, syscall %#x)",
         (void *)t, num);
}

// ---- the control file (KLVR_HOST_CONTROL): read every 20 ms from Init to Cleanup ----------------------------------
// The file is opened for each read that has something new (its size, asked first, is cheap), shared for reading,
// writing and deleting, so whatever appends to it (tools/f4vr_mac_triage.sh control) never finds it locked. Lines the
// state reports while its lock is held are logged once it is let go, so the game's threads that sample the state
// never wait on a log write.
static HANDLE g_ctl_thread, g_ctl_stop;
static uint64_t g_ctl_offset;                     // the reader thread's own, as is everything below
static int g_ctl_missing_said;
enum { kCtlSaid = 192 };
static char g_ctl_said[kCtlSaid][KCTL_LOG_MAX];
static int g_ctl_said_n, g_ctl_said_lost;

static void ctl_collect(void *ctx, const char *line) {
    (void)ctx;
    if (g_ctl_said_n < kCtlSaid) snprintf(g_ctl_said[g_ctl_said_n++], KCTL_LOG_MAX, "%s", line);
    else g_ctl_said_lost++;
}

// Reading again from the start of the file (it was cut short, or replaced by another): nothing of the old one's
// unfinished line carries over.
static void ctl_restart(const char *why, uint64_t size) {
    plog("control file %s (now %llu bytes, %llu read before): read again from its start", why, (unsigned long long)size,
         (unsigned long long)g_ctl_offset);
    g_ctl_offset = 0;
    AcquireSRWLockExclusive(&g_ctl_lock);
    g_ctl.skipping = 0;
    g_ctl.lines_seen = 0;   // its lines are numbered from 1 again, as in the file
    ReleaseSRWLockExclusive(&g_ctl_lock);
}

static void ctl_read(void) {
    const config *c = cfg();
    static uint64_t seen_size, seen_time, seen_id;   // what the file was at the last look, and which file it was
    WIN32_FILE_ATTRIBUTE_DATA a;
    if (!GetFileAttributesExW(c->control_path, GetFileExInfoStandard, &a)) {
        if (!g_ctl_missing_said) { g_ctl_missing_said = 1; plog("control file not there yet; read as soon as it is"); }
        return;
    }
    uint64_t size = ((uint64_t)a.nFileSizeHigh << 32) | a.nFileSizeLow;
    uint64_t time = ((uint64_t)a.ftLastWriteTime.dwHighDateTime << 32) | a.ftLastWriteTime.dwLowDateTime;
    if (size == seen_size && time == seen_time && size == g_ctl_offset) return;   // nothing new: the common case
    if (size < g_ctl_offset) ctl_restart("is shorter than what was read", size);
    HANDLE f = CreateFileW(c->control_path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL,
                           OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (f == INVALID_HANDLE_VALUE) return;
    // A file put in the old one's place (renamed over it, say) is read from its start, whatever its size.
    BY_HANDLE_FILE_INFORMATION info;
    if (GetFileInformationByHandle(f, &info)) {
        uint64_t id = ((uint64_t)info.dwVolumeSerialNumber << 48) ^ ((uint64_t)info.nFileIndexHigh << 32) ^ info.nFileIndexLow;
        if (seen_id && id != seen_id && g_ctl_offset) ctl_restart("was replaced by another file", size);
        seen_id = id;
    }
    seen_size = size;
    seen_time = time;
    if (size == g_ctl_offset) { CloseHandle(f); return; }
    static char buf[16384];
    LARGE_INTEGER at;
    at.QuadPart = (LONGLONG)g_ctl_offset;
    uint64_t left = size - g_ctl_offset;
    DWORD want = left > sizeof buf ? (DWORD)sizeof buf : (DWORD)left, got = 0;
    if (SetFilePointerEx(f, at, NULL, FILE_BEGIN) && ReadFile(f, buf, want, &got, NULL) && got > 0) {
        AcquireSRWLockExclusive(&g_ctl_lock);
        size_t used = klvr_ctl_feed(&g_ctl, buf, got, got == sizeof buf);
        ReleaseSRWLockExclusive(&g_ctl_lock);
        g_ctl_offset += used;
    }
    CloseHandle(f);
}

static DWORD WINAPI ctl_main(LPVOID param) {
    (void)param;
    do {
        ctl_read();
        double now = klvr_plat_now();
        g_ctl_said_n = g_ctl_said_lost = 0;
        AcquireSRWLockExclusive(&g_ctl_lock);
        klvr_ctl_step(&g_ctl, now, now - started_at(), read_n(&g_n.waits), ctl_collect, NULL);
        ReleaseSRWLockExclusive(&g_ctl_lock);
        for (int i = 0; i < g_ctl_said_n; i++) plog("%s", g_ctl_said[i]);
        if (g_ctl_said_lost) plog("control: %d more lines of this step not logged", g_ctl_said_lost);
    } while (WaitForSingleObject(g_ctl_stop, 20) == WAIT_TIMEOUT);
    return 0;
}

static void ctl_start(void) {
    const config *c = cfg();
    if (!c->control || g_ctl_thread) return;
    char path[MAX_PATH * 3];
    if (!WideCharToMultiByte(CP_UTF8, 0, c->control_path, -1, path, sizeof path, NULL, NULL)) snprintf(path, sizeof path, "?");
    plog("control file %s (KLVR_HOST_CONTROL): read every 20 ms until Cleanup, from byte %llu; each line run is logged "
         "with its frame (WaitGetPoses calls so far)", path, (unsigned long long)g_ctl_offset);
    g_ctl_stop = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (g_ctl_stop) g_ctl_thread = CreateThread(NULL, 0, ctl_main, NULL, 0, NULL);
}

// A thread of this DLL's that does not end when told to (stuck in a file read, say) must not have the DLL unloaded
// under it by the FreeLibrary that follows Cleanup: the DLL is pinned for the rest of the process instead, and the
// thread's handles are left alone.
static int stop_thread(HANDLE thread, HANDLE stop, const char *what) {
    SetEvent(stop);
    if (WaitForSingleObject(thread, 10000) == WAIT_OBJECT_0) {
        CloseHandle(thread);
        CloseHandle(stop);
        return 1;
    }
    HMODULE m = NULL;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN, (LPCWSTR)(void *)&stop_thread, &m);
    plog("%s did not end within 10 s of Cleanup: this DLL stays loaded for the rest of the process", what);
    return 0;
}

static void ctl_stop(void) {
    if (!g_ctl_thread) return;
    stop_thread(g_ctl_thread, g_ctl_stop, "the control file's reader");
    g_ctl_thread = g_ctl_stop = NULL;
}

static HANDLE g_status_thread, g_status_stop;

static DWORD WINAPI status_main(LPVOID param) {
    (void)param;
    uint64_t lw = 0, ls = 0, lf = 0;
    double lt = klvr_plat_now();
    while (WaitForSingleObject(g_status_stop, 5000) == WAIT_TIMEOUT) {
        double now = klvr_plat_now(), dt = now - lt;
        uint64_t w = read_n(&g_n.waits), sl = read_n(&g_n.submits[0]), sr = read_n(&g_n.submits[1]);
        uint64_t f = read_n(&g_n.frames);
        char tex[400], err[256];
        double err_at;
        AcquireSRWLockShared(&g_tex_lock);
        snprintf(tex, sizeof tex, "%s", g_tex_last);
        ReleaseSRWLockShared(&g_tex_lock);
        uint64_t dropped;
        AcquireSRWLockShared(&g_log_lock);
        snprintf(err, sizeof err, "%s", g_last_error);
        err_at = g_last_error_at;
        dropped = g_repeats_dropped;
        ReleaseSRWLockShared(&g_log_lock);
        char ago[48] = "";
        if (err_at > 0) snprintf(ago, sizeof ago, " (%.0f s ago)", now - err_at);
        char ctl[220] = "";
        size_t cl = 0;
        if (cfg()->serial_flush && g_flush_orig)
            cl += (size_t)snprintf(ctl, sizeof ctl, " | flushes serialised %llu", (unsigned long long)read_n(&g_flushes));
        if (cfg()->control) {
            AcquireSRWLockShared(&g_ctl_lock);
            snprintf(ctl + cl, sizeof ctl - cl, " | control: %llu run, %llu not understood, %d queued%s%s",
                     (unsigned long long)g_ctl.run, (unsigned long long)g_ctl.errors, g_ctl.q_count,
                     g_ctl.waiting ? " behind a wait" : "", g_ctl_text_open ? ", the keyboard waits for text" : "");
            ReleaseSRWLockShared(&g_ctl_lock);
        }
        char line[1200];
        snprintf(line, sizeof line,
                 "[openvr] status %.0f s: WaitGetPoses %llu (+%llu, %.1f/s) | Submit L %llu R %llu (+%llu) | frames %llu "
                 "(+%llu, %.1f/s) | last texture %s | haptic pulses %llu | NOT IMPLEMENTED %llu | repeated lines not logged "
                 "%llu | %s%s | last error%s: %s",
                 now - started_at(), (unsigned long long)w, (unsigned long long)(w - lw), dt > 0 ? (w - lw) / dt : 0.0,
                 (unsigned long long)sl, (unsigned long long)sr, (unsigned long long)(sl + sr - ls),
                 (unsigned long long)f, (unsigned long long)(f - lf), dt > 0 ? (f - lf) / dt : 0.0, tex,
                 (unsigned long long)read_n(&g_n.haptics), (unsigned long long)read_n(&g_n.unimplemented),
                 (unsigned long long)dropped, foreground(), ctl, ago, err);
        emit(line, 0);
        lw = w; ls = sl + sr; lf = f; lt = now;
    }
    return 0;
}

void klvr_win_started(int application_type, const char *startup_info) {
    const config *c = cfg();
    plog("IVRClientCore::Init(application type %d%s%s): null display %ux%u per eye at %.0f Hz%s, tan L %.3f R %.3f "
         "U %.3f D %.3f, IPD %.1f mm, head (%.2f, %.2f, %.2f), controllers %s", application_type,
         startup_info && *startup_info ? ", " : "", startup_info ? startup_info : "", c->eye_w, c->eye_h, c->hz,
         c->host_fps > 0 ? " (frames paced by KLVR_HOST_FPS)" : "", c->tan[0][0], c->tan[0][1], c->tan[0][2],
         c->tan[0][3], c->ipd * 1000, c->head_p[0], c->head_p[1], c->head_p[2], c->hands ? "connected, still" : "off");
    if (c->host_fps > 0) plog("frames paced at %.1f fps (KLVR_HOST_FPS); the display reports %.0f Hz", c->host_fps, c->hz);
    for (int i = 0; i < c->inputs; i++)
        plog("host input scripted: %s hand %s at %.1f s for %.2f s (KLVR_HOST_INPUT)", c->input[i].hand ? "right" : "left",
             c->input[i].control, c->input[i].at, c->input[i].len);
    if (c->serial_flush) serialize_flush();
    if (g_status_thread) return;
    double now = klvr_plat_now();
    __atomic_store(&g_started_at, &now, __ATOMIC_RELEASE);
    g_status_stop = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (g_status_stop) g_status_thread = CreateThread(NULL, 0, status_main, NULL, 0, NULL);
    ctl_start();
}

void klvr_win_stopped(void) {
    plog("IVRClientCore::Cleanup: WaitGetPoses %llu, Submit L %llu R %llu, frames %llu",
         (unsigned long long)read_n(&g_n.waits), (unsigned long long)read_n(&g_n.submits[0]),
         (unsigned long long)read_n(&g_n.submits[1]), (unsigned long long)read_n(&g_n.frames));
    ctl_stop();
    if (!g_status_thread) return;
    stop_thread(g_status_thread, g_status_stop, "the status line's thread");
    g_status_thread = g_status_stop = NULL;
}
