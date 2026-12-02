// Airlock: the Windows build's own test (make win64; run under Wine with make win64-test WINE=...).
//
// It loads vrclient_x64.dll the way a game's openvr_api.dll does (LoadLibrary, VRClientCoreFactory for
// "IVRClientCore_003", BIsHmdPresent before Init, Init, IsInterfaceVersionValid, GetGenericInterface, Cleanup,
// FreeLibrary) and calls the interfaces Fallout 4 VR asks for through raw vtable slots, written the way MSVC makes a
// C++ virtual call on x64: `this` first, then a struct result's address (for a method that returns a struct), then
// the arguments. mingw's own C++ calls would not do: GCC passes a method's struct result differently from MSVC, which
// is the very thing under test. The first pass uses IVRSystem_017's and IVRCompositor_021's slot numbers
// (ValveSoftware/openvr v1.0.10, headers/openvr.h, the SDK Fallout 4 VR's openvr_api.dll was built from); a second
// pass repeats the struct-result and frame-loop calls through IVRSystem_019 and IVRCompositor_022, the versions the
// game itself asks for (slot numbers from src/generated/klvr_vtables.inc). The null display drops every frame, so a
// D3D11 texture is stood in for by an object answering only GetType and GetDesc.
//
// The live control channel (KLVR_HOST_CONTROL, platform/klvr_control_win32.c) is tested twice: its parser, queue
// and timing on their own against a made-up clock (the object is linked into this exe), then end to end through the
// DLL, by appending lines to a control file while the frame loop runs and reading what the game would see.
//
//   test_win_vrclient.exe [path to vrclient_x64.dll]
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>
#include "openvr.h"
#include "../platform/klvr_control_win32.h"

static int g_pass, g_fail;
static void check(bool ok, const char *what) {
    if (ok) g_pass++;
    else { g_fail++; printf("FAIL: %s\n", what); }
}
static bool near_(float a, float b, float eps = 1e-3f) { return std::fabs(a - b) <= eps; }
template <class F> static F slot(void *obj, int n) { return (F)(*(void ***)obj)[n]; }

// The interface versions Fallout 4 VR's openvr_api.dll names, then the newer ones the game asks for at run time
// (klvr.log of sessions/f4vr-mac/20261022-160828-airlock-7-final: IVRSystem_019, IVRCompositor_022, and
// IVRRenderModels_005, already above).
static const char *const kVersions[] = {
    "IVRSystem_017", "IVRCompositor_021", "IVROverlay_016", "IVRRenderModels_005", "IVRSettings_002",
    "IVRApplications_006", "IVRChaperone_003", "IVRChaperoneSetup_005", "IVRScreenshots_001", "IVRResources_001",
    "IVRTrackedCamera_003", "IVRExtendedDisplay_001", "IVRDriverManager_001",
    "IVRSystem_019", "IVRCompositor_022",
};
enum { kSystem017 = 0, kCompositor021 = 1, kRenderModels005 = 3, kSystem019 = 13, kCompositor022 = 14 };

// A stand-in ID3D11Texture2D: IUnknown (0-2), ID3D11DeviceChild (3-6), ID3D11Resource::GetType (7), 8-9, GetDesc (10).
struct FakeDesc { UINT Width, Height, MipLevels, ArraySize, Format, Count, Quality, Usage, Bind, Cpu, Misc; };
struct FakeTexture { const void *const *vtable; int get_type_calls, get_desc_calls; };
static ULONG fake_refcount(FakeTexture *) { return 1; }
static void fake_get_type(FakeTexture *t, int *dim) { t->get_type_calls++; *dim = 3; /* TEXTURE2D */ }
static void fake_get_desc(FakeTexture *t, FakeDesc *d) {
    t->get_desc_calls++;
    *d = FakeDesc{ 4608, 1824, 1, 1, 29 /* R8G8B8A8_UNORM_SRGB */, 1, 0, 0, 0x28, 0, 0 };
}
static const void *const kFakeTextureVtable[] = {
    nullptr, (const void *)&fake_refcount, (const void *)&fake_refcount, nullptr, nullptr, nullptr, nullptr,
    (const void *)&fake_get_type, nullptr, nullptr, (const void *)&fake_get_desc,
};

// ---- the control channel on its own ------------------------------------------------------------------------------
static std::vector<std::string> g_said;
static void collect(void *, const char *line) { g_said.push_back(line); }
static bool said(const char *part) {
    for (const std::string &l : g_said)
        if (l.find(part) != std::string::npos) return true;
    return false;
}
static klvr_ctl_cmd parsed(const char *line, int expect) {
    klvr_ctl_cmd k;
    char err[200];
    int r = klvr_ctl_parse(line, &k, err, sizeof err);
    char what[300];
    snprintf(what, sizeof what, "parse \"%s\" gives %d (%s)", line, expect, r < 0 ? err : "no error");
    check(r == expect, what);
    if (r < 0 && expect < 0) check(err[0] != 0, "a parse error says why");
    return k;
}
static size_t feed(klvr_ctl *c, const char *text) { return klvr_ctl_feed(c, text, strlen(text), 0); }
static klvr_controller sample(const klvr_ctl *c, int hand, double now) {
    klvr_controller o;
    memset(&o, 0, sizeof o);
    klvr_ctl_controller(c, hand, now, &o);
    return o;
}
static void rot(const float q[4], const float v[3], float o[3]) {
    float ux = q[0], uy = q[1], uz = q[2], w = q[3];
    float tx = 2 * (uy * v[2] - uz * v[1]), ty = 2 * (uz * v[0] - ux * v[2]), tz = 2 * (ux * v[1] - uy * v[0]);
    o[0] = v[0] + w * tx + (uy * tz - uz * ty);
    o[1] = v[1] + w * ty + (uz * tx - ux * tz);
    o[2] = v[2] + w * tz + (ux * ty - uy * tx);
}
static bool vnear(const float a[3], float x, float y, float z, float eps = 1e-3f) {
    return near_(a[0], x, eps) && near_(a[1], y, eps) && near_(a[2], z, eps);
}

