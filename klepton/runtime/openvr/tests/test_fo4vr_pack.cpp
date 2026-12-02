// Airlock: the Fallout 4 VR shim pack, knob by knob (docs/FALLOUT4VR.md, step 10). The shim reads each knob once,
// so every mode sets its own before the first call, and `make test` runs this once per mode:
//   on        KLVR_KEYBOARD=1 (the null platform's scripted text entry), KLVR_HMD_IDENTITY=oculus_rift,
//             KLVR_FOCUS_EVENTS=1, KLVR_REPORT_GAME_HZ_MIN=10, KLVR_APP_KEY=steam.app.611660, KLVR_HAPTIC_HOLD_MS=70
//   fallback  KLVR_KEYBOARD=default, KLVR_HMD_IDENTITY=oculus_touch, KLVR_REPORT_GAME_HZ_MIN=0, the rest unset
//   bad       every knob set to something it does not take, which must act as unset
// Unset entirely is tests/test_defaults.cpp. Older interface versions are called through their vtable slots, as a
// game built against an older SDK would (slot numbers from src/generated/klvr_vtables.inc).
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include "openvr.h"
#include "klvr_platform_null.h"

static int g_fail = 0, g_pass = 0;
#define CHECK(c) do { if (c) g_pass++; else { g_fail++; fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); } } while (0)

template <class T> static T *iface(const char *version) {
    vr::EVRInitError e = vr::VRInitError_Unknown;
    void *p = vr::VR_GetGenericInterface(version, &e);
    if (!p || e != vr::VRInitError_None) { fprintf(stderr, "no %s\n", version); exit(2); }
    return (T *)p;
}
template <class F> static F slot(void *obj, int n) { return (F)(*(void ***)obj)[n]; }

static vr::IVRSystem *sys;
static vr::IVROverlay *ov;
static vr::IVRCompositor *comp;

static std::vector<vr::VREvent_t> events() {
    std::vector<vr::VREvent_t> v;
    vr::VREvent_t e;
    while (sys->PollNextEvent(&e, sizeof e)) v.push_back(e);
    return v;
}
static std::vector<vr::VREvent_t> overlay_events(vr::VROverlayHandle_t h) {
    std::vector<vr::VREvent_t> v;
    vr::VREvent_t e;
    while (ov->PollNextOverlayEvent(h, &e, sizeof e)) v.push_back(e);
    return v;
}
static std::vector<uint32_t> types(const std::vector<vr::VREvent_t> &v) {
    std::vector<uint32_t> t;
    for (auto &e : v) t.push_back(e.eventType);
    return t;
}
static std::string input(const vr::VREvent_t &e) {
    return std::string(e.data.keyboard.cNewInput, strnlen(e.data.keyboard.cNewInput, sizeof e.data.keyboard.cNewInput));
}
// Every event is a keyboard event for `user` on `overlay`, with a NUL in cNewInput's last byte.
static bool keyboard_events(const std::vector<vr::VREvent_t> &v, uint64_t user, vr::VROverlayHandle_t overlay) {
    for (auto &e : v)
        if (e.data.keyboard.uUserValue != user || e.data.keyboard.overlayHandle != overlay || e.trackedDeviceIndex != 0 ||
            e.data.keyboard.cNewInput[7] != 0)
            return false;
    return true;
}
static std::string text() {
    char buf[256];
    memset(buf, 'x', sizeof buf);
    uint32_t n = ov->GetKeyboardText(buf, sizeof buf);
    return n == strlen(buf) + 1 ? buf : "(bad length)";
}
static std::string prop(vr::TrackedDeviceIndex_t d, vr::ETrackedDeviceProperty p) {
    char buf[128];
    vr::ETrackedPropertyError e;
    sys->GetStringTrackedDeviceProperty(d, p, buf, sizeof buf, &e);
    return e == vr::TrackedProp_Success ? buf : "(error " + std::to_string(e) + ")";
}
static float display_hz_at(double fps, int frames) {
    vr::TrackedDevicePose_t poses[3];
    for (int i = 0; i < frames; i++) {
        klvr_null.fixed_now += 1.0 / fps;
        comp->WaitGetPoses(poses, 3, nullptr, 0);
    }
    return sys->GetFloatTrackedDeviceProperty(0, vr::Prop_DisplayFrequency_Float, nullptr);
}
static std::string app_key() {
    char buf[64] = { 0 };
    CHECK(iface<vr::IVRApplications>(vr::IVRApplications_Version)->GetApplicationKeyByProcessId(1, buf, sizeof buf) == 0);
    return buf;
}
static void set_focus(int f) { __atomic_store_n(&klvr_null.app_focus, f, __ATOMIC_RELEASE); }
// The event types the keyboard sends.
static const uint32_t kChar = vr::VREvent_KeyboardCharInput, kDone = vr::VREvent_KeyboardDone,
                      kClosed = vr::VREvent_KeyboardClosed, kOpenedG = vr::VREvent_KeyboardOpened_Global,
                      kClosedG = vr::VREvent_KeyboardClosed_Global;
