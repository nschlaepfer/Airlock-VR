// IVROverlay's keyboard, for a game that asks SteamVR for text (Airlock: the
// Fallout 4 VR shim pack, docs/FALLOUT4VR.md step 10, item 1).
//
// Fallout 4 VR names the character with the SteamVR keyboard, and its name
// screen does not move on until text arrives. KLVR_KEYBOARD=1 hands each
// request to the platform's own text entry (klvr_plat_text_begin; on the
// headset, visionOS's keyboard) and turns the answer into SteamVR's events.
// KLVR_KEYBOARD=default answers every request at once with the game's own
// text, so the screen passes with its default name; =1 does the same when the
// platform has no text entry. Unset, each keyboard method is the stub it always
// was (logged once by name, error 1, nothing posted), which is what Alyx gets.
//
// What SteamVR sends, and so what is sent here, each event carrying the
// request's uUserValue and overlay:
//   VREvent_KeyboardOpened_Global  when it opens, to the global queue (only for
//                              a game on the flag-taking ShowKeyboard,
//                              IVROverlay_024 and later: the _Global pair is an
//                              SDK 2.x event, and an older game has no use for
//                              it);
//   VREvent_KeyboardCharInput  the edit, typed key by key: one "\b" per
//                              character of the old text that went (as a
//                              minimal-mode game compares it), then one event
//                              per character of the new text, its UTF-8 and
//                              the NUL in cNewInput (8 bytes), as SteamVR's
//                              keyboard sends one key per event;
//   VREvent_KeyboardDone       unless the game asked for KeyboardFlag_HideDoneKey;
//   VREvent_KeyboardClosed, then VREvent_KeyboardClosed_Global (as Opened).
// A scene app's keyboard (ShowKeyboard) posts them as global events, an
// overlay's (ShowKeyboardForOverlay) to that overlay's own queue. The answer
// is turned into events when the game polls them (keyboard_pump), on its own
// thread. The event queues hold 257 and drop their oldest, and an edit can be
// thousands of events long, so the edit waits in g_pending and goes out a few
// at a time, only while its queue holds fewer than kRoom events: a long edit
// never pushes out its own first keys or anything else waiting (a focus change
// or VREvent_Quit). A game draining its events with PollNextEvent in a loop
// gets them all in one drain. GetKeyboardText gives the keyboard's text: the
// request's until the user is done, then theirs.
#include "klvr_internal.h"
#include <atomic>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>

using namespace klvr;