static void control_parser_tests() {
    klvr_ctl_cmd k;
    k = parsed("press r a", 1);
    check(k.kind == KCTL_PRESS && k.hand == 1 && k.button == KCTL_A && near_((float)k.seconds, 0.2f), "press r a: 0.2 s by default");
    k = parsed("  PRESS Left X 0.5  ", 1);
    check(k.kind == KCTL_PRESS && k.hand == 0 && k.button == KCTL_A && near_((float)k.seconds, 0.5f), "keywords in any case; x is A");
    k = parsed("hold l trigger", 1);
    check(k.kind == KCTL_PRESS && k.hand == 0 && k.button == KCTL_TRIGGER && k.seconds < 0, "hold: until released");
    k = parsed("press both y 1", 1);
    check(k.hand == -1 && k.button == KCTL_B, "both hands; y is B");
    k = parsed("press r stick 0.3", 1);
    check(k.button == KCTL_STICK, "the stick's click");
    k = parsed("press l menu", 1);
    check(k.button == KCTL_MENU, "menu");
    k = parsed("press r system 0.1", 1);
    check(k.button == KCTL_SYSTEM, "system");
    k = parsed("release r b", 1);
    check(k.kind == KCTL_RELEASE && k.hand == 1 && k.button == KCTL_B, "release r b");
    k = parsed("release all", 1);
    check(k.kind == KCTL_RELEASE && k.hand == -1 && k.button == -1, "release all");
    k = parsed("release l all", 1);
    check(k.hand == 0 && k.button == -1, "release l all");
    k = parsed("touch r stick", 1);
    check(k.kind == KCTL_TOUCH && k.seconds < 0, "touch: until released");
    k = parsed("touch r trigger 1.5", 1);
    check(k.kind == KCTL_TOUCH && near_((float)k.seconds, 1.5f), "touch for 1.5 s");
    k = parsed("stick l 0 1 2.5", 1);
    check(k.kind == KCTL_STICK_SET && k.hand == 0 && k.value[0] == 0 && k.value[1] == 1 && near_((float)k.seconds, 2.5f),
          "stick l 0 1 2.5");
    k = parsed("stick r -0.5 .25", 1);
    check(near_(k.value[0], -0.5f) && near_(k.value[1], 0.25f) && k.seconds < 0, "stick with no time: until changed");
    k = parsed("trigger r 0.5 1", 1);
    check(k.kind == KCTL_TRIGGER_SET && near_(k.value[0], 0.5f) && near_((float)k.seconds, 1), "trigger r 0.5 1");
    k = parsed("grip both 1", 1);
    check(k.kind == KCTL_GRIP_SET && k.hand == -1 && k.value[0] == 1, "grip both 1");
    k = parsed("head yaw 30 pitch -10", 1);
    check(k.kind == KCTL_HEAD && k.pose.set == (KCTL_YAW | KCTL_PITCH) && !k.pose.rel && near_(k.pose.ypr[0], 30) &&
              near_(k.pose.ypr[1], -10), "head yaw 30 pitch -10");
    k = parsed("head dyaw 15 dpos 0 0 -0.5", 1);
    check(k.pose.set == (KCTL_YAW | KCTL_POS) && k.pose.rel == (KCTL_YAW | KCTL_POS) && near_(k.pose.pos[2], -0.5f),
          "head dyaw 15 dpos 0 0 -0.5");
    k = parsed("head reset", 1);
    check(k.pose.reset && !k.pose.set, "head reset");
    k = parsed("hand r pos 0.1 -0.2 -0.4 yaw -5 pitch 10 roll 0", 1);
    check(k.kind == KCTL_HAND && k.hand == 1 && k.pose.set == (KCTL_POS | KCTL_YAW | KCTL_PITCH | KCTL_ROLL) &&
              near_(k.pose.pos[1], -0.2f) && near_(k.pose.ypr[1], 10), "hand r pos ... yaw ... pitch ... roll ...");
    k = parsed("text Nate the Great  ", 1);
    check(k.kind == KCTL_TEXT && !strcmp(k.text, "Nate the Great"), "text keeps its inner spaces");
    k = parsed("text", 1);
    check(k.kind == KCTL_TEXT && !k.text[0], "an empty text");
    k = parsed("text-cancel", 1);
    check(k.kind == KCTL_TEXT_CANCEL, "text-cancel");
    check(parsed("keyboard 1", 1).keyboard == 1 && parsed("keyboard default", 1).keyboard == 2 &&
              parsed("keyboard off", 1).keyboard == 0 && parsed("keyboard launch", 1).keyboard == -1, "keyboard modes");
    k = parsed("wait 1.5", 1);
    check(k.kind == KCTL_WAIT && near_((float)k.seconds, 1.5f), "wait 1.5");
    check(parsed("reset", 1).kind == KCTL_RESET, "reset");
    k = parsed("!clear", 1);
    check(k.kind == KCTL_CLEAR && k.immediate, "!clear");
    k = parsed("! release all", 1);
    check(k.kind == KCTL_RELEASE && k.immediate, "! release all");
    k = parsed("mark entering Vault 111", 1);
    check(k.kind == KCTL_MARK && !strcmp(k.text, "entering Vault 111"), "mark");
    parsed("# a comment", 0);
    parsed("   ", 0);
    parsed("", 0);
    // Not understood.
    parsed("presss r a", -1);
    parsed("press q a", -1);
    parsed("press r z", -1);
    parsed("press r", -1);
    parsed("press r a 0", -1);
    parsed("press r a -1", -1);
    parsed("press r a 1,5", -1);
    parsed("press r a 1 2", -1);
    parsed("press r a 4000", -1);
    parsed("hold r a 0.5", -1);
    parsed("touch r menu", -1);
    parsed("stick l 2 0", -1);
    parsed("stick l 0", -1);
    parsed("trigger r 1.5", -1);
    parsed("grip r -0.1", -1);
    parsed("head", -1);
    parsed("head yaw", -1);
    parsed("head pos 1 2", -1);
    parsed("head spin 3", -1);
    parsed("hand q yaw 3", -1);
    parsed("clear", -1);
    parsed("keyboard maybe", -1);
    parsed("mark", -1);
    parsed("!", -1);
    parsed("wait", -1);
    parsed("wait -1", -1);
    parsed("release r", -1);
    parsed("release r z", -1);
    char d[300];
    klvr_ctl_describe(&(k = parsed("press r a 0.3", 1)), d, sizeof d);
    check(!strcmp(d, "press right A for 0.30 s"), "describe: press right A for 0.30 s");
    klvr_ctl_describe(&(k = parsed("hold l b", 1)), d, sizeof d);
    check(!strcmp(d, "hold left Y until released"), "describe: hold left Y until released");
}