typedef std::vector<uint32_t> Types;
// The text a minimal-mode game rebuilds from `from` by applying each KeyboardCharInput as one keystroke ("\b" takes
// the last character away), or "(not one key)" if an event carries more than one character.
static std::string typed(std::string from, const std::vector<vr::VREvent_t> &v) {
    for (auto &e : v) {
        if (e.eventType != kChar) continue;
        std::string k = input(e);
        if (k == "\b") {
            while (!from.empty() && ((unsigned char)from.back() & 0xC0) == 0x80) from.pop_back();
            if (!from.empty()) from.pop_back();
            continue;
        }
        unsigned char u = k.empty() ? 0 : (unsigned char)k[0];
        size_t n = u >= 0xF0 ? 4 : u >= 0xE0 ? 3 : u >= 0xC0 ? 2 : 1;
        if (k.size() != n) return "(not one key)";
        from += k;
    }
    return from;
}
static const vr::EGamepadTextInputMode kNormal = vr::k_EGamepadTextInputModeNormal;
static const vr::EGamepadTextInputLineMode kOneLine = vr::k_EGamepadTextInputLineModeSingleLine;

// ---- KLVR_KEYBOARD=1: the platform's text entry -----------------------------------------------------------------
static void keyboard_platform() {
    klvr_null.text_available = 1;
    klvr_null.text_state = 0;
    events();
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, vr::KeyboardFlag_Modal, "Name your character", 20, "Nate", 77) ==
          vr::VROverlayError_None);
    CHECK(klvr_null.text_begun == 1 && klvr_null.text_request.char_max == 20 && klvr_null.text_request.input_mode == 0 &&
          klvr_null.text_request.line_mode == 0);
    CHECK(!strcmp(klvr_null.text_description, "Name your character") && !strcmp(klvr_null.text_existing, "Nate"));
    CHECK(text() == "Nate");                         // the keyboard holds the request's text while the user types
    unsigned polls = klvr_null.text_polls;
    auto ev = events();                              // asked, still typing: only that it opened (the flag-taking API)
    CHECK(types(ev) == Types{ kOpenedG } && keyboard_events(ev, 77, vr::k_ulOverlayHandleInvalid) && klvr_null.text_polls > polls);
    CHECK(events().empty());
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, 0, "again", 20, "", 78) == vr::VROverlayError_KeyboardAlreadyInUse);

    // Done: the edit from "Nate" typed as keys, one character per event, then Done, Closed and Closed_Global.
    snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", "Natalia \xCE\xA9\xE2\x82\xAC\xF0\x9F\x99\x82");
    klvr_null.text_state = 1;
    ev = events();
    CHECK((types(ev) == Types{ kChar, kChar, kChar, kChar, kChar, kChar, kChar, kChar, kChar, kDone, kClosed, kClosedG }));
    CHECK(ev.size() == 12 && input(ev[0]) == "\b" && input(ev[1]) == "a" && input(ev[5]) == " " &&
          input(ev[6]) == "\xCE\xA9" && input(ev[7]) == "\xE2\x82\xAC" && input(ev[8]) == "\xF0\x9F\x99\x82");
    CHECK(ev.size() == 12 && input(ev[9]).empty() && input(ev[10]).empty() && input(ev[11]).empty());
    CHECK(keyboard_events(ev, 77, vr::k_ulOverlayHandleInvalid));
    CHECK(typed("Nate", ev) == "Natalia \xCE\xA9\xE2\x82\xAC\xF0\x9F\x99\x82");
    CHECK(text() == "Natalia \xCE\xA9\xE2\x82\xAC\xF0\x9F\x99\x82");
    char small[4];
    CHECK(ov->GetKeyboardText(small, sizeof small) == 18 && !strcmp(small, "Nat"));   // OpenVR's string contract
    polls = klvr_null.text_polls;
    CHECK(events().empty() && klvr_null.text_polls == polls);  // closed: the platform is not asked again

    // At most char_max characters; a reply cut inside a character loses that character.
    klvr_null.text_state = 0;
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, 0, "Code", 4, "", 5) == vr::VROverlayError_None);
    snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", "Abcdefg");
    klvr_null.text_state = 1;
    ev = events();
    CHECK((types(ev) == Types{ kOpenedG, kChar, kChar, kChar, kChar, kDone, kClosed, kClosedG }) && keyboard_events(ev, 5, 0));
    CHECK(typed("", ev) == "Abcd" && text() == "Abcd");
    klvr_null.text_state = 0;
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, 0, "Code", 0, "", 6) == vr::VROverlayError_None);
    snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", "ab\xE2\x82");
    klvr_null.text_state = 1;
    ev = events();
    CHECK(ev.size() == 6 && input(ev[1]) == "a" && input(ev[2]) == "b" && typed("", ev) == "ab" && text() == "ab");

    // Dismissed: Closed alone, and the text stays the game's.
    klvr_null.text_state = 0;
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, 0, "Name", 20, "Nate", 9) == vr::VROverlayError_None);
    klvr_null.text_state = -1;
    ev = events();
    CHECK((types(ev) == Types{ kOpenedG, kClosed, kClosedG }) && keyboard_events(ev, 9, 0));
    CHECK(text() == "Nate");

    // The game takes it down: the platform closes its entry, Closed is posted once, a second Hide says nothing.
    klvr_null.text_state = 0;
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, 0, "Name", 20, "Nate", 10) == vr::VROverlayError_None);
    unsigned ended = klvr_null.text_ended;
    ov->HideKeyboard();
    CHECK(klvr_null.text_ended == ended + 1);
    ev = events();
    CHECK((types(ev) == Types{ kOpenedG, kClosed, kClosedG }) && keyboard_events(ev, 10, 0));
    ov->HideKeyboard();
    CHECK(events().empty() && klvr_null.text_ended == ended + 1);

    // KeyboardFlag_HideDoneKey: there is no Done key, so no Done event.
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, vr::KeyboardFlag_HideDoneKey | vr::KeyboardFlag_Minimal, "", 0, "", 11) ==
          vr::VROverlayError_None);
    snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", "x");
    klvr_null.text_state = 1;
    ev = events();
    CHECK((types(ev) == Types{ kOpenedG, kChar, kClosed, kClosedG }) && input(ev[1]) == "x" && keyboard_events(ev, 11, 0));

    // An overlay's keyboard posts to that overlay's queue, with its handle; the scene app hears only the _Global pair,
    // which names the overlay.
    vr::VROverlayHandle_t h = 0;
    CHECK(ov->CreateOverlay("fo4vr.test.name", "Name", &h) == vr::VROverlayError_None);
    klvr_null.text_state = 0;
    CHECK(ov->ShowKeyboardForOverlay(h, kNormal, kOneLine, 0, "Name", 20, "Nora", 12) == vr::VROverlayError_None);
    CHECK(overlay_events(h).empty());
    ev = events();
    CHECK(types(ev) == Types{ kOpenedG } && keyboard_events(ev, 12, h));
    snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", "Nora");
    klvr_null.text_state = 1;
    ev = overlay_events(h);
    CHECK((types(ev) == Types{ kDone, kClosed }) && keyboard_events(ev, 12, h));
    ev = events();
    CHECK(types(ev) == Types{ kClosedG } && keyboard_events(ev, 12, h));
    CHECK(ov->ShowKeyboardForOverlay(9999, kNormal, kOneLine, 0, "Name", 20, "", 13) == vr::VROverlayError_UnknownOverlay);

    // A platform with no text entry: answered at once with the game's text.
    klvr_null.text_available = 0;
    unsigned begun = klvr_null.text_begun;
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, 0, "Name", 20, "Nate", 14) == vr::VROverlayError_None);
    CHECK(klvr_null.text_begun == begun + 1);
    ev = events();
    CHECK((types(ev) == Types{ kOpenedG, kDone, kClosed, kClosedG }) && keyboard_events(ev, 14, 0) && text() == "Nate");

    // Every older signature lands on the keyboard, not on its stub, and sends no _Global pair (SDK 2.x events).
    // IVROverlay_016 (SDK 1.0.10): ShowKeyboard 71, ShowKeyboardForOverlay 72, PollNextOverlayEvent 45; bool arguments
    // arrive with junk above the low byte. IVROverlay_006: 53, 54. IVROverlay_005: ShowKeyboard 49 (no user value),
    // GetKeyboardText 50, HideKeyboard 51.
    klvr_null.last_log[0] = 0;
    void *o16 = iface<void>("IVROverlay_016"), *o06 = iface<void>("IVROverlay_006"), *o05 = iface<void>("IVROverlay_005");
    typedef int (*show_fn)(void *, int, int, const char *, uint32_t, const char *, uint32_t, uint64_t);
    typedef int (*show_overlay_fn)(void *, uint64_t, int, int, const char *, uint32_t, const char *, uint32_t, uint64_t);
    CHECK(slot<show_fn>(o16, 71)(o16, 0, 0, "Name", 20, "Nate", 0xabcdef01u, 16) == 0);
    ev = events();
    CHECK((types(ev) == std::vector<uint32_t>{ vr::VREvent_KeyboardDone, vr::VREvent_KeyboardClosed }) && keyboard_events(ev, 16, 0));
    CHECK(slot<show_overlay_fn>(o16, 72)(o16, h, 0, 0, "Name", 20, "Nate", 0, 17) == 0);
    vr::VREvent_t e;
    auto poll16 = slot<bool (*)(void *, uint64_t, vr::VREvent_t *, uint32_t)>(o16, 45);
    std::vector<vr::VREvent_t> ov16;
    while (poll16(o16, h, &e, sizeof e)) ov16.push_back(e);
    CHECK(ov16.size() == 2 && keyboard_events(ov16, 17, h));
    CHECK(slot<show_fn>(o06, 53)(o06, 0, 0, "Name", 20, "Nate", 1, 6) == 0);
    ev = events();
    CHECK(ev.size() == 2 && keyboard_events(ev, 6, 0));
    CHECK(slot<show_overlay_fn>(o06, 54)(o06, h, 0, 0, "Name", 20, "Nate", 1, 7) == 0);
    ev = overlay_events(h);
    CHECK(ev.size() == 2 && keyboard_events(ev, 7, h));
    CHECK(slot<int (*)(void *, int, int, const char *, uint32_t, const char *, uint32_t)>(o05, 49)(o05, 0, 0, "Name", 20, "Old", 0) == 0);
    ev = events();
    CHECK(ev.size() == 2 && keyboard_events(ev, 0, 0));
    char old[8];
    CHECK(slot<uint32_t (*)(void *, char *, uint32_t)>(o05, 50)(o05, old, sizeof old) == 4 && !strcmp(old, "Old"));
    slot<void (*)(void *)>(o05, 51)(o05);
    CHECK(events().empty());
    CHECK(!strstr(klvr_null.last_log, "NOT IMPLEMENTED"));
    CHECK(ov->DestroyOverlay(h) == vr::VROverlayError_None);
}

