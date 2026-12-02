// Airlock: "defaults unchanged" for the Fallout 4 VR shim pack (docs/FALLOUT4VR.md, step 10).
//
// Every pack item is behind a KLVR_* knob, and with none set the shim must answer Half-Life: Alyx exactly as it did
// before the pack. This test unsets every KLVR_* and KL_* variable, drives the shim through the calls the pack
// touches (device properties, events, the reported display rate, legacy input and haptics, the keyboard, focus and
// quit, the app key, Submit) and writes every answer as a line of text. The lines must equal
// fixtures/defaults_golden.txt, which this same test wrote against the shim as it was before the pack
// (airlock/winlab at 0b23199). `test_defaults --write <file>` rewrites it: only for a change that is MEANT to alter
// what Alyx sees, and say so in the commit.
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <map>
#include <string>
#include <vector>
#include "openvr.h"
#include "klvr_platform_null.h"

extern char **environ;
static std::vector<std::string> g_out;
static void out(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void out(const char *fmt, ...) {
    char line[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(line, sizeof line, fmt, ap);
    va_end(ap);
    g_out.push_back(line);
}
static std::string hex(const void *p, size_t n) {
    std::string s;
    char b[3];
    for (size_t i = 0; i < n; i++) { snprintf(b, sizeof b, "%02x", ((const unsigned char *)p)[i]); s += b; }
    return s;
}
static std::string logged() { std::string s = klvr_null.last_log; klvr_null.last_log[0] = 0; return s; }
template <class T> static T *iface(const char *version) {
    vr::EVRInitError e = vr::VRInitError_Unknown;
    void *p = vr::VR_GetGenericInterface(version, &e);
    if (!p || e != vr::VRInitError_None) { fprintf(stderr, "no %s\n", version); exit(2); }
    return (T *)p;
}
// A slot of an older interface version, called as the game's vtable call would.
template <class F> static F slot(void *obj, int n) { return (F)(*(void ***)obj)[n]; }

static void drain(vr::IVRSystem *sys, const char *when) {
    vr::VREvent_t e;
    int n = 0;
    while (sys->PollNextEvent(&e, sizeof e)) {
        out("event %s: type %u device %u age %.9g data %s", when, e.eventType, e.trackedDeviceIndex, e.eventAgeSeconds,
            hex(&e.data, sizeof e.data).c_str());
        n++;
    }
    out("events %s: %d", when, n);
}

static void properties(vr::IVRSystem *sys) {
    const vr::TrackedDeviceIndex_t devs[] = { 0, 1, 2, 3, 63, 64, vr::k_unTrackedDeviceIndexInvalid };
    for (vr::TrackedDeviceIndex_t d : devs) {
        std::map<std::string, int> quiet;   // answers that say "nothing here", counted rather than listed
        for (int p = 0; p < 11000; p++) {
            auto prop = (vr::ETrackedDeviceProperty)p;
            vr::ETrackedPropertyError e = (vr::ETrackedPropertyError)-1;
            char buf[256];
            memset(buf, 'x', sizeof buf);
            uint32_t n = sys->GetStringTrackedDeviceProperty(d, prop, buf, sizeof buf, &e);
            bool none = e == vr::TrackedProp_UnknownProperty || e == vr::TrackedProp_InvalidDevice;
            if (none && !n) quiet["string err " + std::to_string(e) + " buf0 " + std::to_string((int)buf[0])]++;
            else out("prop %u %d string err %d n %u '%s'", d, p, e, n, buf);
            e = (vr::ETrackedPropertyError)-1;
            float f = sys->GetFloatTrackedDeviceProperty(d, prop, &e);
            none = e == vr::TrackedProp_UnknownProperty || e == vr::TrackedProp_InvalidDevice;
            if (none && f == 0) quiet["float err " + std::to_string(e)]++;
            else out("prop %u %d float err %d %.9g", d, p, e, f);
            e = (vr::ETrackedPropertyError)-1;
            int32_t i = sys->GetInt32TrackedDeviceProperty(d, prop, &e);
            none = e == vr::TrackedProp_UnknownProperty || e == vr::TrackedProp_InvalidDevice;
            if (none && !i) quiet["int32 err " + std::to_string(e)]++;
            else out("prop %u %d int32 err %d %d", d, p, e, i);
            e = (vr::ETrackedPropertyError)-1;
            uint64_t u = sys->GetUint64TrackedDeviceProperty(d, prop, &e);
            none = e == vr::TrackedProp_UnknownProperty || e == vr::TrackedProp_InvalidDevice;
            if (none && !u) quiet["uint64 err " + std::to_string(e)]++;
            else out("prop %u %d uint64 err %d %llu", d, p, e, (unsigned long long)u);
            e = (vr::ETrackedPropertyError)-1;
            bool b = sys->GetBoolTrackedDeviceProperty(d, prop, &e);
            none = e == vr::TrackedProp_UnknownProperty || e == vr::TrackedProp_InvalidDevice;
            if (none && !b) quiet["bool err " + std::to_string(e)]++;
            else out("prop %u %d bool err %d %d", d, p, e, (int)b);
            e = (vr::ETrackedPropertyError)-1;
            vr::HmdMatrix34_t m = sys->GetMatrix34TrackedDeviceProperty(d, prop, &e);
            quiet["matrix err " + std::to_string(e) + " " + hex(&m, sizeof m)]++;
            e = (vr::ETrackedPropertyError)-1;
            memset(buf, 'x', sizeof buf);
            n = sys->GetArrayTrackedDeviceProperty(d, prop, 0, buf, sizeof buf, &e);
            quiet["array err " + std::to_string(e) + " n " + std::to_string(n) + " buf0 " + std::to_string((int)buf[0])]++;
        }
        for (auto &q : quiet) out("prop %u quiet: %s x%d", d, q.first.c_str(), q.second);
    }
    // The size a string getter reports does not depend on the buffer it was handed.
    const vr::ETrackedDeviceProperty strings[] = { vr::Prop_TrackingSystemName_String, vr::Prop_ModelNumber_String,
                                                   vr::Prop_SerialNumber_String, vr::Prop_ControllerType_String };
    for (vr::TrackedDeviceIndex_t d = 0; d < 3; d++)
        for (auto p : strings) {
            char small[4] = { 'x', 'x', 'x', 'x' };
            vr::ETrackedPropertyError e = (vr::ETrackedPropertyError)-1;
            uint32_t n = sys->GetStringTrackedDeviceProperty(d, p, small, sizeof small, &e);
            uint32_t n0 = sys->GetStringTrackedDeviceProperty(d, p, nullptr, 0, nullptr);
            out("small %u %d err %d n %u n0 %u %s", d, (int)p, e, n, n0, hex(small, sizeof small).c_str());
        }
    out("prop error name %s", sys->GetPropErrorNameFromEnum(vr::TrackedProp_BufferTooSmall));
}

static void devices(vr::IVRSystem *sys) {
    for (vr::TrackedDeviceIndex_t d = 0; d < 5; d++)
        out("device %u class %d connected %d role %d activity %d", d, sys->GetTrackedDeviceClass(d),
            (int)sys->IsTrackedDeviceConnected(d), sys->GetControllerRoleForTrackedDeviceIndex(d),
            sys->GetTrackedDeviceActivityLevel(d));
    for (int r = 0; r < 6; r++)
        out("role %d -> %u", r, sys->GetTrackedDeviceIndexForControllerRole((vr::ETrackedControllerRole)r));
    vr::TrackedDeviceIndex_t idx[8];
    for (int c = 0; c < 7; c++) {
        uint32_t n = sys->GetSortedTrackedDeviceIndicesOfClass((vr::ETrackedDeviceClass)c, idx, 8);
        out("class %d: %u devices, first %u", c, n, n ? idx[0] : 99);
    }
}

static void legacy_input(vr::IVRSystem *sys) {
    struct Script { uint32_t buttons, touches; float trigger, grip, sx, sy; };
    const Script scripts[] = {
        { 0, 0, 0, 0, 0, 0 },
        { KLVR_BTN_FACE_LOWER, KLVR_TOUCH_FACE_LOWER, 0.5f, 0, 0.25f, -0.5f },
        { KLVR_BTN_FACE_UPPER | KLVR_BTN_STICK, KLVR_TOUCH_STICK, 0.95f, 0.95f, -1, 1 },
        { KLVR_BTN_MENU | KLVR_BTN_SYSTEM | KLVR_BTN_TRIGGER | KLVR_BTN_GRIP, 0, 0, 0.3f, 0, 0 },
        { 0, KLVR_TOUCH_TRIGGER | KLVR_TOUCH_GRIP | KLVR_TOUCH_FACE_UPPER, 0.01f, 0, 0.001f, 0 },
    };
    for (const Script &s : scripts) {
        for (int h = 0; h < 2; h++) {
            klvr_null.ctl[h].buttons = s.buttons;
            klvr_null.ctl[h].touches = s.touches;
            klvr_null.ctl[h].trigger = s.trigger;
            klvr_null.ctl[h].grip = s.grip;
            klvr_null.ctl[h].stick[0] = s.sx;
            klvr_null.ctl[h].stick[1] = s.sy;
        }
        for (vr::TrackedDeviceIndex_t d = 0; d < 4; d++) {
            vr::VRControllerState_t st;
            memset(&st, 0xab, sizeof st);
            bool ok = sys->GetControllerState(d, &st, sizeof st);
            out("state %u ok %d %s", d, (int)ok, ok ? hex(&st, sizeof st).c_str() : "-");
            vr::TrackedDevicePose_t pose;
            memset(&pose, 0xab, sizeof pose);
            memset(&st, 0xab, sizeof st);
            ok = sys->GetControllerStateWithPose(vr::TrackingUniverseStanding, d, &st, sizeof st, &pose);
            out("state+pose %u ok %d %s %s", d, (int)ok, ok ? hex(&st, sizeof st).c_str() : "-",
                ok ? hex(&pose, sizeof pose).c_str() : "-");
        }
        vr::VRControllerState_t half;
        memset(&half, 0xab, sizeof half);
        sys->GetControllerState(2, &half, 8);   // a game built against a smaller struct
        out("state short %s", hex(&half, sizeof half).c_str());
    }
    for (int h = 0; h < 2; h++) klvr_null.ctl[h] = {}, klvr_null.ctl[h].connected = 1;
}

static void haptics(vr::IVRSystem *sys) {
    const unsigned short lengths[] = { 0, 1, 500, 2000, 3999, 4000, 65535 };
    for (vr::TrackedDeviceIndex_t d = 0; d < 4; d++)
        for (unsigned short us : lengths) {
            sys->TriggerHapticPulse(d, 0, us);
            out("pulse %u %u: counts %u %u amp %.9g %.9g freq %.9g %.9g secs %.9g %.9g", d, us, klvr_null.haptic_count[0],
                klvr_null.haptic_count[1], klvr_null.haptic_amp[0], klvr_null.haptic_amp[1], klvr_null.haptic_freq[0],
                klvr_null.haptic_freq[1], klvr_null.haptic_secs[0], klvr_null.haptic_secs[1]);
        }
    void *s19 = iface<void>("IVRSystem_019");
    slot<void (*)(void *, uint32_t, uint32_t, uint32_t)>(s19, 36)(s19, 1, 1, 0xffff0000u | 1234);
    out("pulse IVRSystem_019 left 1234: count %u amp %.9g secs %.9g", klvr_null.haptic_count[0], klvr_null.haptic_amp[0],
        klvr_null.haptic_secs[0]);
}

static void app_key() {
    auto *apps = iface<vr::IVRApplications>(vr::IVRApplications_Version);
    char buf[64];
    for (uint32_t size : { 64u, 10u, 1u }) {
        memset(buf, 'x', sizeof buf);
        int e = apps->GetApplicationKeyByProcessId(1234, buf, size);
        out("app key (%u): err %d '%.*s'", size, e, (int)strnlen(buf, sizeof buf), buf);
    }
    int e = apps->GetApplicationKeyByProcessId(0, nullptr, 0);
    out("app key (null): err %d", e);
    out("scene state %d", apps->GetSceneApplicationState());
}

static void keyboard(vr::IVRSystem *sys) {
    auto *ov = iface<vr::IVROverlay>(vr::IVROverlay_Version);
    vr::VROverlayHandle_t h = 0;
    out("keyboard overlay create %d", ov->CreateOverlay("test.keyboard", "Keyboard", &h));
    for (int round = 0; round < 2; round++) {
        logged();
        int e = ov->ShowKeyboard(vr::k_EGamepadTextInputModeNormal, vr::k_EGamepadTextInputLineModeSingleLine,
                                 vr::KeyboardFlag_Modal, "Name", 20, "Nate", 77);
        out("ShowKeyboard %d log '%s'", e, logged().c_str());
        e = ov->ShowKeyboardForOverlay(h, vr::k_EGamepadTextInputModeNormal, vr::k_EGamepadTextInputLineModeSingleLine,
                                       0, "Name", 20, "Nate", 78);
        out("ShowKeyboardForOverlay %d log '%s'", e, logged().c_str());
        char buf[16];
        memset(buf, 'x', sizeof buf);
        uint32_t n = ov->GetKeyboardText(buf, sizeof buf);
        out("GetKeyboardText %u %s log '%s'", n, hex(buf, sizeof buf).c_str(), logged().c_str());
        ov->HideKeyboard();
        out("HideKeyboard log '%s'", logged().c_str());
        vr::VREvent_t ev;
        out("overlay event %d", (int)ov->PollNextOverlayEvent(h, &ev, sizeof ev));
        drain(sys, "after keyboard");
    }
    // IVROverlay_016 (SDK 1.0.10, Fallout 4 VR's era): ShowKeyboard 71, ShowKeyboardForOverlay 72, GetKeyboardText
    // 73, HideKeyboard 74, IsDashboardVisible 65, PollNextOverlayEvent 45. bool arguments arrive with junk above.
    void *o16 = iface<void>("IVROverlay_016");
    for (int round = 0; round < 2; round++) {
        logged();
        int e = slot<int (*)(void *, int, int, const char *, uint32_t, const char *, uint32_t, uint64_t)>(o16, 71)(
            o16, 0, 0, "Name", 20, "Nate", 0xabcdef00u, 79);
        out("016 ShowKeyboard %d log '%s'", e, logged().c_str());
        e = slot<int (*)(void *, uint64_t, int, int, const char *, uint32_t, const char *, uint32_t, uint64_t)>(o16, 72)(
            o16, h, 0, 0, "Name", 20, "Nate", 1, 80);
        out("016 ShowKeyboardForOverlay %d log '%s'", e, logged().c_str());
        char buf[16];
        memset(buf, 'x', sizeof buf);
        uint32_t n = slot<uint32_t (*)(void *, char *, uint32_t)>(o16, 73)(o16, buf, sizeof buf);
        out("016 GetKeyboardText %u %s log '%s'", n, hex(buf, sizeof buf).c_str(), logged().c_str());
        slot<void (*)(void *)>(o16, 74)(o16);
        out("016 HideKeyboard log '%s'", logged().c_str());
        out("016 IsDashboardVisible %d", (int)slot<bool (*)(void *)>(o16, 65)(o16));
        vr::VREvent_t ev;
        out("016 overlay event %d", (int)slot<bool (*)(void *, uint64_t, vr::VREvent_t *, uint32_t)>(o16, 45)(o16, h, &ev, sizeof ev));
        drain(sys, "after 016 keyboard");
    }
    // SDKs before IVRSystem_011 / IVROverlay_010, whose polls take no size. IVROverlay_006: ShowKeyboard 53,
    // ShowKeyboardForOverlay 54, PollNextOverlayEvent 31. IVRSystem_009: PollNextEvent 26, PollNextEventWithPose 27.
    // IVRSystem_007: PollNextEventWithPose 28.
    void *o06 = iface<void>("IVROverlay_006"), *s09 = iface<void>("IVRSystem_009"), *s07 = iface<void>("IVRSystem_007");
    for (int round = 0; round < 2; round++) {
        logged();
        int e = slot<int (*)(void *, int, int, const char *, uint32_t, const char *, uint32_t, uint64_t)>(o06, 53)(
            o06, 0, 0, "Name", 20, "Nate", 1, 81);
        out("006 ShowKeyboard %d log '%s'", e, logged().c_str());
        e = slot<int (*)(void *, uint64_t, int, int, const char *, uint32_t, const char *, uint32_t, uint64_t)>(o06, 54)(
            o06, h, 0, 0, "Name", 20, "Nate", 1, 82);
        out("006 ShowKeyboardForOverlay %d log '%s'", e, logged().c_str());
        vr::VREvent_t ev;
        vr::TrackedDevicePose_t pose;
        bool got = slot<bool (*)(void *, uint64_t, vr::VREvent_t *)>(o06, 31)(o06, h, &ev);
        out("006 overlay event %d log '%s'", (int)got, logged().c_str());
        got = slot<bool (*)(void *, vr::VREvent_t *)>(s09, 26)(s09, &ev);
        out("009 event %d log '%s'", (int)got, logged().c_str());
        got = slot<bool (*)(void *, int, vr::VREvent_t *, vr::TrackedDevicePose_t *)>(s09, 27)(s09, 1, &ev, &pose);
        out("009 event+pose %d log '%s'", (int)got, logged().c_str());
        got = slot<bool (*)(void *, int, vr::VREvent_t *, vr::TrackedDevicePose_t *)>(s07, 28)(s07, 1, &ev, &pose);
        out("007 event+pose %d log '%s'", (int)got, logged().c_str());
        drain(sys, "after 006 keyboard");
    }
    out("keyboard overlay destroy %d", ov->DestroyOverlay(h));
}

static void focus(vr::IVRSystem *sys) {
    auto *ov = iface<vr::IVROverlay>(vr::IVROverlay_Version);
    auto *comp = iface<vr::IVRCompositor>(vr::IVRCompositor_Version);
    for (int round = 0; round < 2; round++) {
        logged();
        out("focus: input %d pause %d reduce %d drawing %d dashboard %d render %d", (int)sys->IsInputAvailable(),
            (int)sys->ShouldApplicationPause(), (int)sys->ShouldApplicationReduceRenderingWork(),
            (int)sys->IsSteamVRDrawingControllers(), (int)ov->IsDashboardVisible(), (int)comp->CanRenderScene());
        sys->AcknowledgeQuit_Exiting();
        out("AcknowledgeQuit_Exiting log '%s'", logged().c_str());
        // IVRSystem_019: IsInputAvailable 39, ShouldApplicationPause 41, AcknowledgeQuit_Exiting 45, _UserPrompt 46.
        void *s19 = iface<void>("IVRSystem_019");
        out("019 input %d pause %d", (int)slot<bool (*)(void *)>(s19, 39)(s19), (int)slot<bool (*)(void *)>(s19, 41)(s19));
        slot<void (*)(void *)>(s19, 45)(s19);
        out("019 AcknowledgeQuit_Exiting log '%s'", logged().c_str());
        slot<void (*)(void *)>(s19, 46)(s19);
        out("019 AcknowledgeQuit_UserPrompt log '%s'", logged().c_str());
        // IVRSystem_015: CaptureInputFocus 37, ReleaseInputFocus 38, IsInputFocusCapturedByAnotherProcess 39.
        void *s15 = iface<void>("IVRSystem_015");
        out("015 capture %d", (int)slot<bool (*)(void *)>(s15, 37)(s15));
        slot<void (*)(void *)>(s15, 38)(s15);
        out("015 captured by another %d log '%s'", (int)slot<bool (*)(void *)>(s15, 39)(s15), logged().c_str());
        drain(sys, "after focus");
    }
}

// The rate the HMD reports while the game renders at a given pace: the game's own, clamped to [20, panel].
static void rates(vr::IVRSystem *sys) {
    auto *comp = iface<vr::IVRCompositor>(vr::IVRCompositor_Version);
    vr::TrackedDevicePose_t poses[3];
    klvr_null.fixed_now = 500.0;
    const double fps[] = { 10, 45, 200, 15, 25, 8, 90, 19.5 };
    for (double f : fps) {
        for (int i = 0; i < 40; i++) {
            klvr_null.fixed_now += 1.0 / f;
            comp->WaitGetPoses(poses, 3, nullptr, 0);
            if (i % 10 == 9) {
                vr::ETrackedPropertyError e;
                float hz = sys->GetFloatTrackedDeviceProperty(0, vr::Prop_DisplayFrequency_Float, &e);
                vr::Compositor_FrameTiming ft{};
                ft.m_nSize = sizeof ft;
                bool ok = comp->GetFrameTiming(&ft, 0);
                out("rate at %.9g fps frame %d: display %.9g Hz err %d; timing %d presents %u dropped %u interval %.9g",
                    f, i, hz, e, (int)ok, ft.m_nNumFramePresents, ft.m_nNumDroppedFrames, ft.m_flClientFrameIntervalMs);
            }
        }
    }
    float since = 0;
    uint64_t vsync = 0;
    out("vsync %d", (int)sys->GetTimeSinceLastVsync(&since, &vsync));
    out("vsync since %.9g count %llu", since, (unsigned long long)vsync);
    // Submit with no display: both eyes accepted, nothing copied, one stage closed.
    klvr_null.no_display = 1;
    vr::VRVulkanTextureData_t vk{};
    vk.m_nImage = 0x777;
    vk.m_nWidth = 4000;
    vk.m_nHeight = 2000;
    vr::Texture_t tex = { &vk, vr::TextureType_Vulkan, vr::ColorSpace_Auto };
    vr::VRTextureBounds_t left = { 0, 0, 0.5f, 1 }, right = { 0.5f, 0, 1, 1 };
    unsigned ended = klvr_null.stages_ended;
    comp->WaitGetPoses(poses, 3, nullptr, 0);
    int a = comp->Submit(vr::Eye_Left, &tex, &left), b = comp->Submit(vr::Eye_Right, &tex, &right);
    out("submit %d %d stages %u", a, b, klvr_null.stages_ended - ended);
    vr::Texture_t dx = { (void *)1, vr::TextureType_DirectX, vr::ColorSpace_Auto };
    out("submit d3d11 %d", comp->Submit(vr::Eye_Left, &dx, nullptr));
    klvr_null.no_display = 0;
    klvr_null.fixed_now = 0;
}

int main(int argc, char **argv) {
    // No knob of any kind: this is the shim Alyx gets.
    std::vector<std::string> names;
    for (char **e = environ; *e; e++)
        if (!strncmp(*e, "KLVR_", 5) || !strncmp(*e, "KL_", 3)) names.push_back(std::string(*e, strcspn(*e, "=")));
    for (auto &n : names) unsetenv(n.c_str());
    klvr_null.quiet = 1;
    klvr_null.fixed_now = 100.0;
    for (int h = 0; h < 2; h++) {
        klvr_null.ctl[h].connected = 1;
        klvr_null.hand[h].valid = 1;
        klvr_null.hand[h].pose = { { h ? 0.2f : -0.2f, 1.2f, -0.3f }, { 0, 0, 0, 1 } };
    }
    vr::EVRInitError e = vr::VRInitError_Unknown;
    vr::VR_InitInternal2(&e, vr::VRApplication_Scene, nullptr);
    out("init %d", e);
    auto *sys = iface<vr::IVRSystem>(vr::IVRSystem_Version);
    drain(sys, "after init");
    properties(sys);
    devices(sys);
    legacy_input(sys);
    haptics(sys);
    app_key();
    keyboard(sys);
    focus(sys);
    void *s19 = iface<void>("IVRSystem_019");
    slot<void (*)(void *)>(s19, 12)(s19);   // ResetSeatedZeroPose, an IVRSystem method until IVRSystem_022
    drain(sys, "after seated reset");
    rates(sys);
    drain(sys, "at the end");
    out("runtime %s", sys->GetRuntimeVersion());

    if (argc == 3 && !strcmp(argv[1], "--write")) {
        std::ofstream f(argv[2]);
        for (auto &l : g_out) f << l << "\n";
        printf("wrote %zu lines to %s\n", g_out.size(), argv[2]);
        return f.good() ? 0 : 1;
    }
    const char *path = argc == 2 ? argv[1] : "fixtures/defaults_golden.txt";
    std::ifstream f(path);
    std::vector<std::string> want;
    for (std::string l; std::getline(f, l);) want.push_back(l);
    int diffs = 0;
    for (size_t i = 0; i < std::max(want.size(), g_out.size()); i++) {
        const char *w = i < want.size() ? want[i].c_str() : "(missing)", *g = i < g_out.size() ? g_out[i].c_str() : "(missing)";
        if (strcmp(w, g) && diffs++ < 12) fprintf(stderr, "line %zu:\n  before the pack: %s\n  now:             %s\n", i + 1, w, g);
    }
    printf("%zu default answers compared with the pre-pack shim (%s); %d differ.\n", g_out.size(), path, diffs);
    return diffs || want.empty() ? 1 : 0;
}