static void control_timing_tests() {
    static klvr_ctl c;   // large (its queue): not on the stack
    const float head[3] = { 0, 1.6f, 0 };
    klvr_ctl_init(&c, head, 0);
    g_said.clear();
    // A press: on for its time, sampled against the clock, and its end logged by the next step after it.
    check(feed(&c, "press r a 0.3\n") == 14, "a whole line is taken");
    klvr_ctl_step(&c, 100.0, 5.0, 10, collect, nullptr);
    check(said("control #1, frame 10, t 5.00 s: press right A for 0.30 s"), "the command is logged with its line, frame and time");
    klvr_controller o = sample(&c, 1, 100.1);
    check((o.buttons & KLVR_BTN_FACE_LOWER) && (o.touches & KLVR_TOUCH_FACE_LOWER), "right A pressed and touched at +0.1 s");
    check(!(sample(&c, 0, 100.1).buttons), "nothing on the left hand");
    check(!(sample(&c, 1, 100.31).buttons & KLVR_BTN_FACE_LOWER), "right A let go at +0.31 s, before any step");
    klvr_ctl_step(&c, 100.32, 5.32, 39, collect, nullptr);
    check(said("control: right A let go (its time is up), frame 39"), "the let-go is logged with its frame");
    // An unfinished line waits for its newline; blank lines and comments count as lines.
    check(feed(&c, "press r b") == 0, "an unfinished line is left in the file");
    check(feed(&c, "press r b\n\n# a comment\npress r b 1\n") == 35, "the line, a blank, a comment and a command taken");
    g_said.clear();
    klvr_ctl_step(&c, 101.0, 6.0, 100, collect, nullptr);
    check(said("control #2, frame 100") && said("control #5, frame 100"),
          "lines are numbered as in the file (blank and comment included)");
    check(c.q_count == 0 && c.run == 3, "three commands run in all");
    // wait: the lines after it run that much later.
    klvr_ctl_init(&c, head, 0);
    g_said.clear();
    feed(&c, "press r a 0.1\nwait 1\npress r b 0.1\n");
    klvr_ctl_step(&c, 200.0, 0, 1, collect, nullptr);
    check((sample(&c, 1, 200.05).buttons & KLVR_BTN_FACE_LOWER) && !(sample(&c, 1, 200.05).buttons & KLVR_BTN_FACE_UPPER),
          "before a wait: A runs, B waits");
    check(said("wait 1.00 s"), "the wait is logged");
    klvr_ctl_step(&c, 200.5, 0.5, 45, collect, nullptr);
    check(!(sample(&c, 1, 200.55).buttons & KLVR_BTN_FACE_UPPER) && c.waiting, "half way through the wait: B still waits");
    klvr_ctl_step(&c, 201.0, 1.0, 90, collect, nullptr);
    check((sample(&c, 1, 201.05).buttons & KLVR_BTN_FACE_UPPER) && !c.waiting && c.q_count == 0, "after the wait: B runs");
    // '!' lines run at once, even during a wait; !clear drops what is queued, and the wait.
    klvr_ctl_init(&c, head, 0);
    g_said.clear();
    feed(&c, "wait 5\npress r a 0.1\n!press l trigger 0.2\n");
    klvr_ctl_step(&c, 300.0, 0, 1, collect, nullptr);
    o = sample(&c, 0, 300.1);
    check((o.buttons & KLVR_BTN_TRIGGER) && o.trigger == 1 && !(sample(&c, 1, 300.1).buttons), "an immediate press runs during a wait");
    feed(&c, "!clear\n");
    klvr_ctl_step(&c, 300.2, 0.2, 18, collect, nullptr);
    check(c.q_count == 0 && !c.waiting && said("!clear: 2 queued lines dropped, and the wait"), "!clear drops the queue and the wait");
    klvr_ctl_step(&c, 306.0, 6, 540, collect, nullptr);
    check(!(sample(&c, 1, 306.0).buttons), "a cleared press never runs");
    g_said.clear();
    feed(&c, "!wait 1\n");
    klvr_ctl_step(&c, 307.0, 7, 600, collect, nullptr);
    check(said("error: a wait cannot run at once"), "!wait is refused");
    // hold and release; the stick, trigger and grip, held and timed.
    klvr_ctl_init(&c, head, 0);
    feed(&c, "hold r grip\nstick l 0 1 2\ntrigger r 0.5\n");
    klvr_ctl_step(&c, 400.0, 0, 1, collect, nullptr);
    o = sample(&c, 1, 1400.0);
    check((o.buttons & KLVR_BTN_GRIP) && o.grip == 1 && near_(o.trigger, 0.5f) && (o.touches & KLVR_TOUCH_TRIGGER) &&
              !(o.buttons & KLVR_BTN_TRIGGER), "a held grip and a half-pulled trigger (touched, not pressed)");
    o = sample(&c, 0, 401.0);
    check(o.stick[0] == 0 && o.stick[1] == 1 && (o.touches & KLVR_TOUCH_STICK), "the left stick forward");
    check(sample(&c, 0, 402.01).stick[1] == 0, "the left stick let go after 2 s");
    g_said.clear();
    feed(&c, "release r grip\ntrigger r 0\n");
    klvr_ctl_step(&c, 403.0, 3, 270, collect, nullptr);
    check(said("left stick let go (its time is up)"), "the stick's end is logged");
    o = sample(&c, 1, 403.0);
    check(!o.buttons && o.grip == 0 && o.trigger == 0 && !o.touches, "release and trigger 0 let go");
    feed(&c, "stick l 0.5 0\n");
    klvr_ctl_step(&c, 404.0, 4, 360, collect, nullptr);
    check(near_(sample(&c, 0, 1404.0).stick[0], 0.5f), "a stick with no time stays");
    feed(&c, "stick l 0 0\n");
    klvr_ctl_step(&c, 405.0, 5, 450, collect, nullptr);
    o = sample(&c, 0, 405.0);
    check(o.stick[0] == 0 && !(o.touches & KLVR_TOUCH_STICK), "stick l 0 0 lets it go");
    feed(&c, "press r stick 0.5\nstick r 0.3 0.3\nrelease r stick\n");
    klvr_ctl_step(&c, 406.0, 6, 540, collect, nullptr);
    o = sample(&c, 1, 406.1);
    check(!o.buttons && o.stick[0] == 0 && !o.touches, "release r stick: the click and the stick both let go");
    // A press of a button already pressed starts its time again.
    feed(&c, "press r a 0.2\n");
    klvr_ctl_step(&c, 407.0, 7, 630, collect, nullptr);
    feed(&c, "press r a 0.2\n");
    klvr_ctl_step(&c, 407.15, 7.15, 643, collect, nullptr);
    check(sample(&c, 1, 407.3).buttons & KLVR_BTN_FACE_LOWER, "a press again restarts its time");
    // reset: everything off, the head and hands back.
    feed(&c, "hold both trigger\nhead yaw 45 pos 1 1.7 2\nhand l pos 0 0 -0.5\ntext x\nreset\n");
    klvr_ctl_step(&c, 408.0, 8, 720, collect, nullptr);
    klvr_pose hp;
    klvr_ctl_head(&c, &hp);
    check(!sample(&c, 0, 409).buttons && !sample(&c, 1, 409).buttons && vnear(hp.p, 0, 1.6f, 0) && near_(hp.q[3], 1) &&
              near_(c.hand_p[0][2], -0.35f) && c.text_state == 0, "reset");
    // Lines not understood are logged as errors and skipped.
    g_said.clear();
    feed(&c, "presss r a\npress r a 0.1\n");
    klvr_ctl_step(&c, 410.0, 10, 900, collect, nullptr);
    check(said("error: unknown command 'presss', in \"presss r a\"") && c.errors == 1 &&
              (sample(&c, 1, 410.05).buttons & KLVR_BTN_FACE_LOWER), "an error is logged, and the next line still runs");
    // A line too long for the queue, and one too long for any read.
    std::string longline(600, 'x');
    longline += "\n";
    check(feed(&c, longline.c_str()) == longline.size(), "a long line is taken");
    g_said.clear();
    klvr_ctl_step(&c, 411.0, 11, 990, collect, nullptr);
    check(said("error: line longer than 511 bytes"), "a line longer than 511 bytes is refused");
    std::string full(16384, 'y');
    check(klvr_ctl_feed(&c, full.data(), full.size(), 1) == full.size() && c.skipping, "a read with no newline at all is skipped");
    check(feed(&c, "yyy\npress l a 0.1\n") == 18 && !c.skipping && c.q_count == 2, "skipped to its newline, then read on");
    g_said.clear();
    klvr_ctl_step(&c, 412.0, 12, 1080, collect, nullptr);
    check(said("error: line longer than 511 bytes") && (sample(&c, 0, 412.05).buttons & KLVR_BTN_FACE_LOWER),
          "the skipped line is reported, the next one runs");
    // A full queue leaves the rest in the file.
    std::string many;
    for (int i = 0; i < 200; i++) many += "mark m\n";
    size_t took = feed(&c, many.c_str());
    check(took == 7 * KCTL_QUEUE && c.q_count == KCTL_QUEUE, "a full queue takes no more lines");
    klvr_ctl_step(&c, 413.0, 13, 1170, collect, nullptr);
    check(c.q_count == 0 && feed(&c, many.c_str() + took) == many.size() - took, "and takes the rest once it has run");
    // The keyboard's answer: taken once, cut on a character.
    feed(&c, "keyboard 1\ntext Airlock\n");
    klvr_ctl_step(&c, 414.0, 14, 1260, collect, nullptr);
    char t[16];
    check(c.keyboard == 1 && klvr_ctl_text_take(&c, t, sizeof t) == 1 && !strcmp(t, "Airlock") &&
              klvr_ctl_text_take(&c, t, sizeof t) == 0, "text: answered once");
    feed(&c, "text-cancel\ntext \xc3\xa9\xc3\xa9\xc3\xa9\n");
    klvr_ctl_step(&c, 415.0, 15, 1350, collect, nullptr);
    check(klvr_ctl_text_take(&c, t, 4) == 1 && !strcmp(t, "\xc3\xa9"), "a later text replaces a cancel; cut on a character");
    feed(&c, "text-cancel\n");
    klvr_ctl_step(&c, 416.0, 16, 1440, collect, nullptr);
    check(klvr_ctl_text_take(&c, t, sizeof t) == -1, "text-cancel");
}