// A game on an SDK before IVRSystem_011 / IVROverlay_010 polls without a size, through its own interface: the events
// reach it, and nothing past the header and 16 bytes of data is written (its VREvent_t is shorter than ours).
// IVROverlay_006: PollNextOverlayEvent 31, ShowKeyboard 53, ShowKeyboardForOverlay 54. IVRSystem_009: PollNextEvent 26,
// PollNextEventWithPose 27. IVRSystem_007: PollNextEventWithPose 28.
static void keyboard_old_sdk() {
    const size_t kOld = offsetof(vr::VREvent_t, data) + 16;
    void *o06 = iface<void>("IVROverlay_006"), *s09 = iface<void>("IVRSystem_009"), *s07 = iface<void>("IVRSystem_007");
    auto poll_ov = slot<bool (*)(void *, uint64_t, vr::VREvent_t *)>(o06, 31);
    auto poll = slot<bool (*)(void *, vr::VREvent_t *)>(s09, 26);
    auto poll_pose = slot<bool (*)(void *, int, vr::VREvent_t *, vr::TrackedDevicePose_t *)>(s09, 27);
    auto poll_pose7 = slot<bool (*)(void *, int, vr::VREvent_t *, vr::TrackedDevicePose_t *)>(s07, 28);
    auto untouched_tail = [&](const vr::VREvent_t &e) {
        const unsigned char *b = (const unsigned char *)&e;
        for (size_t i = kOld; i < sizeof e; i++)
            if (b[i] != 0xee) return false;
        return true;
    };
    klvr_null.last_log[0] = 0;
    events();
    vr::VROverlayHandle_t h = 0;
    CHECK(ov->CreateOverlay("fo4vr.test.old", "Name", &h) == vr::VROverlayError_None);
    klvr_null.text_available = 1;
    klvr_null.text_state = 0;
    CHECK(slot<int (*)(void *, uint64_t, int, int, const char *, uint32_t, const char *, uint32_t, uint64_t)>(o06, 54)(
              o06, h, 0, 0, "Name", 20, "Nate", 1, 41) == 0);
    snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", "Nat");
    klvr_null.text_state = 1;
    std::vector<vr::VREvent_t> ev;
    vr::VREvent_t e;
    bool tails = true;
    for (;;) {
        memset(&e, 0xee, sizeof e);
        if (!poll_ov(o06, h, &e)) break;
        tails &= untouched_tail(e);
        ev.push_back(e);
    }
    CHECK((types(ev) == Types{ kChar, kDone, kClosed }) && input(ev[0]) == "\b" && tails);
    for (auto &x : ev) CHECK(x.data.keyboard.uUserValue == 41);
    CHECK(events().empty());   // an SDK 0.9 game hears no _Global pair
    klvr_null.text_state = 0;
    CHECK(slot<int (*)(void *, int, int, const char *, uint32_t, const char *, uint32_t, uint64_t)>(o06, 53)(
              o06, 0, 0, "Name", 20, "", 0, 42) == 0);
    snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", "Al");
    klvr_null.text_state = 1;
    ev.clear();
    tails = true;
    vr::TrackedDevicePose_t pose;
    for (int i = 0;; i++) {
        memset(&e, 0xee, sizeof e);
        bool got = i == 0 ? poll(s09, &e) : i == 1 ? poll_pose(s09, vr::TrackingUniverseStanding, &e, &pose)
                                                   : poll_pose7(s07, vr::TrackingUniverseStanding, &e, &pose);
        if (!got) break;
        tails &= untouched_tail(e);
        ev.push_back(e);
    }
    CHECK((types(ev) == Types{ kChar, kChar, kDone, kClosed }) && input(ev[0]) == "A" && input(ev[1]) == "l" && tails);
    CHECK(ev.size() == 4 && ev[3].data.keyboard.uUserValue == 42 && pose.bDeviceIsConnected);
    CHECK(!strstr(klvr_null.last_log, "NOT IMPLEMENTED"));
    CHECK(ov->DestroyOverlay(h) == vr::VROverlayError_None);
}