namespace {
enum class Mode { Off, Platform, Default };

Mode mode() {
    static const Mode m = [] {
        const char *v = getenv("KLVR_KEYBOARD");
        Mode k = !v || !*v ? Mode::Off
               : !strcmp(v, "default") ? Mode::Default
               : env_on("KLVR_KEYBOARD", false) ? Mode::Platform : Mode::Off;
        if (k != Mode::Off)
            logf("SteamVR keyboard: %s (KLVR_KEYBOARD=%s)",
                 k == Mode::Platform ? "the platform's text entry" : "answered at once with the game's own text", v);
        return k;
    }();
#if defined(_WIN32)
    // Airlock, Windows build only: the control file can switch the mode while the game runs
    // (klvr_plat_keyboard_mode, "keyboard off|default|1|launch"); -1 keeps the one read at start.
    switch (klvr_plat_keyboard_mode()) {
    case 0: return Mode::Off;
    case 1: return Mode::Platform;
    case 2: return Mode::Default;
    default: break;
    }
#endif
    return m;
}

#if defined(_WIN32)
// Airlock, Windows build only: each keyboard call the game makes, with every argument and whatever the mode, so the
// name screen's request is on record even with the keyboard off (Fallout 4 VR, docs/FALLOUT4VR.md step 5). The
// first 24 calls.
const char *mode_name(Mode m) { return m == Mode::Off ? "off" : m == Mode::Platform ? "1 (the platform's text entry)" : "default"; }
void note_call(const char *which, vr::VROverlayHandle_t overlay, int input_mode, int line_mode, uint32_t flags,
               bool has_flags, const char *desc, uint32_t max, const char *text, uint64_t user, bool has_user) {
    static std::atomic<int> said{0};
    if (said.fetch_add(1) >= 24) return;
    char fl[96];
    if (has_flags)
        snprintf(fl, sizeof fl, "flags %#x%s%s%s%s", flags, flags & vr::KeyboardFlag_Minimal ? " Minimal" : "",
                 flags & vr::KeyboardFlag_Modal ? " Modal" : "", flags & vr::KeyboardFlag_ShowArrowKeys ? " ShowArrowKeys" : "",
                 flags & vr::KeyboardFlag_HideDoneKey ? " HideDoneKey" : "");
    else
        snprintf(fl, sizeof fl, "bUseMinimalMode %s", flags ? "true" : "false");
    char ov[48] = "";
    if (overlay != vr::k_ulOverlayHandleInvalid) snprintf(ov, sizeof ov, "overlay %#llx, ", (unsigned long long)overlay);
    char us[48] = "";
    if (has_user) snprintf(us, sizeof us, ", user value %#llx", (unsigned long long)user);
    logf("keyboard call: IVROverlay::%s(%sinput mode %d%s, line mode %d%s, %s, description \"%s\", max %u characters, "
         "existing \"%s\"%s) with KLVR_KEYBOARD %s", which, ov, input_mode, input_mode == 1 ? " (password)" : "",
         line_mode, line_mode ? " (several lines)" : " (one line)", fl, desc ? desc : "(null)", max,
         input_mode == 1 ? "(a password)" : text ? text : "(null)", us, mode_name(mode()));
}
void note_other(const char *which) {
    static std::atomic<int> said{0};
    if (said.fetch_add(1) >= 24) return;
    logf("keyboard call: IVROverlay::%s with KLVR_KEYBOARD %s", which, mode_name(mode()));
}
#define KLVR_NOTE_CALL(...) note_call(__VA_ARGS__)
#define KLVR_NOTE_OTHER(which) note_other(which)
#else
#define KLVR_NOTE_CALL(...) ((void)0)
#define KLVR_NOTE_OTHER(which) ((void)0)
#endif

struct Keyboard {
    bool open = false, platform = false, done_key = true;
    bool global = false;                                            // posts the _Global pair (IVROverlay_024 on)
    vr::VROverlayHandle_t overlay = vr::k_ulOverlayHandleInvalid;   // invalid: the scene app's keyboard
    uint64_t user = 0;
    uint32_t char_max = 0;
    std::string text;                                               // what GetKeyboardText answers
};
// Taken before the event and overlay locks (push_event, push_overlay_event), never after them.
std::mutex g_mu;
Keyboard g_kb;
char g_reply[4096];   // the platform's answer, under g_mu
const vr::VROverlayHandle_t kScene = vr::k_ulOverlayHandleInvalid;

// An event waiting for room in its queue: the global one (kScene) or an overlay's.
struct Pending {
    vr::VROverlayHandle_t queue;
    vr::EVREventType type;
    vr::VREvent_Data_t data;
};
std::deque<Pending> g_pending;   // under g_mu, oldest first, across keyboards
const size_t kRoom = 32;         // released only while its queue holds fewer than this

bool continuation(char c) { return ((unsigned char)c & 0xC0) == 0x80; }
size_t lead_len(char c) {
    unsigned char u = (unsigned char)c;
    return u >= 0xF0 ? 4 : u >= 0xE0 ? 3 : u >= 0xC0 ? 2 : 1;
}
// Bytes in the character that starts at s[i], within s (a stray byte is one character).
size_t char_len(const std::string &s, size_t i) {
    size_t n = lead_len(s[i]), k = 1;
    while (k < n && i + k < s.size() && continuation(s[i + k])) k++;
    return k;
}

void post_to_locked(vr::VROverlayHandle_t queue, vr::EVREventType type, const char *input, size_t n) {
    Pending p;
    p.queue = queue;
    p.type = type;
    memset(&p.data, 0, sizeof p.data);
    memcpy(p.data.keyboard.cNewInput, input, n);   // n <= 4: the NUL and the rest stay zero
    p.data.keyboard.uUserValue = g_kb.user;
    p.data.keyboard.overlayHandle = g_kb.overlay;
    g_pending.push_back(p);
}
// One of this keyboard's events, to its own queue.
void post_locked(vr::EVREventType type, const char *input = "", size_t n = 0) { post_to_locked(g_kb.overlay, type, input, n); }
// KeyboardOpened_Global / KeyboardClosed_Global: always the global queue, overlayHandle saying whose keyboard it is.
void post_global_locked(vr::EVREventType type) {
    if (g_kb.global) post_to_locked(kScene, type, "", 0);
}
void close_locked() {
    post_locked(vr::VREvent_KeyboardClosed);
    post_global_locked(vr::VREvent_KeyboardClosed_Global);
    g_kb.open = g_kb.platform = false;
}

// Moves waiting events into their queues while each has room, in order.
void release_locked() {
    while (!g_pending.empty()) {
        const Pending &p = g_pending.front();
        if (p.queue != kScene) {
            size_t n = overlay_event_count(p.queue);
            if (n == SIZE_MAX) { g_pending.pop_front(); continue; }   // the overlay is gone, and its queue with it
            if (n >= kRoom) return;
            push_overlay_event(p.queue, p.type, &p.data);
        } else {
            if (event_count() >= kRoom) return;
            push_event(p.type, kHmd, &p.data);
        }
        g_pending.pop_front();
    }
}

// The user is done and the text is `typed`: type the edit from the text the
// game has, key by key, then Done and Closed.
void finish_locked(std::string typed) {
    if (g_kb.char_max) {   // at most char_max characters, cut on a character
        size_t i = 0;
        for (uint32_t chars = 0; i < typed.size() && chars < g_kb.char_max; chars++) i += char_len(typed, i);
        typed.resize(i);
    }
    const std::string &had = g_kb.text;
    size_t same = 0;
    while (same < had.size() && same < typed.size() && had[same] == typed[same]) same++;
    while (same > 0 && ((same < had.size() && continuation(had[same])) || (same < typed.size() && continuation(typed[same]))))
        same--;   // back to a character both share whole
    for (size_t i = same; i < had.size(); i += char_len(had, i)) post_locked(vr::VREvent_KeyboardCharInput, "\b", 1);
    for (size_t i = same, n; i < typed.size(); i += n) {
        n = char_len(typed, i);   // one character, at most 4 bytes
        post_locked(vr::VREvent_KeyboardCharInput, typed.data() + i, n);
    }
    g_kb.text = typed;
    if (g_kb.done_key) post_locked(vr::VREvent_KeyboardDone);
    close_locked();
}

vr::EVROverlayError show(vr::VROverlayHandle_t overlay, uint32_t input_mode, uint32_t line_mode, uint32_t flags,
                         const char *description, uint32_t char_max, const char *existing, uint64_t user,
                         bool global) {
    if (overlay != vr::k_ulOverlayHandleInvalid && !overlay_exists(overlay)) return vr::VROverlayError_UnknownOverlay;
    std::lock_guard<std::mutex> l(g_mu);
    if (g_kb.open) return vr::VROverlayError_KeyboardAlreadyInUse;
    g_kb = Keyboard();
    g_kb.open = true;
    g_kb.done_key = !(flags & vr::KeyboardFlag_HideDoneKey);
    g_kb.global = global;
    g_kb.overlay = overlay;
    g_kb.user = user;
    g_kb.char_max = char_max;
    g_kb.text = existing ? existing : "";
    static int said;   // under g_mu
    if (said < 8) {
        said++;
        bool secret = input_mode == vr::k_EGamepadTextInputModePassword;
        char most[32] = "any number of";
        if (char_max) snprintf(most, sizeof most, "up to %u", char_max);
        logf("ShowKeyboard%s: \"%s\", %s characters, starting from \"%s\" (%s%s)",
             overlay != vr::k_ulOverlayHandleInvalid ? "ForOverlay" : "", description ? description : "", most,
             secret ? "(a password)" : g_kb.text.c_str(), line_mode ? "several lines" : "one line",
             flags & vr::KeyboardFlag_Minimal ? ", minimal" : "");
    }
    post_global_locked(vr::VREvent_KeyboardOpened_Global);
    if (mode() == Mode::Platform) {
        klvr_text_request r = { input_mode, line_mode, char_max, description ? description : "", g_kb.text.c_str() };
        if (klvr_plat_text_begin(&r)) {
            g_kb.platform = true;
            release_locked();
            return vr::VROverlayError_None;
        }
        static std::atomic<bool> said_none{false};
        if (!said_none.exchange(true)) logf("ShowKeyboard: the platform has no text entry; answering with the game's own text");
    }
    finish_locked(g_kb.text);
    release_locked();
    return vr::VROverlayError_None;
}
} // namespace