static void control_pose_tests() {
    static klvr_ctl c;
    const float head[3] = { 0, 1.6f, 0 };
    klvr_ctl_init(&c, head, 0);
    const float fwd[3] = { 0, 0, -1 };
    klvr_pose p;
    float f[3];
    klvr_ctl_hand(&c, 1, &p);
    check(vnear(p.p, 0.2f, 1.25f, -0.35f), "the right hand starts a forearm in front, at waist height");
    feed(&c, "head yaw 90\n");
    klvr_ctl_step(&c, 1, 0, 0, nullptr, nullptr);
    klvr_ctl_head(&c, &p);
    rot(p.q, fwd, f);
    check(vnear(f, -1, 0, 0), "head yaw 90: facing -x (turned left)");
    klvr_ctl_hand(&c, 1, &p);
    check(vnear(p.p, -0.35f, 1.25f, -0.2f), "the hands turn with the head");
    feed(&c, "head yaw 0 pitch 30\n");
    klvr_ctl_step(&c, 2, 0, 0, nullptr, nullptr);
    klvr_ctl_head(&c, &p);
    rot(p.q, fwd, f);
    check(vnear(f, 0, 0.5f, -0.866f), "head pitch 30: looking up");
    feed(&c, "head pitch 0 dyaw 170\nhead dyaw 20\n");
    klvr_ctl_step(&c, 3, 0, 0, nullptr, nullptr);
    check(near_(c.head_ypr[0], -170), "dyaw adds up and wraps to -180..180");
    feed(&c, "head reset\nhand r pos 0 0 -0.5 pitch 90\n");
    klvr_ctl_step(&c, 4, 0, 0, nullptr, nullptr);
    klvr_ctl_hand(&c, 1, &p);
    rot(p.q, fwd, f);
    check(vnear(p.p, 0, 1.6f, -0.5f) && vnear(f, 0, 1, 0), "hand r pos 0 0 -0.5 pitch 90: in front of the eyes, pointing up");
    feed(&c, "hand r reset yaw -30\nhead dpos 0 0 -1\n");
    klvr_ctl_step(&c, 5, 0, 0, nullptr, nullptr);
    klvr_ctl_hand(&c, 1, &p);
    rot(p.q, fwd, f);
    check(vnear(p.p, 0.2f, 1.25f, -1.35f) && vnear(f, 0.5f, 0, -0.866f), "hand yaw -30 points right; dpos moves the head");
    feed(&c, "head roll 90\n");
    klvr_ctl_step(&c, 6, 0, 0, nullptr, nullptr);
    klvr_ctl_head(&c, &p);
    const float up[3] = { 0, 1, 0 };
    rot(p.q, up, f);
    check(vnear(f, -1, 0, 0), "head roll 90 tips the top to the left");
}

// ---- KLVR_WIN_SERIAL_FLUSH: sixteen threads in FlushProcessWriteBuffers at once (they deadlock without it under
// CrossOver 26.3 on the Mac) ----------------------------------------------------------------------------------------
static volatile LONG g_flush_done, g_flush_calls;
static DWORD WINAPI flusher(LPVOID) {
    for (int i = 0; i < 400; i++) { FlushProcessWriteBuffers(); InterlockedIncrement(&g_flush_calls); }
    InterlockedIncrement(&g_flush_done);
    return 0;
}

