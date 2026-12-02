// IVRSystem: what the headset and controllers are, where they are, and the
// display's optics.
#include <atomic>
#include <cmath>
#include "klvr_internal.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>

using namespace klvr;
namespace klvr { float klvr_game_hz(float panel); }

// ---- Airlock: focus, pause and quit (KLVR_FOCUS_EVENTS=1) -------------------
// Fallout 4 VR shim pack, item 3 (docs/FALLOUT4VR.md, step 10). SteamVR tells a
// game when the user leaves it for the dashboard (VREvent_InputFocusCaptured,
// VREvent_DashboardActivated; ShouldApplicationPause true, IsInputAvailable
// false) and when to quit (VREvent_Quit, answered with AcknowledgeQuit_Exiting,
// or with AcknowledgeQuit_UserPrompt by a game that asks the user first).
// On the headset the dashboard is visionOS taking the user away, which the
// platform reports (klvr_plat_app_focus). Each change is posted once, as the
// game next polls events or asks. InputFocusCaptured and InputFocusReleased
// are the pair games still act on, whatever the header's DEPRECATED says
// (SteamVR's Unity plugin, for one, acts on them when oldPid, or pid, is 0);
// their process data is left zero, as there is no pid to name (a Windows
// game's pids are Wine's). Off, the game is never paused and always has
// input, as before.
namespace klvr {
bool focus_events() {
    static const bool on = [] {
        bool v = env_on("KLVR_FOCUS_EVENTS", false);
        if (v) logf("focus events: visionOS taking the user away is the SteamVR dashboard (KLVR_FOCUS_EVENTS)");
        return v;
    }();
    return on;
}
namespace {
std::mutex g_focus_mu;
int g_focus_told = KLVR_APP_FOREGROUND;   // what the game was last told, under g_focus_mu
// The game answered VREvent_Quit with AcknowledgeQuit_UserPrompt: it is asking
// the user (save first?), so the dashboard went and the game has input again
// while the platform still says quit. Under g_focus_mu; over once the platform
// says anything else, so a later quit is a new one.
bool g_quit_prompt = false;
const char *focus_name(int f) { return f == KLVR_APP_QUIT ? "quit" : f == KLVR_APP_BACKGROUND ? "background" : "foreground"; }
} // namespace
int app_focus() {
    std::lock_guard<std::mutex> l(g_focus_mu);   // read under it too, so the last reading is the one told
    int now = klvr_plat_app_focus();
    if (now != KLVR_APP_BACKGROUND && now != KLVR_APP_QUIT) now = KLVR_APP_FOREGROUND;
    if (g_quit_prompt) {
        if (now == KLVR_APP_QUIT) now = KLVR_APP_FOREGROUND;   // the game's prompt is up: it has the user
        else g_quit_prompt = false;
    }
    int was = g_focus_told;
    if (now == was) return now;
    vr::VREvent_Data_t d;
    memset(&d, 0, sizeof d);
    if (was == KLVR_APP_FOREGROUND) {
        push_event(vr::VREvent_InputFocusCaptured, kHmd, &d);
        push_event(vr::VREvent_DashboardActivated, kHmd, &d);
    }
    if (now == KLVR_APP_FOREGROUND) {
        push_event(vr::VREvent_DashboardDeactivated, kHmd, &d);
        push_event(vr::VREvent_InputFocusReleased, kHmd, &d);
    }
    if (now == KLVR_APP_QUIT) push_event(vr::VREvent_Quit, kHmd, &d);
    logf("focus: %s -> %s", focus_name(was), focus_name(now));
    g_focus_told = now;
    return now;
}
// AcknowledgeQuit_UserPrompt: "halts the timeout and dismisses the dashboard
// (if it was up)" (openvr.h, SDK 1.0.x). Only after a Quit the game was told.
static bool quit_prompt() {
    std::lock_guard<std::mutex> l(g_focus_mu);
    if (g_focus_told != KLVR_APP_QUIT) return false;
    vr::VREvent_Data_t d;
    memset(&d, 0, sizeof d);
    push_event(vr::VREvent_DashboardDeactivated, kHmd, &d);
    push_event(vr::VREvent_InputFocusReleased, kHmd, &d);
    logf("focus: quit -> foreground (the game is asking the user)");
    g_focus_told = KLVR_APP_FOREGROUND;
    g_quit_prompt = true;
    return true;
}
bool unsized_polls() { return keyboard_on() || focus_events(); }
} // namespace klvr

// What the game is told before it reads its events: focus changes and a
// finished keyboard (each a no-op without its knob).
static void pump_events() {
    if (focus_events()) app_focus();
    keyboard_pump();
}