// A long edit, answered on the same poll as a focus change: the queue (257, dropping its oldest) loses nothing, as
// the edit goes out only while the queue has room, and the focus events come first. Then a reply as long as the
// platform's whole buffer.
static void keyboard_long() {
    set_focus(KLVR_APP_FOREGROUND);
    events();
    klvr_null.text_available = 1;
    klvr_null.text_state = 0;
    std::string had(300, 'a');
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, vr::KeyboardFlag_Minimal, "Name", 0, had.c_str(), 51) == vr::VROverlayError_None);
    CHECK(types(events()) == Types{ kOpenedG });
    snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", "Nate");
    klvr_null.text_state = 1;
    set_focus(KLVR_APP_BACKGROUND);
    auto ev = events();
    CHECK(ev.size() == 2 + 300 + 4 + 3);
    CHECK(ev.size() > 2 && ev[0].eventType == vr::VREvent_InputFocusCaptured && ev[1].eventType == vr::VREvent_DashboardActivated);
    size_t backs = 0;
    for (auto &x : ev) backs += x.eventType == kChar && input(x) == "\b";
    CHECK(backs == 300);
    CHECK(typed(had, ev) == "Nate" && text() == "Nate");
    CHECK(ev.size() >= 3 && ev[ev.size() - 3].eventType == kDone && ev[ev.size() - 2].eventType == kClosed &&
          ev.back().eventType == kClosedG);
    set_focus(KLVR_APP_FOREGROUND);
    CHECK((types(events()) == Types{ vr::VREvent_DashboardDeactivated, vr::VREvent_InputFocusReleased }));

    // 4095 bytes back: 1365 three-byte characters, one per event; GetKeyboardText and the keys agree.
    klvr_null.text_state = 0;
    CHECK(ov->ShowKeyboard(kNormal, vr::k_EGamepadTextInputLineModeMultipleLines, 0, "Notes", 0, "", 52) ==
          vr::VROverlayError_None);
    std::string long_reply;
    while (long_reply.size() + 3 < sizeof klvr_null.text_reply) long_reply += "\xE2\x82\xAC";
    snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", long_reply.c_str());
    klvr_null.text_state = 1;
    ev = events();
    CHECK(ev.size() == 1 + 1365 + 3 && typed("", ev) == long_reply);
    char *buf = new char[8192];
    CHECK(ov->GetKeyboardText(buf, 8192) == long_reply.size() + 1 && long_reply == buf);
    delete[] buf;
    // The game polls one event a frame, and other events keep arriving: the queue never drops any.
    klvr_null.text_state = 0;
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, 0, "Name", 0, had.c_str(), 53) == vr::VROverlayError_None);
    snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", "");
    klvr_null.text_state = 1;
    std::vector<vr::VREvent_t> slow;
    vr::VREvent_t e;
    void *s19 = iface<void>("IVRSystem_019");   // ResetSeatedZeroPose, 12: posts VREvent_SeatedZeroPoseReset
    for (int frame = 0; frame < 1000 && sys->PollNextEvent(&e, sizeof e); frame++) {
        slow.push_back(e);
        if (frame % 50 == 0) slot<void (*)(void *)>(s19, 12)(s19);   // an event from elsewhere
    }
    ev = events();
    slow.insert(slow.end(), ev.begin(), ev.end());
    backs = 0;
    size_t seated = 0;
    uint32_t last_key = 0;
    for (auto &x : slow) {
        backs += x.eventType == kChar, seated += x.eventType == vr::VREvent_SeatedZeroPoseReset;
        if (x.eventType != vr::VREvent_SeatedZeroPoseReset) last_key = x.eventType;
    }
    CHECK(backs == 300 && typed(had, slow).empty() && last_key == kClosedG);
    CHECK(seated >= 6);
}