// ---- the control channel through the DLL -------------------------------------------------------------------------
static char g_control_path[MAX_PATH];
static void append(const char *text) {
    FILE *f = fopen(g_control_path, "ab");
    if (f) { fputs(text, f); fclose(f); }
}

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "vrclient_x64.dll";
    control_parser_tests();
    control_timing_tests();
    control_pose_tests();
    // A scripted press (the platform's KLVR_HOST_INPUT): the left trigger, held from Init on.
    _putenv("KLVR_HOST_INPUT=0:600:l:trigger");
    _putenv("KLVR_WIN_SERIAL_FLUSH=1");
    // The live control channel: a file of our own, read by the DLL from Init on. A line already there runs first.
    char tmp[MAX_PATH];
    GetTempPathA(sizeof tmp, tmp);
    snprintf(g_control_path, sizeof g_control_path, "%sklvr_control_test_%lu.txt", tmp, GetCurrentProcessId());
    DeleteFileA(g_control_path);
    append("mark the test's control file, there before Init\n");
    char env[MAX_PATH + 32];
    snprintf(env, sizeof env, "KLVR_HOST_CONTROL=%s", g_control_path);
    _putenv(env);
    HMODULE dll = LoadLibraryA(path);
    if (!dll) { printf("FAIL: LoadLibrary(%s): error %lu\n", path, GetLastError()); return 1; }
    typedef void *(*Factory)(const char *, int *);
    Factory factory = (Factory)(void *)GetProcAddress(dll, "VRClientCoreFactory");
    check(factory != nullptr, "VRClientCoreFactory is exported");
    if (!factory) return 1;
    int rc = -1;
    check(factory("IVRClientCore_002", &rc) == nullptr && rc == vr::VRInitError_Init_InterfaceNotFound,
          "an unknown client core version is refused");
    void *core = factory("IVRClientCore_003", &rc);
    check(core != nullptr && rc == 0, "IVRClientCore_003 is served");
    if (!core) return 1;

    // IVRClientCore_003: Init, Cleanup, IsInterfaceVersionValid, GetGenericInterface, BIsHmdPresent,
    // GetEnglishStringForHmdError, GetIDForVRInitError.
    check(slot<bool (*)(void *)>(core, 4)(core), "BIsHmdPresent before Init");
    auto init = slot<vr::EVRInitError (*)(void *, vr::EVRApplicationType, const char *)>(core, 0);
    // Steam's own client is refused, as SteamVR refuses a watchdog it has disabled.
    check(init(core, vr::VRApplication_SteamWatchdog, "{\"app_key\": \"steam.client\", \"is_system_process\": true}") ==
              vr::VRInitError_Init_WatchdogDisabledInSettings, "Steam's watchdog Init is refused");
    vr::EVRInitError err = init(core, vr::VRApplication_Scene, "");
    check(err == vr::VRInitError_None, "Init(Scene)");
    {
        // KLVR_WIN_SERIAL_FLUSH: under Wine the ntdll stub now jumps into the DLL; sixteen threads flushing at once
        // all finish (without it, CrossOver 26.3 on the Mac deadlocks four or more for good).
        const unsigned char *stub = (const unsigned char *)(void *)GetProcAddress(GetModuleHandleA("ntdll.dll"), "NtFlushProcessWriteBuffers");
        bool wine = GetProcAddress(GetModuleHandleA("ntdll.dll"), "wine_get_version") != nullptr;
        if (wine) check(stub && stub[0] == 0x48 && stub[1] == 0xb8 && stub[10] == 0xff && stub[11] == 0xe0,
                        "KLVR_WIN_SERIAL_FLUSH: the ntdll stub jumps to the wrapper");
        HANDLE ts[16];
        for (int i = 0; i < 16; i++) ts[i] = CreateThread(nullptr, 0, flusher, nullptr, 0, nullptr);
        DWORD w = WaitForMultipleObjects(16, ts, TRUE, 20000);
        printf("FlushProcessWriteBuffers from 16 threads at once: %ld calls, %ld threads done%s\n", g_flush_calls,
               g_flush_done, w == WAIT_TIMEOUT ? " (STUCK)" : "");
        check(w != WAIT_TIMEOUT && g_flush_done == 16, "sixteen threads flushing at once all finish");
        for (int i = 0; i < 16; i++) CloseHandle(ts[i]);
    }
    auto valid = slot<vr::EVRInitError (*)(void *, const char *)>(core, 2);
    auto get = slot<void *(*)(void *, const char *, vr::EVRInitError *)>(core, 3);
    void *ifaces[sizeof kVersions / sizeof kVersions[0]] = {};
    for (size_t i = 0; i < sizeof kVersions / sizeof kVersions[0]; i++) {
        char what[96];
        snprintf(what, sizeof what, "IsInterfaceVersionValid(%s)", kVersions[i]);
        check(valid(core, kVersions[i]) == vr::VRInitError_None, what);
        vr::EVRInitError e = vr::VRInitError_Unknown;
        ifaces[i] = get(core, kVersions[i], &e);
        snprintf(what, sizeof what, "GetGenericInterface(%s)", kVersions[i]);
        check(ifaces[i] != nullptr && e == vr::VRInitError_None, what);
    }
    check(valid(core, "IVRNoSuchThing_001") != vr::VRInitError_None, "an unknown interface version is invalid");
    // An unknown version asked for again and again (Steam asked for IVRSteamPrivate_0xx hundreds of times a second):
    // refused each time; the log keeps 20 of the identical lines (checked against klvr.log by hand).
    bool none = true;
    for (int i = 0; i < 200; i++) { vr::EVRInitError e2; none &= get(core, "IVRSteamPrivate_031", &e2) == nullptr; }
    check(none, "an unknown interface is refused every time");
    const char *sym = slot<const char *(*)(void *, vr::EVRInitError)>(core, 6)(core, vr::VRInitError_Init_InterfaceNotFound);
    check(sym && strstr(sym, "InterfaceNotFound"), "GetIDForVRInitError");
    const char *eng = slot<const char *(*)(void *, vr::EVRInitError)>(core, 5)(core, vr::VRInitError_None);
    check(eng && *eng, "GetEnglishStringForHmdError");

    // ---- IVRSystem_017 ----
    void *sys = ifaces[kSystem017];
    if (sys) {
        uint32_t w = 0, h = 0;
        slot<void (*)(void *, uint32_t *, uint32_t *)>(sys, 0)(sys, &w, &h);
        check(w == 2304 && h == 1824, "GetRecommendedRenderTargetSize = 2304x1824 (the headset's)");
        // Slot 1, GetProjectionMatrix: a 64-byte struct result, its address after `this`.
        vr::HmdMatrix44_t m;
        memset(&m, 0x55, sizeof m);
        typedef vr::HmdMatrix44_t *(*ProjFn)(void *, vr::HmdMatrix44_t *, vr::EVREye, float, float);
        vr::HmdMatrix44_t *r = slot<ProjFn>(sys, 1)(sys, &m, vr::Eye_Left, 0.1f, 100.0f);
        check(r == &m, "GetProjectionMatrix hands back the result's address (MSVC: after `this`)");
        check(near_(m.m[0][0], 2.0f / (1.732f + 1.0f)) && near_(m.m[3][2], -1.0f) && near_(m.m[3][3], 0.0f),
              "GetProjectionMatrix values (left eye, L 1.732 R 1.000)");
        float l = 0, rr = 0, t = 0, b = 0;
        slot<void (*)(void *, vr::EVREye, float *, float *, float *, float *)>(sys, 2)(sys, vr::Eye_Left, &l, &rr, &t, &b);
        check(near_(l, -1.732f) && near_(rr, 1.0f) && near_(t, -1.192f) && near_(b, 1.0f), "GetProjectionRaw (left eye)");
        // Slot 4, GetEyeToHeadTransform: a 48-byte struct result.
        vr::HmdMatrix34_t e2h;
        memset(&e2h, 0x55, sizeof e2h);
        typedef vr::HmdMatrix34_t *(*EyeFn)(void *, vr::HmdMatrix34_t *, vr::EVREye);
        check(slot<EyeFn>(sys, 4)(sys, &e2h, vr::Eye_Right) == &e2h && near_(e2h.m[0][3], 0.0343f) &&
                  near_(e2h.m[0][0], 1.0f), "GetEyeToHeadTransform (right eye, half of 68.6 mm)");
        int32_t adapter = -1;
        slot<void (*)(void *, int32_t *)>(sys, 7)(sys, &adapter);
        check(adapter == 0, "GetDXGIOutputInfo = adapter 0");
        // Slot 13, GetSeatedZeroPoseToStandingAbsoluteTrackingPose: a struct result and no arguments.
        vr::HmdMatrix34_t seated;
        memset(&seated, 0x55, sizeof seated);
        typedef vr::HmdMatrix34_t *(*ZeroFn)(void *, vr::HmdMatrix34_t *);
        check(slot<ZeroFn>(sys, 13)(sys, &seated) == &seated && near_(seated.m[1][3], 1.6f) && near_(seated.m[1][1], 1.0f),
              "GetSeatedZeroPoseToStandingAbsoluteTrackingPose (the fixed head at 1.6 m)");
        // Slot 32, GetHiddenAreaMesh: a 16-byte struct result.
        vr::HiddenAreaMesh_t mesh;
        memset(&mesh, 0x55, sizeof mesh);
        typedef vr::HiddenAreaMesh_t *(*MeshFn)(void *, vr::HiddenAreaMesh_t *, vr::EVREye, vr::EHiddenAreaMeshType);
        check(slot<MeshFn>(sys, 32)(sys, &mesh, vr::Eye_Left, vr::k_eHiddenAreaMesh_Standard) == &mesh &&
                  mesh.pVertexData == nullptr && mesh.unTriangleCount == 0, "GetHiddenAreaMesh (none)");
        // Slot 27, GetStringTrackedDeviceProperty; slot 20, GetTrackedDeviceClass; slot 21, IsTrackedDeviceConnected.
        char buf[64] = "";
        vr::ETrackedPropertyError pe = vr::TrackedProp_UnknownProperty;
        slot<uint32_t (*)(void *, vr::TrackedDeviceIndex_t, vr::ETrackedDeviceProperty, char *, uint32_t,
                          vr::ETrackedPropertyError *)>(sys, 27)(sys, 1, vr::Prop_ControllerType_String, buf, sizeof buf, &pe);
        check(pe == vr::TrackedProp_Success && !strcmp(buf, "oculus_touch"), "left controller is an oculus_touch");
        auto cls = slot<vr::ETrackedDeviceClass (*)(void *, vr::TrackedDeviceIndex_t)>(sys, 20);
        check(cls(sys, 0) == vr::TrackedDeviceClass_HMD && cls(sys, 1) == vr::TrackedDeviceClass_Controller &&
                  cls(sys, 2) == vr::TrackedDeviceClass_Controller && cls(sys, 3) == vr::TrackedDeviceClass_Invalid,
              "an HMD and two controllers");
        auto connected = slot<bool (*)(void *, vr::TrackedDeviceIndex_t)>(sys, 21);
        check(connected(sys, 1) && connected(sys, 2), "both controllers connected");
        // Slot 33, GetControllerState: still, nothing pressed.
        vr::VRControllerState_t cs;
        memset(&cs, 0x55, sizeof cs);
        auto state = slot<bool (*)(void *, vr::TrackedDeviceIndex_t, vr::VRControllerState_t *, uint32_t)>(sys, 33);
        check(state(sys, 2, &cs, sizeof cs) && cs.ulButtonPressed == 0 && cs.rAxis[1].x == 0,
              "GetControllerState: nothing pressed on the right");
        memset(&cs, 0x55, sizeof cs);
        check(state(sys, 1, &cs, sizeof cs) && cs.ulButtonPressed == vr::ButtonMaskFromId(vr::k_EButton_Axis1) &&
                  cs.rAxis[1].x == 1.0f, "GetControllerState: the scripted left trigger (KLVR_HOST_INPUT)");
        // Slot 35, TriggerHapticPulse (an unsigned short, junk above it as MSVC may leave it).
        slot<void (*)(void *, vr::TrackedDeviceIndex_t, uint32_t, uint64_t)>(sys, 35)(sys, 1, 0, 0xdead0000ull | 500);
        // Slot 29, PollNextEvent: the three devices' activation events.
        vr::VREvent_t ev;
        int activated = 0;
        while (slot<bool (*)(void *, vr::VREvent_t *, uint32_t)>(sys, 29)(sys, &ev, sizeof ev))
            if (ev.eventType == vr::VREvent_TrackedDeviceActivated) activated++;
        check(activated == 3, "three TrackedDeviceActivated events");
    }

    // ---- IVRCompositor_021 ----
    void *comp = ifaces[kCompositor021];
    if (comp) {
        auto wait = slot<vr::EVRCompositorError (*)(void *, vr::TrackedDevicePose_t *, uint32_t, vr::TrackedDevicePose_t *,
                                                    uint32_t)>(comp, 2);
        auto submit = slot<vr::EVRCompositorError (*)(void *, vr::EVREye, const vr::Texture_t *,
                                                      const vr::VRTextureBounds_t *, vr::EVRSubmitFlags)>(comp, 5);
        vr::TrackedDevicePose_t poses[16];
        FakeTexture fake = { kFakeTextureVtable, 0, 0 };
        vr::Texture_t tex = { &fake, vr::TextureType_DirectX, vr::ColorSpace_Auto };
        vr::VRTextureBounds_t left = { 0, 0, 0.5f, 1 }, right = { 0.5f, 0, 1, 1 };
        bool ok = true;
        LARGE_INTEGER f, t0, t1;
        QueryPerformanceFrequency(&f);
        QueryPerformanceCounter(&t0);
        const int frames = 90;
        for (int i = 0; i < frames; i++) {
            ok &= wait(comp, poses, 16, nullptr, 0) == vr::VRCompositorError_None;
            ok &= submit(comp, vr::Eye_Left, &tex, &left, vr::Submit_Default) == vr::VRCompositorError_None;
            ok &= submit(comp, vr::Eye_Right, &tex, &right, vr::Submit_Default) == vr::VRCompositorError_None;
        }
        QueryPerformanceCounter(&t1);
        double secs = (double)(t1.QuadPart - t0.QuadPart) / f.QuadPart;
        printf("%d frames (WaitGetPoses, two D3D11 submits) in %.3f s: %.1f fps\n", frames, secs, frames / secs);
        check(ok, "WaitGetPoses and D3D11 Submit succeed every frame");
        check(secs > 0.85 && secs < 1.3, "frames paced at about 90 Hz");
        check(poses[0].bPoseIsValid && near_(poses[0].mDeviceToAbsoluteTracking.m[1][3], 1.6f) && poses[1].bPoseIsValid &&
                  poses[2].bPoseIsValid && !poses[3].bDeviceIsConnected, "render poses: the head at 1.6 m, two hands");
        check(fake.get_desc_calls >= 1 && fake.get_type_calls >= 1, "the D3D11 texture is described (GetType, GetDesc)");
        vr::Texture_t gl = { (void *)(uintptr_t)7, vr::TextureType_OpenGL, vr::ColorSpace_Auto };
        check(submit(comp, vr::Eye_Left, &gl, nullptr, vr::Submit_Default) == vr::VRCompositorError_None,
              "a texture of another type is accepted too");
        vr::Texture_t none = { nullptr, vr::TextureType_DirectX, vr::ColorSpace_Auto };
        check(submit(comp, vr::Eye_Left, &none, nullptr, vr::Submit_Default) == vr::VRCompositorError_InvalidTexture,
              "a null texture is refused");
        slot<void (*)(void *)>(comp, 7)(comp);   // PostPresentHandoff
        // Slots 12 and 13: FadeToColor, then GetCurrentFadeColor (a 16-byte struct result and a bool argument with
        // junk above its low byte).
        slot<void (*)(void *, float, float, float, float, float, uint64_t)>(comp, 12)(comp, 0.0f, 0.25f, 0.5f, 0.75f, 1.0f,
                                                                                      0xabcdef00ull);
        vr::HmdColor_t c;
        memset(&c, 0x55, sizeof c);
        typedef vr::HmdColor_t *(*FadeFn)(void *, vr::HmdColor_t *, uint64_t);
        check(slot<FadeFn>(comp, 13)(comp, &c, 0xabcdef00ull) == &c && near_(c.r, 0.25f) && near_(c.g, 0.5f) &&
                  near_(c.b, 0.75f) && near_(c.a, 1.0f), "GetCurrentFadeColor (struct result after `this`)");
        vr::Compositor_FrameTiming ft;
        memset(&ft, 0, sizeof ft);
        ft.m_nSize = sizeof ft;
        check(slot<bool (*)(void *, vr::Compositor_FrameTiming *, uint32_t)>(comp, 8)(comp, &ft, 0) && ft.m_nFrameIndex > 0,
              "GetFrameTiming");
    }

    // ---- IVRSystem_019, the version the game asks for: the struct-result slots again, at its own slot numbers ----
    void *sys19 = ifaces[kSystem019];
    check(sys19 != ifaces[kSystem017] || sys19 == nullptr, "IVRSystem_019 has its own table");
    if (sys19) {
        uint32_t w = 0, h = 0;
        slot<void (*)(void *, uint32_t *, uint32_t *)>(sys19, 0)(sys19, &w, &h);
        check(w == 2304 && h == 1824, "_019 slot 0, GetRecommendedRenderTargetSize");
        vr::HmdMatrix44_t m;
        memset(&m, 0x55, sizeof m);
        typedef vr::HmdMatrix44_t *(*ProjFn)(void *, vr::HmdMatrix44_t *, vr::EVREye, float, float);
        check(slot<ProjFn>(sys19, 1)(sys19, &m, vr::Eye_Right, 0.1f, 100.0f) == &m && near_(m.m[0][0], 2.0f / (1.0f + 1.732f)) &&
                  near_(m.m[3][2], -1.0f) && near_(m.m[3][3], 0.0f) && near_(m.m[2][3], -100.0f * 0.1f / (100.0f - 0.1f)),
              "_019 slot 1, GetProjectionMatrix (right eye, struct result after `this`)");
        vr::HmdMatrix34_t x;
        memset(&x, 0x55, sizeof x);
        typedef vr::HmdMatrix34_t *(*EyeFn)(void *, vr::HmdMatrix34_t *, vr::EVREye);
        check(slot<EyeFn>(sys19, 4)(sys19, &x, vr::Eye_Left) == &x && near_(x.m[0][3], -0.0343f) && near_(x.m[1][1], 1.0f),
              "_019 slot 4, GetEyeToHeadTransform (left eye)");
        typedef vr::HmdMatrix34_t *(*ZeroFn)(void *, vr::HmdMatrix34_t *);
        memset(&x, 0x55, sizeof x);
        check(slot<ZeroFn>(sys19, 13)(sys19, &x) == &x && near_(x.m[1][3], 1.6f) && near_(x.m[1][1], 1.0f),
              "_019 slot 13, GetSeatedZeroPoseToStandingAbsoluteTrackingPose");
        memset(&x, 0x55, sizeof x);
        check(slot<ZeroFn>(sys19, 14)(sys19, &x) == &x && near_(x.m[0][0], 1.0f) && near_(x.m[0][3], 0.0f) &&
                  near_(x.m[2][2], 1.0f), "_019 slot 14, GetRawZeroPoseToStandingAbsoluteTrackingPose (identity)");
        // Slot 26, GetMatrix34TrackedDeviceProperty: the result address after `this` pushes the error pointer onto the
        // stack (MSVC: rcx this, rdx result, r8 device, r9 property, then the stack).
        typedef vr::HmdMatrix34_t *(*Mat34PropFn)(void *, vr::HmdMatrix34_t *, vr::TrackedDeviceIndex_t,
                                                  vr::ETrackedDeviceProperty, vr::ETrackedPropertyError *);
        vr::ETrackedPropertyError pe = vr::TrackedProp_Success;
        memset(&x, 0x55, sizeof x);
        check(slot<Mat34PropFn>(sys19, 26)(sys19, &x, 0, vr::Prop_CameraToHeadTransform_Matrix34, &pe) == &x &&
                  pe == vr::TrackedProp_UnknownProperty && near_(x.m[0][0], 1.0f) && near_(x.m[1][3], 0.0f),
              "_019 slot 26, GetMatrix34TrackedDeviceProperty (HMD: unknown property, identity)");
        pe = vr::TrackedProp_Success;
        slot<Mat34PropFn>(sys19, 26)(sys19, &x, 9, vr::Prop_CameraToHeadTransform_Matrix34, &pe);
        check(pe == vr::TrackedProp_InvalidDevice, "_019 slot 26, GetMatrix34TrackedDeviceProperty (no such device)");
        auto cls = slot<vr::ETrackedDeviceClass (*)(void *, vr::TrackedDeviceIndex_t)>(sys19, 20);
        check(cls(sys19, 0) == vr::TrackedDeviceClass_HMD && cls(sys19, 2) == vr::TrackedDeviceClass_Controller,
              "_019 slot 20, GetTrackedDeviceClass");
        char buf[64] = "";
        pe = vr::TrackedProp_UnknownProperty;
        slot<uint32_t (*)(void *, vr::TrackedDeviceIndex_t, vr::ETrackedDeviceProperty, char *, uint32_t,
                          vr::ETrackedPropertyError *)>(sys19, 28)(sys19, 2, vr::Prop_ControllerType_String, buf, sizeof buf, &pe);
        check(pe == vr::TrackedProp_Success && !strcmp(buf, "oculus_touch"), "_019 slot 28, GetStringTrackedDeviceProperty");
        // Slot 33, GetHiddenAreaMesh (slot 32 in _017): a 16-byte struct result.
        vr::HiddenAreaMesh_t mesh;
        memset(&mesh, 0x55, sizeof mesh);
        typedef vr::HiddenAreaMesh_t *(*MeshFn)(void *, vr::HiddenAreaMesh_t *, vr::EVREye, vr::EHiddenAreaMeshType);
        check(slot<MeshFn>(sys19, 33)(sys19, &mesh, vr::Eye_Right, vr::k_eHiddenAreaMesh_Standard) == &mesh &&
                  mesh.pVertexData == nullptr && mesh.unTriangleCount == 0, "_019 slot 33, GetHiddenAreaMesh (none)");
        vr::VRControllerState_t cs;
        memset(&cs, 0x55, sizeof cs);
        check(slot<bool (*)(void *, vr::TrackedDeviceIndex_t, vr::VRControllerState_t *, uint32_t)>(sys19, 34)(
                  sys19, 2, &cs, sizeof cs) && cs.ulButtonPressed == 0, "_019 slot 34, GetControllerState");
    }

    // ---- IVRCompositor_022, the version the game asks for ----
    void *comp22 = ifaces[kCompositor022];
    if (comp22) {
        auto wait = slot<vr::EVRCompositorError (*)(void *, vr::TrackedDevicePose_t *, uint32_t, vr::TrackedDevicePose_t *,
                                                    uint32_t)>(comp22, 2);
        auto submit = slot<vr::EVRCompositorError (*)(void *, vr::EVREye, const vr::Texture_t *,
                                                      const vr::VRTextureBounds_t *, vr::EVRSubmitFlags)>(comp22, 5);
        vr::TrackedDevicePose_t poses[16];
        FakeTexture fake = { kFakeTextureVtable, 0, 0 };
        vr::Texture_t tex = { &fake, vr::TextureType_DirectX, vr::ColorSpace_Auto };
        vr::VRTextureBounds_t left = { 0, 0, 0.5f, 1 }, right = { 0.5f, 0, 1, 1 };
        bool ok = true;
        for (int i = 0; i < 10; i++) {
            ok &= wait(comp22, poses, 16, nullptr, 0) == vr::VRCompositorError_None;
            ok &= submit(comp22, vr::Eye_Left, &tex, &left, vr::Submit_Default) == vr::VRCompositorError_None;
            ok &= submit(comp22, vr::Eye_Right, &tex, &right, vr::Submit_Default) == vr::VRCompositorError_None;
        }
        check(ok && poses[0].bPoseIsValid && near_(poses[0].mDeviceToAbsoluteTracking.m[1][3], 1.6f) &&
                  fake.get_desc_calls >= 1, "_022 slots 2 and 5, WaitGetPoses and D3D11 Submit");
        slot<void (*)(void *, float, float, float, float, float, uint64_t)>(comp22, 12)(comp22, 0.0f, 0.75f, 0.5f, 0.25f,
                                                                                        0.5f, 0x12345600ull);
        vr::HmdColor_t c;
        memset(&c, 0x55, sizeof c);
        typedef vr::HmdColor_t *(*FadeFn)(void *, vr::HmdColor_t *, uint64_t);
        check(slot<FadeFn>(comp22, 13)(comp22, &c, 0x12345600ull) == &c && near_(c.r, 0.75f) && near_(c.g, 0.5f) &&
                  near_(c.b, 0.25f) && near_(c.a, 0.5f), "_022 slots 12 and 13, FadeToColor, GetCurrentFadeColor");
        vr::Compositor_FrameTiming ft;
        memset(&ft, 0, sizeof ft);
        ft.m_nSize = sizeof ft;
        check(slot<bool (*)(void *, vr::Compositor_FrameTiming *, uint32_t)>(comp22, 8)(comp22, &ft, 0) &&
                  ft.m_nFrameIndex > 0, "_022 slot 8, GetFrameTiming");
    }

    // ---- the live control channel, end to end: lines appended to the file while the frames run ----
    if (sys19 && comp22) {
        auto state = slot<bool (*)(void *, vr::TrackedDeviceIndex_t, vr::VRControllerState_t *, uint32_t)>(sys19, 34);
        auto wait = slot<vr::EVRCompositorError (*)(void *, vr::TrackedDevicePose_t *, uint32_t, vr::TrackedDevicePose_t *,
                                                    uint32_t)>(comp22, 2);
        auto poll = slot<bool (*)(void *, vr::VREvent_t *, uint32_t)>(sys19, 30);
        LARGE_INTEGER f;
        QueryPerformanceFrequency(&f);
        auto now = [&] { LARGE_INTEGER c; QueryPerformanceCounter(&c); return (double)c.QuadPart / f.QuadPart; };
        auto pressed = [&](vr::TrackedDeviceIndex_t d, vr::EVRButtonId b) {
            vr::VRControllerState_t cs;
            memset(&cs, 0, sizeof cs);
            return state(sys19, d, &cs, sizeof cs) && (cs.ulButtonPressed & vr::ButtonMaskFromId(b));
        };
        // A timed press: seen within a few of the reader's 20 ms turns, and for about its 0.3 s.
        double t0 = now(), on = 0, off = 0;
        append("press r a 0.3\n");
        while (now() - t0 < 1.0 && !on) { if (pressed(2, vr::k_EButton_A)) on = now(); Sleep(2); }
        while (on && now() - t0 < 2.0 && !off) { if (!pressed(2, vr::k_EButton_A)) off = now(); Sleep(2); }
        printf("control file: right A pressed %.0f ms after the line was appended, for %.0f ms\n", (on - t0) * 1000,
               (off - on) * 1000);
        check(on > 0 && on - t0 < 0.15, "a press appended to the control file is seen within 150 ms");
        check(off > 0 && off - on > 0.26 && off - on < 0.36, "the press lasts its 0.3 s");
        // The stick and an analog trigger, timed.
        append("stick l 0 1 0.4\ntrigger r 0.5 0.4\n");
        bool both = false;
        for (double t1 = now(); now() - t1 < 1.0 && !both; Sleep(5)) {
            vr::VRControllerState_t l, r;
            memset(&l, 0, sizeof l);
            memset(&r, 0, sizeof r);
            state(sys19, 1, &l, sizeof l);
            state(sys19, 2, &r, sizeof r);
            both = l.rAxis[0].y == 1 && near_(r.rAxis[1].x, 0.5f) && (r.ulButtonTouched & vr::ButtonMaskFromId(vr::k_EButton_Axis1)) &&
                   !(r.ulButtonPressed & vr::ButtonMaskFromId(vr::k_EButton_Axis1));
        }
        check(both, "the left stick forward and the right trigger half pulled (touched, not pressed)");
        Sleep(600);
        vr::VRControllerState_t l;
        memset(&l, 0, sizeof l);
        state(sys19, 1, &l, sizeof l);
        check(l.rAxis[0].y == 0, "the stick let go after its 0.4 s");
        // The head turned, and the right hand put in front of it: the poses the game is handed.
        append("head yaw 90\nhand r pos 0 0 -0.5\n");
        Sleep(150);
        vr::TrackedDevicePose_t poses[16];
        wait(comp22, poses, 16, nullptr, 0);
        const vr::HmdMatrix34_t &hm = poses[0].mDeviceToAbsoluteTracking, &rm = poses[2].mDeviceToAbsoluteTracking;
        check(poses[0].bPoseIsValid && near_(hm.m[0][2], 1.0f) && near_(hm.m[2][2], 0.0f) && near_(hm.m[1][3], 1.6f),
              "head yaw 90: the HMD faces -x");
        float dx = rm.m[0][3] + 0.5f, dy = rm.m[1][3] - 1.6f, dz = rm.m[2][3];
        check(poses[2].bPoseIsValid && std::sqrt(dx * dx + dy * dy + dz * dz) < 0.15f,
              "hand r pos 0 0 -0.5: the right controller half a metre in front of the turned head");
        // The SteamVR keyboard under "keyboard 1": answered by a text line given first, then by one given while it is
        // open; dismissed by text-cancel; refused again under "keyboard off".
        void *ov = ifaces[2];   // IVROverlay_016: ShowKeyboard 71 (SDK 1.x signature), GetKeyboardText 73
        if (ov) {
            typedef vr::EVROverlayError (*ShowFn)(void *, vr::EGamepadTextInputMode, vr::EGamepadTextInputLineMode,
                                                  const char *, uint32_t, const char *, uint64_t, uint64_t);
            auto show = slot<ShowFn>(ov, 71);
            auto text = slot<uint32_t (*)(void *, char *, uint32_t)>(ov, 73);
            // Keyboard events until Done or Closed (or `for` seconds): Done 1, Closed without Done -1, nothing 0.
            auto events = [&](double secs) {
                for (double t1 = now(); now() - t1 < secs; Sleep(5)) {
                    vr::VREvent_t ev;
                    bool done = false;
                    while (poll(sys19, &ev, sizeof ev)) {
                        if (ev.eventType == vr::VREvent_KeyboardDone) done = true;
                        if (ev.eventType == vr::VREvent_KeyboardClosed) return done ? 1 : -1;
                    }
                }
                return 0;
            };
            append("keyboard 1\ntext Airlock\n");
            Sleep(150);
            check(show(ov, vr::k_EGamepadTextInputModeNormal, vr::k_EGamepadTextInputLineModeSingleLine, "Name", 32, "Nate",
                       0x12345600ull, 7) == vr::VROverlayError_None, "keyboard 1: ShowKeyboard succeeds");
            char got[64] = "";
            check(events(1.0) == 1 && text(ov, got, sizeof got) && !strcmp(got, "Airlock"),
                  "a text line given first answers the keyboard at once");
            check(show(ov, vr::k_EGamepadTextInputModeNormal, vr::k_EGamepadTextInputLineModeSingleLine, "Name", 32, "Nate",
                       0, 8) == vr::VROverlayError_None, "a second keyboard");
            check(events(0.2) == 0, "with no text line, the keyboard stays open");
            append("text Bob\n");
            check(events(1.0) == 1 && text(ov, got, sizeof got) && !strcmp(got, "Bob"), "a text line answers the open keyboard");
            show(ov, vr::k_EGamepadTextInputModeNormal, vr::k_EGamepadTextInputLineModeSingleLine, "Name", 32, "Nate", 0, 9);
            append("text-cancel\n");
            check(events(1.0) == -1, "text-cancel closes it without Done");
            append("keyboard off\n");
            Sleep(150);
            check(show(ov, vr::k_EGamepadTextInputModeNormal, vr::k_EGamepadTextInputLineModeSingleLine, "Name", 32, "Nate",
                       0, 10) != vr::VROverlayError_None, "keyboard off: ShowKeyboard is the stub again");
            // A keyboard opened under "keyboard 1" is still answered after the mode changes, and still taken down.
            append("keyboard 1\n");
            Sleep(150);
            show(ov, vr::k_EGamepadTextInputModeNormal, vr::k_EGamepadTextInputLineModeSingleLine, "Name", 32, "Nate", 0, 11);
            append("keyboard default\ntext Zed\n");
            check(events(1.0) == 1 && text(ov, got, sizeof got) && !strcmp(got, "Zed"),
                  "a keyboard opened under keyboard 1 is answered after keyboard default");
            append("keyboard 1\n");
            Sleep(150);
            show(ov, vr::k_EGamepadTextInputModeNormal, vr::k_EGamepadTextInputLineModeSingleLine, "Name", 32, "Nate", 0, 12);
            append("keyboard off\n");
            Sleep(150);
            slot<void (*)(void *)>(ov, 74)(ov);   // HideKeyboard
            check(events(0.5) == -1, "HideKeyboard under keyboard off still closes a keyboard opened before");
            append("keyboard 1\n");
            Sleep(150);
            check(show(ov, vr::k_EGamepadTextInputModeNormal, vr::k_EGamepadTextInputLineModeSingleLine, "Name", 32, "Nate",
                       0, 13) == vr::VROverlayError_None, "and a new keyboard opens after it");
            append("text-cancel\nkeyboard launch\n");
            events(0.5);
        }
        // The file cut short, then replaced by another file of the same size: each is read again from its start.
        {
            FILE *f = fopen(g_control_path, "wb");
            if (f) { fputs("press r b 0.3\n", f); fclose(f); }
            bool b = false;
            for (double t1 = now(); now() - t1 < 1.0 && !b; Sleep(5)) b = pressed(2, vr::k_EButton_ApplicationMenu);
            check(b, "a control file cut short is read again from its start");
            Sleep(400);
            char other[MAX_PATH + 8];
            snprintf(other, sizeof other, "%s.new", g_control_path);
            f = fopen(other, "wb");
            if (f) { fputs("press r a 0.3\n", f); fclose(f); }
            check(MoveFileExA(other, g_control_path, MOVEFILE_REPLACE_EXISTING) != 0, "the control file replaced");
            bool a = false;
            for (double t1 = now(); now() - t1 < 1.0 && !a; Sleep(5)) a = pressed(2, vr::k_EButton_A);
            check(a, "a control file replaced by one of the same size is read from its start");
            Sleep(400);
        }
        append("reset\n");
        Sleep(150);
        wait(comp22, poses, 16, nullptr, 0);
        check(near_(poses[0].mDeviceToAbsoluteTracking.m[2][2], 1.0f), "reset: the head faces -z again");
        append("presss r a\n");   // logged as an error, nothing else
        Sleep(100);
    }

    slot<void (*)(void *)>(core, 1)(core);   // Cleanup
    check(FreeLibrary(dll) != 0, "FreeLibrary after Cleanup");
    DeleteFileA(g_control_path);
    printf("%d passed, %d failed (vrclient_x64.dll, null display, MSVC-convention calls)\n", g_pass, g_fail);
    return g_fail ? 1 : 0;
}