namespace klvr { namespace impl {

static klvr_display display() {
    klvr_display d{};
    klvr_plat_display(&d);
    return d;
}

// ---- display --------------------------------------------------------------
void IVRSystem__GetRecommendedRenderTargetSize(void *, uint32_t *w, uint32_t *h) {
    klvr_display d = display();
    // KLVR_RENDER_SCALE multiplies the platform's recommendation. It is the
    // lever the performance work pulls, so it lives here, in the one answer
    // every renderer sizes itself from.
    float s = env_float("KLVR_RENDER_SCALE", 1.0f);
    if (w) *w = (uint32_t)std::lround(d.eye_w * s);
    if (h) *h = (uint32_t)std::lround(d.eye_h * s);
}

// OpenVR's raw projection: tangents with left negative, and top/bottom in a
// y-down sense, so "top" is the DOWN tangent negated and "bottom" is the UP
// tangent. (That is what makes the matrix below map the up edge to +1.)
void IVRSystem__GetProjectionRaw(void *, vr::EVREye eye, float *l, float *r, float *t, float *b) {
    klvr_display d = display();
    int e = eye == vr::Eye_Right ? 1 : 0;
    if (l) *l = -d.tan[e][0];
    if (r) *r = d.tan[e][1];
    // SteamVR's convention, confusing as it reads: "top" is minus the DOWN
    // tangent and "bottom" is the UP one. Games feed these straight into
    // ComposeProjection (below), where ndc y = +1 lands on tan = bottom, so
    // this is what makes the frustum they render with span U up and D down.
    // OpenComposite measured it against real SteamVR (Rift S: SteamVR top
    // -1.150 = OpenXR angleDown); the opposite mirrors each eye's frustum
    // vertically, which the game then renders and the compositor places
    // with the real one: the world sits a few degrees off and swims on pitch.
    if (t) *t = -d.tan[e][3];
    if (b) *b = d.tan[e][2];
}

// The matrix SteamVR returns: built from the raw tangents exactly as
// hellovr_vulkan's ComposeProjection does, with Direct3D depth (0..1).
vr::HmdMatrix44_t IVRSystem__GetProjectionMatrix(void *self, vr::EVREye eye, float zn, float zf) {
    float l, r, t, b;
    IVRSystem__GetProjectionRaw(self, eye, &l, &r, &t, &b);
    float idx = 1.0f / (r - l), idy = 1.0f / (b - t);
    float sx = r + l, sy = b + t;
    vr::HmdMatrix44_t m;
    memset(&m, 0, sizeof m);
    m.m[0][0] = 2 * idx; m.m[0][2] = sx * idx;
    m.m[1][1] = 2 * idy; m.m[1][2] = sy * idy;
    m.m[2][2] = -zf / (zf - zn); m.m[2][3] = -(zf * zn) / (zf - zn);
    m.m[3][2] = -1.0f;
    return m;
}

vr::HmdMatrix34_t IVRSystem__GetEyeToHeadTransform(void *, vr::EVREye eye) {
    klvr_display d = display();
    return to_mat34(to_pose(d.eye_in_head[eye == vr::Eye_Right ? 1 : 0]));
}

bool IVRSystem__ComputeDistortion(void *, vr::EVREye, float u, float v, vr::DistortionCoordinates_t *out) {
    // The platform compositor owns lens correction; to the game the display
    // is undistorted.
    if (out) {
        for (int i = 0; i < 2; i++) {
            out->rfRed[i] = out->rfGreen[i] = out->rfBlue[i] = i == 0 ? u : v;
        }
    }
    return true;
}

vr::HiddenAreaMesh_t IVRSystem__GetHiddenAreaMesh(void *, vr::EVREye, vr::EHiddenAreaMeshType) {
    // No mask: every pixel of the eye texture can be visible after the
    // compositor's reprojection. (A mask is a performance win the graphics
    // work can add later from CompositorServices' view geometry.)
    return { nullptr, 0 };
}

bool IVRSystem__GetTimeSinceLastVsync(void *, float *seconds, uint64_t *frame) {
    // The counter counts display VSYNCS, not frames the game rendered: a game
    // that times itself by vsyncs elapsed (period x counter delta) runs in slow
    // motion when it renders below the display rate if this counts its frames.
    // Vsyncs are laid on a grid phased to the frame clock's display times.
    Frame f = current_frame();
    klvr_display d = display();
    double period = d.refresh_hz > 0 ? 1.0 / d.refresh_hz : 1.0 / 90;
    static std::atomic<double> anchor{0};
    double a = anchor.load();
    if (a == 0 && f.display_time > 0) { a = f.display_time; anchor.store(a); }
    double now = klvr_plat_now();
    if (a == 0) a = now;
    double n = std::floor((now - a) / period);
    double since = (now - a) - n * period;
    if (seconds) *seconds = (float)since;
    if (frame) *frame = (uint64_t)(int64_t)(n + 1e6);   // offset keeps it positive before the anchor
    return true;
}

bool IVRSystem__IsDisplayOnDesktop(void *) { return false; }
bool IVRSystem__SetDisplayVisibility(void *, bool) { return false; }
void IVRSystem__GetOutputDevice(void *, uint64_t *dev, vr::ETextureType, void *) {
    // For Vulkan this is the VkPhysicalDevice the compositor wants. There is
    // exactly one GPU; zero tells the game to pick it itself.
    if (dev) *dev = 0;
}
void IVRSystem__GetDXGIOutputInfo(void *, int32_t *idx) { if (idx) *idx = 0; }

// ---- tracking -------------------------------------------------------------
void IVRSystem__GetDeviceToAbsoluteTrackingPose(void *, vr::ETrackingUniverseOrigin u,
                                                float seconds_from_now,
                                                vr::TrackedDevicePose_t *poses, uint32_t count) {
    device_poses(klvr_plat_now() + seconds_from_now, u, poses, count);
}

void IVRSystem__ResetSeatedZeroPose(void *) {
    reset_seated_zero();
    push_event(vr::VREvent_SeatedZeroPoseReset, kHmd);
}

vr::HmdMatrix34_t IVRSystem__GetSeatedZeroPoseToStandingAbsoluteTrackingPose(void *) {
    return to_mat34(pinv(universe_from_floor(vr::TrackingUniverseSeated)));
}

vr::HmdMatrix34_t IVRSystem__GetRawZeroPoseToStandingAbsoluteTrackingPose(void *) {
    return identity34();
}

uint32_t IVRSystem__GetSortedTrackedDeviceIndicesOfClass(void *self, vr::ETrackedDeviceClass cls,
                                                         vr::TrackedDeviceIndex_t *out, uint32_t cap,
                                                         vr::TrackedDeviceIndex_t relative_to) {
    (void)relative_to;
    uint32_t n = 0;
    for (vr::TrackedDeviceIndex_t d = 0; d < kDeviceCount; d++) {
        if (IVRSystem__GetTrackedDeviceClass(self, d) != cls) continue;
        if (out && n < cap) out[n] = d;
        n++;
    }
    return n;
}

vr::EDeviceActivityLevel IVRSystem__GetTrackedDeviceActivityLevel(void *, vr::TrackedDeviceIndex_t) {
    return vr::k_EDeviceActivityLevel_UserInteraction;
}

void IVRSystem__ApplyTransform(void *, vr::TrackedDevicePose_t *out, const vr::TrackedDevicePose_t *in,
                               const vr::HmdMatrix34_t *xf) {
    if (!out || !in || !xf) return;
    *out = *in;
    Pose p = pmul(from_mat34(in->mDeviceToAbsoluteTracking), from_mat34(*xf));
    out->mDeviceToAbsoluteTracking = to_mat34(p);
}

vr::TrackedDeviceIndex_t IVRSystem__GetTrackedDeviceIndexForControllerRole(void *, vr::ETrackedControllerRole role) {
    if (role == vr::TrackedControllerRole_LeftHand) return kLeftHand;
    if (role == vr::TrackedControllerRole_RightHand) return kRightHand;
    return vr::k_unTrackedDeviceIndexInvalid;
}

vr::ETrackedControllerRole IVRSystem__GetControllerRoleForTrackedDeviceIndex(void *, vr::TrackedDeviceIndex_t d) {
    if (d == kLeftHand) return vr::TrackedControllerRole_LeftHand;
    if (d == kRightHand) return vr::TrackedControllerRole_RightHand;
    return vr::TrackedControllerRole_Invalid;
}

vr::ETrackedDeviceClass IVRSystem__GetTrackedDeviceClass(void *, vr::TrackedDeviceIndex_t d) {
    if (d == kHmd) return vr::TrackedDeviceClass_HMD;
    if (d == kLeftHand || d == kRightHand) return vr::TrackedDeviceClass_Controller;
    return vr::TrackedDeviceClass_Invalid;
}

bool IVRSystem__IsTrackedDeviceConnected(void *, vr::TrackedDeviceIndex_t d) {
    if (d == kHmd) return true;
    int hand = hand_of_device(d);
    if (hand < 0) return false;
    klvr_controller c{};
    klvr_plat_controller(hand, &c);
    return c.connected != 0;
}

// ---- properties -----------------------------------------------------------
//
// The controllers present themselves as Oculus Touch. Alyx ships default
// bindings for Touch, and the PSVR2 Sense layout (stick, two face buttons,
// trigger, grip, capacitive touch) is the same shape. KLVR_CONTROLLER_TYPE
// swaps the type (e.g. "knuckles") without a rebuild.
static std::string controller_type() {
    const char *v = getenv("KLVR_CONTROLLER_TYPE");
    return v && *v ? v : "oculus_touch";
}

// Airlock: KLVR_HMD_IDENTITY (Fallout 4 VR shim pack, item 2). Fallout 4 VR
// picks its controller scheme once, at start, from the devices' identity
// strings: a system it does not know gets a reduced scheme (A/X and the stick
// clicks dead), while one that reports "oculus" as its tracking system with a
// Joystick axis 0 gets the Touch scheme (FALLOUT4VR.md section 2: f4ovr_improvements,
// xrizer #365 and PR #430). A preset gives the headset the strings both xrizer
// configurations that got the full scheme reported (oculus / Oculus / Oculus
// Quest2, serial WMHD315M3010GV, a Rift-era serial: the game's last build is
// from 2018), and makes the controllers its Touch controllers whatever
// KLVR_CONTROLLER_TYPE says. The two differ only in the HMD's own
// Prop_ControllerType_String, and which string the game keys on is not known
// yet, so that is the preset: "rift" (xrizer PR #430) or "oculus_touch" (the
// #365 root-cause comment); step 5 compares them with every other string
// equal. Unset or unknown, the headset stays klepton's Apple Vision Pro, which
// is what Alyx has always seen.
struct Identity {
    const char *name;                  // the KLVR_HMD_IDENTITY value
    const char *hmd_controller_type;   // the HMD's Prop_ControllerType_String
    int32_t     axis0;                 // the controllers' Prop_Axis0Type_Int32
};
static const Identity kIdentities[] = {
    { "oculus_rift", "rift", vr::k_eControllerAxis_Joystick },
    { "oculus_touch", "oculus_touch", vr::k_eControllerAxis_Joystick },
};
// The headset's serial, as those configurations reported it. SteamVR's Oculus
// driver names each Touch controller after its headset and registers every
// device as "oculus/<serial>". (An identifier, not code: nothing of xrizer's
// GPL source is used.)
#define KLVR_OCULUS_SERIAL "WMHD315M3010GV"

static const Identity *hmd_identity() {
    static const Identity *const id = []() -> const Identity * {
        const char *v = getenv("KLVR_HMD_IDENTITY");
        if (!v || !*v) return nullptr;
        for (const Identity &i : kIdentities)
            if (!strcmp(v, i.name)) {
                logf("HMD identity %s: Oculus Quest2 %s with Touch controllers, ControllerType \"%s\" on the HMD", i.name,
                     KLVR_OCULUS_SERIAL, i.hmd_controller_type);
                return &i;
            }
        logf("KLVR_HMD_IDENTITY=%s is not a preset (oculus_rift, oculus_touch): the HMD stays klepton's", v);
        return nullptr;
    }();
    return id;
}

// A preset's identity strings; nullptr for every other property, which keeps
// its usual answer.
static const char *identity_prop(const Identity &id, vr::TrackedDeviceIndex_t d, vr::ETrackedDeviceProperty p) {
    if (d == kHmd) {
        switch (p) {
        case vr::Prop_TrackingSystemName_String: return "oculus";
        case vr::Prop_ModelNumber_String: return "Oculus Quest2";
        case vr::Prop_ManufacturerName_String: return "Oculus";
        case vr::Prop_SerialNumber_String: return KLVR_OCULUS_SERIAL;
        case vr::Prop_RegisteredDeviceType_String: return "oculus/" KLVR_OCULUS_SERIAL;
        case vr::Prop_ControllerType_String: return id.hmd_controller_type;
        case vr::Prop_ExpectedControllerType_String: return "oculus_touch";
        default: return nullptr;
        }
    }
    int hand = hand_of_device(d);
    if (hand < 0) return nullptr;
    switch (p) {
    case vr::Prop_TrackingSystemName_String: return "oculus";
    case vr::Prop_ModelNumber_String: return hand ? "Oculus Quest2 (Right Controller)" : "Oculus Quest2 (Left Controller)";
    case vr::Prop_ManufacturerName_String: return "Oculus";
    case vr::Prop_SerialNumber_String: return hand ? KLVR_OCULUS_SERIAL "_Controller_Right" : KLVR_OCULUS_SERIAL "_Controller_Left";
    case vr::Prop_RenderModelName_String: return hand ? "oculus_quest2_controller_right" : "oculus_quest2_controller_left";
    case vr::Prop_RegisteredDeviceType_String:
        return hand ? "oculus/" KLVR_OCULUS_SERIAL "_Controller_Right" : "oculus/" KLVR_OCULUS_SERIAL "_Controller_Left";
    case vr::Prop_ControllerType_String: return "oculus_touch";
    case vr::Prop_InputProfilePath_String: return "{oculus}/input/touch_profile.json";
    default: return nullptr;
    }
}

static const char *string_prop(vr::TrackedDeviceIndex_t d, vr::ETrackedDeviceProperty p, std::string &tmp) {
    bool left = d == kLeftHand;
    if (const Identity *id = hmd_identity())
        if (const char *s = identity_prop(*id, d, p)) return s;
    if (d == kHmd) {
        switch (p) {
        case vr::Prop_TrackingSystemName_String: return "klepton";
        case vr::Prop_ModelNumber_String: return "Apple Vision Pro";
        case vr::Prop_ManufacturerName_String: return "Apple";
        case vr::Prop_SerialNumber_String: return "AVP-KLEPTON-0";
        case vr::Prop_RenderModelName_String: return "generic_hmd";
        case vr::Prop_RegisteredDeviceType_String: return "klepton/AVP-KLEPTON-0";
        case vr::Prop_ExpectedControllerType_String: tmp = controller_type(); return tmp.c_str();
        case vr::Prop_InputProfilePath_String: return "{klepton}/input/hmd_profile.json";
        default: return nullptr;
        }
    }
    if (hand_of_device(d) < 0) return nullptr;
    bool touch = controller_type() == "oculus_touch";
    switch (p) {
    case vr::Prop_TrackingSystemName_String: return touch ? "oculus" : "klepton";
    case vr::Prop_ModelNumber_String:
        return touch ? (left ? "Oculus Quest2 (Left Controller)" : "Oculus Quest2 (Right Controller)")
                     : (left ? "PSVR2 Sense (Left)" : "PSVR2 Sense (Right)");
    case vr::Prop_ManufacturerName_String: return touch ? "Oculus" : "Sony";
    case vr::Prop_SerialNumber_String: return left ? "SENSE-LEFT" : "SENSE-RIGHT";
    case vr::Prop_RenderModelName_String:
        return touch ? (left ? "oculus_quest2_controller_left" : "oculus_quest2_controller_right")
                     : (left ? "sense_left" : "sense_right");
    case vr::Prop_RegisteredDeviceType_String:
        return left ? "oculus/SENSE-LEFT_Controller_Left" : "oculus/SENSE-RIGHT_Controller_Right";
    case vr::Prop_ControllerType_String: tmp = controller_type(); return tmp.c_str();
    case vr::Prop_InputProfilePath_String:
        tmp = touch ? "{oculus}/input/touch_profile.json" : "{klepton}/input/" + controller_type() + "_profile.json";
        return tmp.c_str();
    default: return nullptr;
    }
}

uint32_t IVRSystem__GetStringTrackedDeviceProperty(void *, vr::TrackedDeviceIndex_t d, vr::ETrackedDeviceProperty p,
                                                   char *buf, uint32_t size, vr::ETrackedPropertyError *err) {
    std::string tmp;
    const char *s = string_prop(d, p, tmp);
    if (!s) {
        if (err) *err = d < kDeviceCount ? vr::TrackedProp_UnknownProperty : vr::TrackedProp_InvalidDevice;
        if (buf && size) buf[0] = 0;
        return 0;
    }
    uint32_t need = put_string(s, buf, size);
    if (err) *err = need > size ? vr::TrackedProp_BufferTooSmall : vr::TrackedProp_Success;
    return need;
}

float IVRSystem__GetFloatTrackedDeviceProperty(void *, vr::TrackedDeviceIndex_t d, vr::ETrackedDeviceProperty p,
                                               vr::ETrackedPropertyError *err) {
    if (err) *err = vr::TrackedProp_Success;
    if (d == kHmd) {
        klvr_display disp = display();
        switch (p) {
        case vr::Prop_DisplayFrequency_Float: return klvr_game_hz(disp.refresh_hz > 0 ? disp.refresh_hz : 90.0f);
        case vr::Prop_UserIpdMeters_Float: {
            Vec3 a = to_pose(disp.eye_in_head[0]).p, b = to_pose(disp.eye_in_head[1]).p;
            Vec3 dd = vsub(b, a);
            return std::sqrt(dd.x * dd.x + dd.y * dd.y + dd.z * dd.z);
        }
        case vr::Prop_SecondsFromVsyncToPhotons_Float: return 0.0f;
        case vr::Prop_UserHeadToEyeDepthMeters_Float: return 0.0f;
        default: break;
        }
    }
    if (hand_of_device(d) >= 0 && p == vr::Prop_DeviceBatteryPercentage_Float) return 1.0f;
    if (err) *err = d < kDeviceCount ? vr::TrackedProp_UnknownProperty : vr::TrackedProp_InvalidDevice;
    return 0.0f;
}

int32_t IVRSystem__GetInt32TrackedDeviceProperty(void *self, vr::TrackedDeviceIndex_t d, vr::ETrackedDeviceProperty p,
                                                 vr::ETrackedPropertyError *err) {
    if (err) *err = vr::TrackedProp_Success;
    if (p == vr::Prop_DeviceClass_Int32 && d < kDeviceCount) return IVRSystem__GetTrackedDeviceClass(self, d);
    int hand = hand_of_device(d);
    if (hand >= 0) {
        switch (p) {
        case vr::Prop_ControllerRoleHint_Int32:
            return hand == 0 ? vr::TrackedControllerRole_LeftHand : vr::TrackedControllerRole_RightHand;
        case vr::Prop_Axis0Type_Int32: {
            const Identity *id = hmd_identity();
            return id ? id->axis0 : vr::k_eControllerAxis_Joystick;
        }
        case vr::Prop_Axis1Type_Int32: return vr::k_eControllerAxis_Trigger;
        case vr::Prop_Axis2Type_Int32: return vr::k_eControllerAxis_Trigger;
        case vr::Prop_Axis3Type_Int32:
        case vr::Prop_Axis4Type_Int32: return vr::k_eControllerAxis_None;
        default: break;
        }
    }
    if (err) *err = d < kDeviceCount ? vr::TrackedProp_UnknownProperty : vr::TrackedProp_InvalidDevice;
    return 0;
}

uint64_t IVRSystem__GetUint64TrackedDeviceProperty(void *, vr::TrackedDeviceIndex_t d, vr::ETrackedDeviceProperty p,
                                                   vr::ETrackedPropertyError *err) {
    if (err) *err = vr::TrackedProp_Success;
    if (p == vr::Prop_CurrentUniverseId_Uint64 && d == kHmd) return 1;
    if (hand_of_device(d) >= 0 && p == vr::Prop_SupportedButtons_Uint64) {
        return vr::ButtonMaskFromId(vr::k_EButton_System) | vr::ButtonMaskFromId(vr::k_EButton_ApplicationMenu) |
               vr::ButtonMaskFromId(vr::k_EButton_Grip) | vr::ButtonMaskFromId(vr::k_EButton_A) |
               vr::ButtonMaskFromId(vr::k_EButton_Axis0) | vr::ButtonMaskFromId(vr::k_EButton_Axis1) |
               vr::ButtonMaskFromId(vr::k_EButton_Axis2);
    }
    if (err) *err = d < kDeviceCount ? vr::TrackedProp_UnknownProperty : vr::TrackedProp_InvalidDevice;
    return 0;
}

bool IVRSystem__GetBoolTrackedDeviceProperty(void *, vr::TrackedDeviceIndex_t d, vr::ETrackedDeviceProperty p,
                                             vr::ETrackedPropertyError *err) {
    if (err) *err = vr::TrackedProp_Success;
    switch (p) {
    case vr::Prop_DeviceIsWireless_Bool: return true;
    case vr::Prop_DeviceIsCharging_Bool: return false;
    case vr::Prop_DeviceProvidesBatteryStatus_Bool: return false;
    case vr::Prop_HasDisplayComponent_Bool: return d == kHmd;
    case vr::Prop_HasControllerComponent_Bool: return hand_of_device(d) >= 0;
    case vr::Prop_HasCameraComponent_Bool: return false;
    case vr::Prop_HasDriverDirectModeComponent_Bool: return true;   // as a SteamVR direct-mode HMD; Alyx reads it
    case vr::Prop_HasVirtualDisplayComponent_Bool: return false;
    default: break;
    }
    if (err) *err = d < kDeviceCount ? vr::TrackedProp_UnknownProperty : vr::TrackedProp_InvalidDevice;
    return false;
}

vr::HmdMatrix34_t IVRSystem__GetMatrix34TrackedDeviceProperty(void *, vr::TrackedDeviceIndex_t d, vr::ETrackedDeviceProperty,
                                                              vr::ETrackedPropertyError *err) {
    if (err) *err = d < kDeviceCount ? vr::TrackedProp_UnknownProperty : vr::TrackedProp_InvalidDevice;
    return identity34();
}

uint32_t IVRSystem__GetArrayTrackedDeviceProperty(void *, vr::TrackedDeviceIndex_t d, vr::ETrackedDeviceProperty,
                                                  vr::PropertyTypeTag_t, void *, uint32_t, vr::ETrackedPropertyError *err) {
    if (err) *err = d < kDeviceCount ? vr::TrackedProp_UnknownProperty : vr::TrackedProp_InvalidDevice;
    return 0;
}

const char *IVRSystem__GetPropErrorNameFromEnum(void *, vr::ETrackedPropertyError e) {
    switch (e) {
    case vr::TrackedProp_Success: return "TrackedProp_Success";
    case vr::TrackedProp_UnknownProperty: return "TrackedProp_UnknownProperty";
    case vr::TrackedProp_InvalidDevice: return "TrackedProp_InvalidDevice";
    case vr::TrackedProp_BufferTooSmall: return "TrackedProp_BufferTooSmall";
    default: return "TrackedProp_Error";
    }
}

// ---- events ---------------------------------------------------------------
bool IVRSystem__PollNextEvent(void *, vr::VREvent_t *e, uint32_t size) {
    pump_events();
    return pop_event(e, size);
}

bool IVRSystem__PollNextEventWithPose(void *self, vr::ETrackingUniverseOrigin u, vr::VREvent_t *e,
                                      uint32_t size, vr::TrackedDevicePose_t *pose) {
    pump_events();
    if (!pop_event(e, size)) return false;
    if (pose) {
        vr::TrackedDevicePose_t all[kDeviceCount];
        device_poses(klvr_plat_now(), u, all, kDeviceCount);
        if (e && e->trackedDeviceIndex < kDeviceCount) *pose = all[e->trackedDeviceIndex];
        else memset(pose, 0, sizeof *pose);
    }
    (void)self;
    return true;
}

// Airlock: IVRSystem_003..010 (the versions before IVRSystem_011) pass no size; their
// VREvent_t is shorter than this header's (kUnsizedEventBytes). Only with a knob that
// posts events such a game must hear (unsized_polls()); otherwise the stubs they were.
bool IVRSystem__PollNextEvent__v010(void *self, vr::VREvent_t *e) {
    if (!unsized_polls()) { klvr_unimplemented("IVRSystem", "PollNextEvent__v010"); return false; }
    return IVRSystem__PollNextEvent(self, e, kUnsizedEventBytes);
}
bool IVRSystem__PollNextEventWithPose__v010(void *self, vr::ETrackingUniverseOrigin u, vr::VREvent_t *e,
                                           vr::TrackedDevicePose_t *pose) {
    if (!unsized_polls()) { klvr_unimplemented("IVRSystem", "PollNextEventWithPose__v010"); return false; }
    return IVRSystem__PollNextEventWithPose(self, u, e, kUnsizedEventBytes, pose);
}
bool IVRSystem__PollNextEventWithPose__v007(void *self, vr::TrackingUniverseOrigin u, vr::VREvent_t *e,
                                           vr::TrackedDevicePose_t *pose) {
    if (!unsized_polls()) { klvr_unimplemented("IVRSystem", "PollNextEventWithPose__v007"); return false; }
    return IVRSystem__PollNextEventWithPose(self, (vr::ETrackingUniverseOrigin)u, e, kUnsizedEventBytes, pose);
}

const char *IVRSystem__GetEventTypeNameFromEnum(void *, vr::EVREventType e) {
    static char buf[32];
    snprintf(buf, sizeof buf, "VREvent_%d", (int)e);
    return buf;
}

const char *IVRSystem__GetButtonIdNameFromEnum(void *, vr::EVRButtonId b) {
    switch (b) {
    case vr::k_EButton_System: return "k_EButton_System";
    case vr::k_EButton_ApplicationMenu: return "k_EButton_ApplicationMenu";
    case vr::k_EButton_Grip: return "k_EButton_Grip";
    case vr::k_EButton_A: return "k_EButton_A";
    case vr::k_EButton_Axis0: return "k_EButton_Axis0";
    case vr::k_EButton_Axis1: return "k_EButton_Axis1";
    case vr::k_EButton_Axis2: return "k_EButton_Axis2";
    default: return "k_EButton_Unknown";
    }
}

const char *IVRSystem__GetControllerAxisTypeNameFromEnum(void *, vr::EVRControllerAxisType t) {
    switch (t) {
    case vr::k_eControllerAxis_Joystick: return "k_eControllerAxis_Joystick";
    case vr::k_eControllerAxis_Trigger: return "k_eControllerAxis_Trigger";
    case vr::k_eControllerAxis_TrackPad: return "k_eControllerAxis_TrackPad";
    default: return "k_eControllerAxis_None";
    }
}

// ---- legacy input ---------------------------------------------------------
bool IVRSystem__GetControllerState(void *, vr::TrackedDeviceIndex_t d, vr::VRControllerState_t *out, uint32_t size) {
    int hand = hand_of_device(d);
    if (!out || hand < 0) return false;
    vr::VRControllerState_t s;
    legacy_controller_state(hand, &s);
    memcpy(out, &s, size < sizeof s ? size : sizeof s);
    return true;
}

bool IVRSystem__GetControllerStateWithPose(void *self, vr::ETrackingUniverseOrigin u, vr::TrackedDeviceIndex_t d,
                                           vr::VRControllerState_t *out, uint32_t size, vr::TrackedDevicePose_t *pose) {
    if (!IVRSystem__GetControllerState(self, d, out, size)) return false;
    if (pose) {
        vr::TrackedDevicePose_t all[kDeviceCount];
        device_poses(klvr_plat_now(), u, all, kDeviceCount);
        *pose = all[d];
    }
    return true;
}

void IVRSystem__TriggerHapticPulse(void *, vr::TrackedDeviceIndex_t d, uint32_t axis, unsigned short us) {
    int hand = hand_of_device(d);
    if (hand >= 0) legacy_haptic_pulse(hand, axis, us);
}

// ---- focus, pause, misc ---------------------------------------------------
// Airlock: with KLVR_FOCUS_EVENTS=1 these follow the platform's focus (see
// app_focus above); IsInputFocusCapturedByAnotherProcess and CaptureInputFocus
// are the same answer for a game built before IsInputAvailable (IVRSystem_017
// and older). Without it: always input, never paused, as before.
static bool away() { return focus_events() && app_focus() != KLVR_APP_FOREGROUND; }
bool IVRSystem__IsInputAvailable(void *) { return !away(); }
bool IVRSystem__IsSteamVRDrawingControllers(void *) { return false; }
bool IVRSystem__ShouldApplicationPause(void *) { return away(); }
bool IVRSystem__ShouldApplicationReduceRenderingWork(void *) { return false; }
bool IVRSystem__IsInputFocusCapturedByAnotherProcess(void *) { return away(); }
bool IVRSystem__CaptureInputFocus(void *) { return !away(); }
void IVRSystem__ReleaseInputFocus(void *) {}
const char *IVRSystem__GetRuntimeVersion(void *) { return "2.15.6-klepton"; }
uint32_t IVRSystem__GetAppContainerFilePaths(void *, char *buf, uint32_t size) { return put_string("", buf, size); }
uint32_t IVRSystem__DriverDebugRequest(void *, vr::TrackedDeviceIndex_t, const char *, char *buf, uint32_t size) {
    return put_string("", buf, size);
}
void IVRSystem__AcknowledgeQuit_Exiting(void *) {
    if (!focus_events()) return;
    static std::atomic<bool> said{false};
    if (!said.exchange(true)) logf("the game acknowledged VREvent_Quit: it is saving and exiting");
    klvr_plat_quit_acknowledged();
}
// Airlock: with KLVR_FOCUS_EVENTS=1, the game asks the user before quitting
// (VREvent_Quit comes with bForced false, so it may): the dashboard goes, the
// game has input again until the platform says otherwise (quit_prompt above),
// and the platform hears that the game is handling the quit, so it does not
// end the game for ignoring it. Without the knob, the stub it was.
void IVRSystem__AcknowledgeQuit_UserPrompt(void *) {
    if (!focus_events()) { klvr_unimplemented("IVRSystem", "AcknowledgeQuit_UserPrompt"); return; }
    if (!quit_prompt()) return;   // no quit to answer
    klvr_plat_quit_prompting();
}
void IVRSystem__PerformanceTestEnableCapture(void *, bool) {}
void IVRSystem__PerformanceTestReportFidelityLevelChange(void *, int) {}
vr::EVRInitError IVRSystem__SetSDKVersion(void *, uint32_t, uint32_t, uint32_t) { return vr::VRInitError_None; }

// Foveation from gaze. visionOS does not give apps the eye position, so there
// is nothing to report; returning false tells the game gaze-foveation is
// unavailable, and it falls back to its fixed path.
bool IVRSystem__GetEyeTrackedFoveationCenter(void *, vr::HmdVector2_t *, vr::HmdVector2_t *) { return false; }
bool IVRSystem__GetEyeTrackedFoveationCenterForProjection(void *, const vr::HmdMatrix44_t *, vr::HmdVector2_t *) {
    return false;
}

}} // namespace klvr::impl