// ---- KLVR_KEYBOARD=default: the game's own text, at once ----------------------------------------------------------
static void keyboard_default() {
    events();
    klvr_null.text_available = 1;   // offered, and never asked
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, 0, "Name", 20, "Nate", 21) == vr::VROverlayError_None);
    auto ev = events();
    CHECK((types(ev) == Types{ kOpenedG, kDone, kClosed, kClosedG }) && keyboard_events(ev, 21, 0));
    CHECK(text() == "Nate" && klvr_null.text_begun == 0);
    vr::VROverlayHandle_t h = 0;
    CHECK(ov->CreateOverlay("fo4vr.test.default", "Name", &h) == vr::VROverlayError_None);
    CHECK(ov->ShowKeyboardForOverlay(h, kNormal, kOneLine, 0, "Name", 20, "Nora", 22) == vr::VROverlayError_None);
    ev = overlay_events(h);
    CHECK((types(ev) == Types{ kDone, kClosed }) && keyboard_events(ev, 22, h));
    ev = events();
    CHECK((types(ev) == Types{ kOpenedG, kClosedG }) && keyboard_events(ev, 22, h));
    void *o16 = iface<void>("IVROverlay_016");
    CHECK((slot<int (*)(void *, int, int, const char *, uint32_t, const char *, uint32_t, uint64_t)>(o16, 71)(
              o16, 0, 0, "Name", 20, "", 0, 23) == 0));
    ev = events();
    CHECK(ev.size() == 2 && keyboard_events(ev, 23, 0) && text().empty());
    klvr_null.last_log[0] = 0;
    ov->HideKeyboard();
    CHECK(events().empty() && !strstr(klvr_null.last_log, "NOT IMPLEMENTED") && klvr_null.text_begun == 0);
}