namespace klvr {
bool keyboard_on() { return mode() != Mode::Off; }
void keyboard_pump() {
#if defined(_WIN32)
    // Airlock, Windows build only: the mode can change while a keyboard is open (the control file's "keyboard"), so a
    // keyboard the platform took is finished by the platform whatever the mode is now, and its events still go out.
    std::lock_guard<std::mutex> l(g_mu);
    if (g_kb.open && g_kb.platform) {
#else
    if (mode() == Mode::Off) return;
    std::lock_guard<std::mutex> l(g_mu);
    if (mode() == Mode::Platform && g_kb.open && g_kb.platform) {
#endif
        memset(g_reply, 0, sizeof g_reply);
        int r = klvr_plat_text_poll(g_reply, sizeof g_reply);
        if (r < 0) {   // dismissed: closed, and the text stays the game's
            close_locked();
        } else if (r > 0) {
            g_reply[sizeof g_reply - 1] = 0;
            std::string text = g_reply;
            size_t lead = text.size();   // a character the platform's cut left unfinished goes
            while (lead > 0 && continuation(text[lead - 1])) lead--;
            if (lead > 0 && text.size() - (lead - 1) < lead_len(text[lead - 1])) text.resize(lead - 1);
            finish_locked(text);
        }
    }
    release_locked();
}
} // namespace klvr

namespace klvr { namespace impl {
// The newest signature (EKeyboardFlags, IVROverlay_024 on, which also hears the
// _Global pair), then the SDK 1.x one (bUseMinimalMode, whose true is
// KeyboardFlag_Minimal), and the two before it.
vr::EVROverlayError IVROverlay__ShowKeyboard(void *, vr::EGamepadTextInputMode m, vr::EGamepadTextInputLineMode lm,
                                            uint32_t flags, const char *desc, uint32_t max, const char *text,
                                            uint64_t user) {
    KLVR_NOTE_CALL("ShowKeyboard", kScene, m, lm, flags, true, desc, max, text, user, true);
    if (mode() == Mode::Off) { klvr_unimplemented("IVROverlay", "ShowKeyboard"); return (vr::EVROverlayError)1; }
    return show(kScene, m, lm, flags, desc, max, text, user, true);
}
vr::EVROverlayError IVROverlay__ShowKeyboard__v022(void *, vr::EGamepadTextInputMode m, vr::EGamepadTextInputLineMode lm,
                                                  const char *desc, uint32_t max, const char *text, bool minimal,
                                                  uint64_t user) {
    KLVR_NOTE_CALL("ShowKeyboard (SDK 1.x, IVROverlay_007-022)", kScene, m, lm, minimal, false, desc, max, text, user, true);
    if (mode() == Mode::Off) { klvr_unimplemented("IVROverlay", "ShowKeyboard__v022"); return (vr::EVROverlayError)1; }
    return show(kScene, m, lm, minimal ? vr::KeyboardFlag_Minimal : 0, desc, max, text, user, false);
}
vr::VROverlayError IVROverlay__ShowKeyboard__v006(void *, vr::EGamepadTextInputMode m, vr::EGamepadTextInputLineMode lm,
                                                 const char *desc, uint32_t max, const char *text, bool minimal,
                                                 uint64_t user) {
    KLVR_NOTE_CALL("ShowKeyboard (IVROverlay_006)", kScene, m, lm, minimal, false, desc, max, text, user, true);
    if (mode() == Mode::Off) { klvr_unimplemented("IVROverlay", "ShowKeyboard__v006"); return (vr::VROverlayError)1; }
    return show(kScene, m, lm, minimal ? vr::KeyboardFlag_Minimal : 0, desc, max, text, user, false);
}
vr::VROverlayError IVROverlay__ShowKeyboard__v005(void *, vr::EGamepadTextInputMode m, vr::EGamepadTextInputLineMode lm,
                                                 const char *desc, uint32_t max, const char *text, bool minimal) {
    KLVR_NOTE_CALL("ShowKeyboard (IVROverlay_005)", kScene, m, lm, minimal, false, desc, max, text, 0, false);
    if (mode() == Mode::Off) { klvr_unimplemented("IVROverlay", "ShowKeyboard__v005"); return (vr::VROverlayError)1; }
    return show(kScene, m, lm, minimal ? vr::KeyboardFlag_Minimal : 0, desc, max, text, 0, false);
}
vr::EVROverlayError IVROverlay__ShowKeyboardForOverlay(void *, vr::VROverlayHandle_t h, vr::EGamepadTextInputMode m,
                                                      vr::EGamepadTextInputLineMode lm, uint32_t flags,
                                                      const char *desc, uint32_t max, const char *text, uint64_t user) {
    KLVR_NOTE_CALL("ShowKeyboardForOverlay", h, m, lm, flags, true, desc, max, text, user, true);
    if (mode() == Mode::Off) { klvr_unimplemented("IVROverlay", "ShowKeyboardForOverlay"); return (vr::EVROverlayError)1; }
    return show(h, m, lm, flags, desc, max, text, user, true);
}
vr::EVROverlayError IVROverlay__ShowKeyboardForOverlay__v022(void *, vr::VROverlayHandle_t h, vr::EGamepadTextInputMode m,
                                                            vr::EGamepadTextInputLineMode lm, const char *desc,
                                                            uint32_t max, const char *text, bool minimal, uint64_t user) {
    KLVR_NOTE_CALL("ShowKeyboardForOverlay (SDK 1.x)", h, m, lm, minimal, false, desc, max, text, user, true);
    if (mode() == Mode::Off) {
        klvr_unimplemented("IVROverlay", "ShowKeyboardForOverlay__v022");
        return (vr::EVROverlayError)1;
    }
    return show(h, m, lm, minimal ? vr::KeyboardFlag_Minimal : 0, desc, max, text, user, false);
}
vr::VROverlayError IVROverlay__ShowKeyboardForOverlay__v006(void *, vr::VROverlayHandle_t h, vr::EGamepadTextInputMode m,
                                                           vr::EGamepadTextInputLineMode lm, const char *desc,
                                                           uint32_t max, const char *text, bool minimal, uint64_t user) {
    KLVR_NOTE_CALL("ShowKeyboardForOverlay (IVROverlay_006)", h, m, lm, minimal, false, desc, max, text, user, true);
    if (mode() == Mode::Off) {
        klvr_unimplemented("IVROverlay", "ShowKeyboardForOverlay__v006");
        return (vr::VROverlayError)1;
    }
    return show(h, m, lm, minimal ? vr::KeyboardFlag_Minimal : 0, desc, max, text, user, false);
}

uint32_t IVROverlay__GetKeyboardText(void *, char *buf, uint32_t size) {
    KLVR_NOTE_OTHER("GetKeyboardText");
    if (mode() == Mode::Off) { klvr_unimplemented("IVROverlay", "GetKeyboardText"); return 0; }
    std::lock_guard<std::mutex> l(g_mu);
    return put_string(g_kb.text.c_str(), buf, size);
}

void IVROverlay__HideKeyboard(void *) {
    KLVR_NOTE_OTHER("HideKeyboard");
#if defined(_WIN32)
    {   // Airlock, Windows build only: a keyboard opened before the mode went off is still taken down.
        std::lock_guard<std::mutex> l(g_mu);
        if (g_kb.open) {
            if (g_kb.platform) klvr_plat_text_end();
            close_locked();
            release_locked();
            return;
        }
    }
#endif
    if (mode() == Mode::Off) { klvr_unimplemented("IVROverlay", "HideKeyboard"); return; }
    std::lock_guard<std::mutex> l(g_mu);
    if (!g_kb.open) return;   // already closed: nothing to say twice
    if (g_kb.platform) klvr_plat_text_end();
    close_locked();
    release_locked();
}
}} // namespace klvr::impl