// ---- unset or unusable: the stub it always was -------------------------------------------------------------------
static void keyboard_stub() {
    klvr_null.last_log[0] = 0;
    CHECK(ov->ShowKeyboard(kNormal, kOneLine, 0, "Name", 20, "Nate", 31) == 1);
    CHECK(strstr(klvr_null.last_log, "NOT IMPLEMENTED: IVROverlay::ShowKeyboard"));
    char buf[4] = { 'x', 'x', 'x', 'x' };
    CHECK(ov->GetKeyboardText(buf, sizeof buf) == 0 && buf[0] == 'x');
    CHECK(events().empty() && klvr_null.text_begun == 0);
    // No knob posts events for an old SDK's game, so its unsized polls stay the stubs they were.
    void *s09 = iface<void>("IVRSystem_009"), *o06 = iface<void>("IVROverlay_006");
    vr::VREvent_t e;
    CHECK(!slot<bool (*)(void *, vr::VREvent_t *)>(s09, 26)(s09, &e));
    CHECK(strstr(klvr_null.last_log, "NOT IMPLEMENTED: IVRSystem::PollNextEvent__v010"));
    CHECK(!slot<bool (*)(void *, uint64_t, vr::VREvent_t *)>(o06, 31)(o06, 1, &e));
    CHECK(strstr(klvr_null.last_log, "NOT IMPLEMENTED: IVROverlay::PollNextOverlayEvent__v008"));
}

// ---- KLVR_HMD_IDENTITY --------------------------------------------------------------------------------------------
static void identity(const char *hmd_controller_type) {
    CHECK(prop(0, vr::Prop_TrackingSystemName_String) == "oculus");
    CHECK(prop(0, vr::Prop_ModelNumber_String) == "Oculus Quest2");
    CHECK(prop(0, vr::Prop_ManufacturerName_String) == "Oculus");
    std::string serial = prop(0, vr::Prop_SerialNumber_String);
    bool oculus_format = serial == "WMHD315M3010GV";   // the one both xrizer configurations reported
    for (char c : serial) oculus_format &= (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z');
    CHECK(oculus_format);
    CHECK(prop(0, vr::Prop_RegisteredDeviceType_String) == "oculus/" + serial);
    CHECK(prop(0, vr::Prop_ControllerType_String) == hmd_controller_type);
    CHECK(prop(0, vr::Prop_ExpectedControllerType_String) == "oculus_touch");
    CHECK(prop(0, vr::Prop_RenderModelName_String) == "generic_hmd");   // not identity: unchanged
    // The controllers are that headset's Touch controllers, whatever KLVR_CONTROLLER_TYPE says.
    setenv("KLVR_CONTROLLER_TYPE", "knuckles", 1);
    const char *side[2] = { "Left", "Right" };
    for (int hand = 0; hand < 2; hand++) {
        vr::TrackedDeviceIndex_t d = 1 + hand;
        CHECK(prop(d, vr::Prop_TrackingSystemName_String) == "oculus");
        CHECK(prop(d, vr::Prop_ManufacturerName_String) == "Oculus");
        CHECK(prop(d, vr::Prop_ModelNumber_String) == std::string("Oculus Quest2 (") + side[hand] + " Controller)");
        CHECK(prop(d, vr::Prop_SerialNumber_String) == serial + "_Controller_" + side[hand]);
        CHECK(prop(d, vr::Prop_RegisteredDeviceType_String) == "oculus/" + serial + "_Controller_" + side[hand]);
        CHECK(prop(d, vr::Prop_ControllerType_String) == "oculus_touch");
        CHECK(prop(d, vr::Prop_InputProfilePath_String) == "{oculus}/input/touch_profile.json");
        CHECK(sys->GetInt32TrackedDeviceProperty(d, vr::Prop_Axis0Type_Int32, nullptr) == vr::k_eControllerAxis_Joystick);
        CHECK(sys->GetInt32TrackedDeviceProperty(d, vr::Prop_Axis1Type_Int32, nullptr) == vr::k_eControllerAxis_Trigger);
    }
    unsetenv("KLVR_CONTROLLER_TYPE");
    // IVRSystem_019 (Fallout 4 VR's): GetStringTrackedDeviceProperty 28, GetInt32TrackedDeviceProperty 24.
    void *s19 = iface<void>("IVRSystem_019");
    char buf[32];
    vr::ETrackedPropertyError err;
    slot<uint32_t (*)(void *, uint32_t, int, char *, uint32_t, vr::ETrackedPropertyError *)>(s19, 28)(
        s19, 0, vr::Prop_TrackingSystemName_String, buf, sizeof buf, &err);
    CHECK(err == vr::TrackedProp_Success && !strcmp(buf, "oculus"));
    CHECK(slot<int32_t (*)(void *, uint32_t, int, vr::ETrackedPropertyError *)>(s19, 24)(s19, 2, vr::Prop_Axis0Type_Int32, &err) ==
          vr::k_eControllerAxis_Joystick);
}
static void identity_klepton() {
    CHECK(prop(0, vr::Prop_TrackingSystemName_String) == "klepton");
    CHECK(prop(0, vr::Prop_SerialNumber_String) == "AVP-KLEPTON-0");
    CHECK(prop(0, vr::Prop_ControllerType_String) == "(error 4)");
    CHECK(prop(1, vr::Prop_SerialNumber_String) == "SENSE-LEFT");
}

// ---- KLVR_FOCUS_EVENTS ---------------------------------------------------------------------------------------------
static void focus_on() {
    void *s19 = iface<void>("IVRSystem_019"), *s15 = iface<void>("IVRSystem_015");
    auto input19 = slot<bool (*)(void *)>(s19, 39), pause19 = slot<bool (*)(void *)>(s19, 41);
    auto captured15 = slot<bool (*)(void *)>(s15, 39), capture15 = slot<bool (*)(void *)>(s15, 37);
    set_focus(KLVR_APP_FOREGROUND);
    events();
    CHECK(sys->IsInputAvailable() && !sys->ShouldApplicationPause() && !ov->IsDashboardVisible() && events().empty());

    // visionOS takes the user away: the dashboard, as SteamVR would show it.
    set_focus(KLVR_APP_BACKGROUND);
    CHECK(!sys->IsInputAvailable());
    CHECK(sys->ShouldApplicationPause() && ov->IsDashboardVisible() && !input19(s19) && pause19(s19));
    CHECK(captured15(s15) && !capture15(s15));
    auto ev = events();
    CHECK((types(ev) == std::vector<uint32_t>{ vr::VREvent_InputFocusCaptured, vr::VREvent_DashboardActivated }));
    vr::VREvent_Data_t zero;
    memset(&zero, 0, sizeof zero);
    for (auto &x : ev) CHECK(x.trackedDeviceIndex == 0 && !memcmp(&x.data, &zero, sizeof zero));
    CHECK(events().empty());   // said once

    set_focus(KLVR_APP_FOREGROUND);
    ev = events();
    CHECK((types(ev) == std::vector<uint32_t>{ vr::VREvent_DashboardDeactivated, vr::VREvent_InputFocusReleased }));
    CHECK(sys->IsInputAvailable() && !sys->ShouldApplicationPause() && input19(s19) && !captured15(s15) && capture15(s15));

    // Quit: the dashboard first, as when the user quits from SteamVR's, then VREvent_Quit, once.
    set_focus(KLVR_APP_QUIT);
    ev = events();
    CHECK((types(ev) == std::vector<uint32_t>{ vr::VREvent_InputFocusCaptured, vr::VREvent_DashboardActivated, vr::VREvent_Quit }));
    CHECK(events().empty() && sys->ShouldApplicationPause());

    // The game asks the user first (IVRSystem_019's AcknowledgeQuit_UserPrompt, 46): the dashboard goes, the game has
    // input while the platform still says quit, and the platform hears it. A second answer says nothing more.
    klvr_null.last_log[0] = 0;
    slot<void (*)(void *)>(s19, 46)(s19);
    CHECK(klvr_null.quit_prompted == 1 && !strstr(klvr_null.last_log, "NOT IMPLEMENTED"));
    CHECK((types(events()) == std::vector<uint32_t>{ vr::VREvent_DashboardDeactivated, vr::VREvent_InputFocusReleased }));
    CHECK(sys->IsInputAvailable() && !sys->ShouldApplicationPause() && !ov->IsDashboardVisible() && input19(s19));
    CHECK(events().empty());
    slot<void (*)(void *)>(s19, 46)(s19);
    CHECK(klvr_null.quit_prompted == 1 && events().empty());
    // The platform moves on (away), then asks again: a new quit, told as one.
    set_focus(KLVR_APP_BACKGROUND);
    CHECK((types(events()) == std::vector<uint32_t>{ vr::VREvent_InputFocusCaptured, vr::VREvent_DashboardActivated }));
    set_focus(KLVR_APP_QUIT);
    CHECK((types(events()) == std::vector<uint32_t>{ vr::VREvent_Quit }));
    sys->AcknowledgeQuit_Exiting();
    CHECK(klvr_null.quit_acked == 1);
    slot<void (*)(void *)>(s19, 45)(s19);   // IVRSystem_019's AcknowledgeQuit_Exiting
    CHECK(klvr_null.quit_acked == 2);
    set_focus(KLVR_APP_BACKGROUND);           // still away: nothing new
    CHECK(events().empty());
    set_focus(KLVR_APP_QUIT);                 // asked again: Quit again
    CHECK((types(events()) == std::vector<uint32_t>{ vr::VREvent_Quit }));
    set_focus(KLVR_APP_FOREGROUND);
    CHECK((types(events()) == std::vector<uint32_t>{ vr::VREvent_DashboardDeactivated, vr::VREvent_InputFocusReleased }));
    set_focus(7);                             // not a state: foreground
    CHECK(events().empty() && sys->IsInputAvailable());
    set_focus(KLVR_APP_FOREGROUND);
}
static void focus_off() {
    set_focus(KLVR_APP_BACKGROUND);   // the platform says away, and nobody asked to hear it
    events();
    CHECK(sys->IsInputAvailable() && !sys->ShouldApplicationPause() && !ov->IsDashboardVisible() && events().empty());
    sys->AcknowledgeQuit_Exiting();
    CHECK(klvr_null.quit_acked == 0);
    set_focus(KLVR_APP_QUIT);
    klvr_null.last_log[0] = 0;
    void *s19 = iface<void>("IVRSystem_019");
    slot<void (*)(void *)>(s19, 46)(s19);   // AcknowledgeQuit_UserPrompt
    CHECK(klvr_null.quit_prompted == 0 && strstr(klvr_null.last_log, "NOT IMPLEMENTED: IVRSystem::AcknowledgeQuit_UserPrompt"));
    CHECK(events().empty());
    set_focus(KLVR_APP_FOREGROUND);
}

// ---- KLVR_HAPTIC_HOLD_MS -------------------------------------------------------------------------------------------
static void haptics(float hold_s) {
    auto near = [](float a, float b) { return std::fabs(a - b) < 1e-6f; };
    sys->TriggerHapticPulse(1, 0, 1000);
    CHECK(near(klvr_null.haptic_amp[0], 1000 / 3999.0f) && near(klvr_null.haptic_secs[0], std::max(0.001f, hold_s)));
    sys->TriggerHapticPulse(2, 0, 3999);
    CHECK(near(klvr_null.haptic_amp[1], 1) && near(klvr_null.haptic_secs[1], std::max(0.003999f, hold_s)));
    sys->TriggerHapticPulse(1, 0, 0);   // a zero pulse stops the buzz, held or not
    CHECK(klvr_null.haptic_amp[0] == 0 && klvr_null.haptic_secs[0] == 0);
    void *s19 = iface<void>("IVRSystem_019");
    slot<void (*)(void *, uint32_t, uint32_t, uint32_t)>(s19, 36)(s19, 2, 0, 0xffff0000u | 500);
    CHECK(near(klvr_null.haptic_secs[1], std::max(0.0005f, hold_s)));
}

int main(int argc, char **argv) {
    std::string mode = argc == 2 ? argv[1] : "";
    std::vector<std::string> names;
    extern char **environ;
    for (char **e = environ; *e; e++)
        if (!strncmp(*e, "KLVR_", 5)) names.push_back(std::string(*e, strcspn(*e, "=")));
    for (auto &n : names) unsetenv(n.c_str());
    if (mode == "on") {
        setenv("KLVR_KEYBOARD", "1", 1);
        setenv("KLVR_HMD_IDENTITY", "oculus_rift", 1);
        setenv("KLVR_FOCUS_EVENTS", "1", 1);
        setenv("KLVR_REPORT_GAME_HZ_MIN", "10", 1);
        setenv("KLVR_APP_KEY", "steam.app.611660", 1);
        setenv("KLVR_HAPTIC_HOLD_MS", "70", 1);
    } else if (mode == "fallback") {
        setenv("KLVR_KEYBOARD", "default", 1);
        setenv("KLVR_HMD_IDENTITY", "oculus_touch", 1);
        setenv("KLVR_REPORT_GAME_HZ_MIN", "0", 1);
    } else if (mode == "bad") {
        setenv("KLVR_KEYBOARD", "0", 1);
        setenv("KLVR_HMD_IDENTITY", "vive", 1);
        setenv("KLVR_FOCUS_EVENTS", "0", 1);
        setenv("KLVR_REPORT_GAME_HZ_MIN", "fast", 1);
        setenv("KLVR_APP_KEY", "", 1);
        setenv("KLVR_HAPTIC_HOLD_MS", "-20", 1);
    } else {
        fprintf(stderr, "usage: test_fo4vr_pack on|fallback|bad\n");
        return 2;
    }
    klvr_null.quiet = 1;
    klvr_null.fixed_now = 100.0;
    for (int h = 0; h < 2; h++) klvr_null.ctl[h].connected = 1, klvr_null.hand[h].valid = 1;
    vr::EVRInitError e;
    vr::VR_InitInternal2(&e, vr::VRApplication_Scene, nullptr);
    sys = iface<vr::IVRSystem>(vr::IVRSystem_Version);
    ov = iface<vr::IVROverlay>(vr::IVROverlay_Version);
    comp = iface<vr::IVRCompositor>(vr::IVRCompositor_Version);
    events();

    if (mode == "on") {
        keyboard_platform();
        keyboard_old_sdk();
        keyboard_long();
        identity("rift");
        focus_on();
        CHECK(std::fabs(display_hz_at(8, 60) - 10) < 0.5f);   // the floor, lowered to 10
        CHECK(std::fabs(display_hz_at(15, 80) - 15) <= 1);
        CHECK(std::fabs(display_hz_at(12, 80) - 12) <= 1);
        CHECK(app_key() == "steam.app.611660");
        char key[32] = { 0 };   // IVRApplications_006: GetApplicationKeyByProcessId 5
        void *a6 = iface<void>("IVRApplications_006");
        slot<int (*)(void *, uint32_t, char *, uint32_t)>(a6, 5)(a6, 1, key, sizeof key);
        CHECK(!strcmp(key, "steam.app.611660"));
        haptics(0.070f);
    } else if (mode == "fallback") {
        keyboard_default();
        identity("oculus_touch");
        focus_off();
        CHECK(std::fabs(display_hz_at(8, 80) - 8) < 0.5f);    // no floor
        CHECK(app_key() == "steam.app.546560");
        haptics(0);
    } else {
        keyboard_stub();
        identity_klepton();
        focus_off();
        CHECK(std::fabs(display_hz_at(8, 60) - 20) < 0.5f);   // a floor that is not a number stays 20
        CHECK(app_key() == "steam.app.546560");
        haptics(0);
    }
    printf("%d Fallout 4 VR shim pack checks (%s) passed, %d failed. Null platform; no game, no headset.\n", g_pass,
           mode.c_str(), g_fail);
    return g_fail ? 1 : 0;
}
