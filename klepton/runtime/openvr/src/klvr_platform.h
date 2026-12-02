// The seam between the OpenVR shim and whatever owns the headset.
//
// Everything the shim knows about the device arrives through these functions,
// and everything it sends back (frames, haptics) leaves through them. On the
// Vision Pro they are implemented by platform/klvr_platform_klepton.c on top
// of Klepton's existing pose/input/compositor seam (kl_ovrp_*, kl_vulkan_*),
// which is already fed by CompositorServices, ARKit and GameController. In the
// Linux test harness they are implemented by platform/klvr_platform_null.c,
// which a test can script.
//
// Plain C, no Vulkan or OpenVR types: the Klepton side is C and must not need
// either header, the same rule kl_openxr.c keeps.
//
// Conventions, all of them OpenVR's (which are also OpenXR's and ARKit's):
//   right-handed, +Y up, -Z forward, metres, quaternions as {x, y, z, w}.
//   Poses are in the platform's FLOOR space: y = 0 is the floor, and the
//   standing universe is exactly this space. The shim derives the seated
//   universe from it.
//   Times are seconds on one monotonic clock (CLOCK_MONOTONIC on Darwin,
//   which is what CACurrentMediaTime reads).
#ifndef KLVR_PLATFORM_H
#define KLVR_PLATFORM_H
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct { float p[3]; float q[4]; } klvr_pose;

typedef struct {
    int       valid;          // 0 = not tracked right now
    klvr_pose pose;
    float     vel[3];         // m/s, floor space
    float     ang[3];         // rad/s, floor space
    int       motion_known;   // 0 = vel/ang are not a measurement
} klvr_tracked;

typedef struct {
    uint32_t  eye_w, eye_h;   // recommended per-eye render target
    float     refresh_hz;
    float     tan[2][4];      // per eye: left, right, up, down, all positive
    klvr_pose eye_in_head[2]; // eye pose relative to the head pose
} klvr_display;

// PSVR2 Sense, named by position rather than by the PlayStation glyphs so the
// bindings read the same for either hand: FACE_LOWER is Cross on the right
// controller and Square on the left, FACE_UPPER is Circle / Triangle.
enum {
    KLVR_BTN_FACE_LOWER   = 1u << 0,
    KLVR_BTN_FACE_UPPER   = 1u << 1,
    KLVR_BTN_STICK        = 1u << 2,   // thumbstick click (L3/R3)
    KLVR_BTN_MENU         = 1u << 3,   // Create (left) / Options (right)
    KLVR_BTN_SYSTEM       = 1u << 4,   // PS button
    KLVR_BTN_TRIGGER      = 1u << 5,   // L2/R2 fully pulled
    KLVR_BTN_GRIP         = 1u << 6,   // L1/R1, a digital button on Sense
    KLVR_BTN_OPTICAL_FIRE_MODE = 1u << 7,
    KLVR_BTN_OPTICAL_FIRE = 1u << 8,
};
// Capacitive touch. Sense detects thumb, index and middle finger contact.
enum {
    KLVR_TOUCH_FACE_LOWER = 1u << 0,
    KLVR_TOUCH_FACE_UPPER = 1u << 1,
    KLVR_TOUCH_STICK      = 1u << 2,
    KLVR_TOUCH_TRIGGER    = 1u << 5,
    KLVR_TOUCH_GRIP       = 1u << 6,
};

// Data-only provenance for the input packet sampled by this platform call.
// IDs are SUPPLIED transport references, not proof of a persisted trace, active
// sensor ownership, recognized intent, an accepted action or a shot.
typedef struct {
    uint64_t capture_epoch, operation_sequence;
    uint32_t hand, kind; // original update/reset kind; zero means absent
} klvr_input_operation_tag;
typedef struct {
    uint32_t buttons, touches, neartouches; // original OVR raw bit values
    float index_trigger, hand_trigger, stick_x, stick_y;
} klvr_raw_input_controls;
enum {
    KLVR_INPUT_SOURCE_NONE=0,
    KLVR_INPUT_SOURCE_OPTICAL=1,
    KLVR_INPUT_SOURCE_CONTROLLER_UNATTRIBUTED=2, // no optical source; not hardware proof
    KLVR_INPUT_SOURCE_HOST_UNATTRIBUTED=3,
    KLVR_INPUT_SOURCE_NULL_UNATTRIBUTED=4,
    KLVR_INPUT_SOURCE_FAKE_PUBLISHER_UNATTRIBUTED=5 // configured publisher, not ownership proof
};
enum {
    KLVR_INPUT_PACKET_SAMPLED=1u<<0,
    KLVR_INPUT_TRACKING_GATE_BEFORE=1u<<1,
    KLVR_INPUT_TRACKING_GATE_AFTER=1u<<2,
    KLVR_INPUT_GRACE_NEUTRALIZED=1u<<3,
    KLVR_INPUT_DISCONNECTED=1u<<4
};
enum {
    KLVR_INPUT_SUPPLIED_OPTICAL_PUBLICATION_ID=1u<<0,
    KLVR_INPUT_SUPPLIED_OPTICAL_EDGE_ID=1u<<1
};
typedef struct {
    klvr_raw_input_controls published_raw, effective_raw;
    uint64_t packet_revision, edge_origin_revision, sampled_fire_press_sequence;
    uint64_t fire_press_time_bits, sampled_press_age_bits; // unchanged IEEE754/CLOCK_MONOTONIC values
    klvr_input_operation_tag publication_tag, edge_origin_tag;
    uint32_t packet_hand, mutation_kind;
    // Original KL_OVRP_INPUT_* values; the platform never normalizes them.
    uint32_t transport_flags, publication_tag_status, edge_tag_status;
    uint32_t script_flags, script_overlay_changed_mask;
    uint32_t source_kind, sample_flags, attribution_flags;
} klvr_input_provenance;
// PACKET_SAMPLED distinguishes an actual coherent transport read from an early
// tracking gate/host/null return. Tags always refer to published_raw; script
// flags apply to effective_raw even when no channel value changed. Physical,
// null, host and configured-fake/script-matched sources have attribution0 but
// retain reported IDs for diagnosis. Optical attribution flags only permit an
// ID join; sample_flags may still show that controls were neutralized afterward.

typedef struct {
    int      connected;
    uint32_t buttons;         // KLVR_BTN_*
    uint32_t touches;         // KLVR_TOUCH_*; a pressed button is also touched
    float    trigger;         // 0..1
    float    grip;            // 0..1 (0 or 1 on Sense, whose grip is digital)
    float    stick[2];        // -1..1, +y up
    int      optical_source; // includes temporarily lost optical tracking
    uint64_t optical_interruption; // loss/publisher generation, per hand
    uint64_t optical_fire_press_sequence; // zero: no history available
    double optical_fire_press_age; // seconds; never a tracking timestamp
    klvr_input_provenance input_provenance;
} klvr_controller;

// Optical joints, in the same floor space as poses. Slots 1...25 are the
// SteamVR wrist/finger joints; root and auxiliary bones are derived by the shim.
typedef struct {
    double time;
    uint32_t valid;
    uint32_t tracked;
    klvr_pose joint[26];
    // Unfiltered OpenXR grip from the same optical sample. This reference
    // removes whole-hand motion when forming model-space finger geometry.
    int has_grip_reference;
    klvr_pose grip_reference;
} klvr_hand_skeleton;
// 0: controller-only source; -1: optical source lost/stale; 1: tracked wrist.
int klvr_plat_hand_skeleton(int hand, double time, klvr_hand_skeleton *out);
// Silent optical validity/interruption read for an action-context lease.
// No action/controller evaluation, engine callbacks or pose-trace logging.
int klvr_plat_optical_context(int hand, uint64_t *interruption);

// ---- display and tracking -------------------------------------------------

void   klvr_plat_display(klvr_display *out);
double klvr_plat_now(void);

// Fresh native ReleaseSlide action availability, never equipped-pistol or
// intent evidence. Epoch changes survive a loss/recovery between Swift polls.
// Plain C read-only query; an invalid hand returns false and epoch zero.
__attribute__((visibility("default"))) int klvr_input_release_slide_available(int hand, uint64_t *epoch);
// Read-only diagnostic start gate: fresh Fire action-set routing for the
// selected physical weapon hand and an optical source/mode. Independent of
// neutral/rearm waits, recognized pulls and ReleaseSlide/pistol availability.
// Never permission to fire, equipment proof or proof of gameplay movement.
__attribute__((visibility("default"))) int klvr_input_fire_capture_ready(int hand);

// Block until the compositor wants the next frame, then return the time that
// frame is predicted to reach the eyes. Must return on its own if the display
// stalls, so a stalled display makes the game render against an old pose
// rather than wedging it.
double klvr_plat_wait_frame(void);

// Head and grip poses predicted to `display_time`. hand: 0 = left, 1 = right.
// The grip pose is OpenXR's grip convention: origin in the palm, -Z along the
// hilt, +Y up out of its top.
void   klvr_plat_head(double display_time, klvr_tracked *out);
void   klvr_plat_hand(int hand, double display_time, klvr_tracked *out);
void   klvr_plat_controller(int hand, klvr_controller *out);

// amplitude 0..1, frequency Hz (0 = device default), seconds <= 0 = a click.
void   klvr_plat_haptic(int hand, float amplitude, float frequency, float seconds);
// Waits while the app's GPU gate is closed (Airlock: the app is leaving the foreground). Before any GPU submit.
void   klvr_plat_gpu_gate_wait(void);

// ---- frame submission (Vulkan) --------------------------------------------
//
// Frames are copied by the shim, on the game's own VkQueue, into images the
// platform owns. `stage` rotates through klvr_plat_stage_count() so the
// compositor can read one while the game draws the next.

// 0 when nothing will show the frames (a desktop run of the game, where its
// own mirror window is the only picture): Submit then accepts each eye without
// copying it, so the game's frame loop runs exactly as it does on device.
int      klvr_plat_presents(void);
// GPU milliseconds the game's own rendering took in a finished frame, 0 when
// unknown (and the compositor's GPU time in that frame in *compositor):
// frames_ago 0 is the newest frame whose GPU work has all completed. It feeds
// Compositor_FrameTiming's GPU fields, which auto-fidelity reads.
float    klvr_plat_gpu_ms(uint32_t frames_ago, float *compositor);
// The game has submitted both eyes: GPU work it issues from now on is the next frame's.
void     klvr_plat_frame_closed(void);
// What the GPU time reported to the game is multiplied by: below 1 while the pace
// governor holds a slower frame rate, so auto-fidelity budgets for that frame
// (its vr_target_fps stays 60) and climbs back to top quality.
float    klvr_plat_gpu_report_scale(void);
// Megabytes this process may still allocate before the system ends it (os_proc_available_memory), or -1 when
// the platform cannot tell. KLVR_RAISE_MEM_TEST_MB stands in for it on a Mac test.
int      klvr_plat_mem_free_mb(void);
int      klvr_plat_stage_count(void);
int      klvr_plat_begin_stage(void);   // next stage to fill, and marks it busy
// VkImage (as uint64) for one eye of a stage, created on first use. 0 if the
// platform has no Vulkan path.
uint64_t klvr_plat_eye_image(int stage, int eye, uint32_t w, uint32_t h, int srgb);
// The game's depth for one eye of a stage (KL_CP_DEPTH): an R32_SFLOAT VkImage the compositor samples, a
// staging VkBuffer for the depth-aspect copy (host-visible; *mapped for a readback, may be NULL), and the depth
// mapping the game rendered with (OpenVR row-major: clip.z = m22*z + m23, clip.w = -z). 0 / no-op if the
// platform has no depth path.
uint64_t klvr_plat_eye_depth_image(int stage, int eye, uint32_t w, uint32_t h);
// KL_CP_DEPTH_HALF: a D32S8 image per eye to blit the game's depth into at half size (0 where unsupported).
uint64_t klvr_plat_eye_depth_half(int eye, uint32_t w, uint32_t h);
uint64_t klvr_plat_eye_depth_staging(int stage, int eye, uint64_t bytes, void **mapped);
void     klvr_plat_eye_depth_map(int stage, int eye, float m22, float m23, uint32_t w, uint32_t h, uint32_t pitch);
// Both eyes of `stage` are copied and the copy has been submitted. `render_head`
// is the head pose the frame was rendered from, and `tan` the eye tangents it
// used, so the compositor reprojects against the truth.
void     klvr_plat_end_stage(int stage, const klvr_pose *render_head, const float tan[2][4]);
// Called once, before the first klvr_plat_end_stage made from the shim's
// frame worker (KLVR_ASYNC_FRAMES): from then on end_stage is called only
// after the shim has waited for that stage's copies itself, from a thread
// that is not the game's, and must not touch the game's queue.
void     klvr_plat_async_frames(void);
// Vulkan entry points, resolved through the same loader the game uses, so the
// shim's commands go to the same interposed device.
void    *klvr_plat_vk_proc(const char *name);

// ---- Airlock: text entry, for the SteamVR keyboard (KLVR_KEYBOARD=1) -------
//
// A game asks IVROverlay::ShowKeyboard for text: Fallout 4 VR names the
// character this way, and its name screen does not move on until text
// arrives. The shim hands the request to the platform, which shows its own
// text entry (on the headset, visionOS's keyboard), and turns the answer into
// the events SteamVR sends. Only the shim's KLVR_KEYBOARD=1 calls these; Alyx
// never does. The shim calls them from the game's threads, one at a time.
typedef struct {
    uint32_t    input_mode;   // EGamepadTextInputMode: 0 normal, 1 password, 2 submit
    uint32_t    line_mode;    // EGamepadTextInputLineMode: 0 one line, 1 several
    uint32_t    char_max;     // the most characters the game takes, 0 = no limit
    const char *description;  // the game's prompt, UTF-8, never NULL
    const char *existing;     // the text to start from, UTF-8, never NULL
} klvr_text_request;          // the strings live only for the call: copy them
// 1: text entry is up, and the answer comes through klvr_plat_text_poll.
// 0: the platform has none; the shim answers at once with the existing text.
int      klvr_plat_text_begin(const klvr_text_request *request);
// Polled while the game polls its events. 0: still typing. 1: done, and `out`
// holds the text (UTF-8, NUL-terminated, cut to `size`). -1: dismissed.
int      klvr_plat_text_poll(char *out, uint32_t size);
// The game took the keyboard down itself (HideKeyboard): close the text entry.
void     klvr_plat_text_end(void);

// ---- Airlock: app focus and quit (KLVR_FOCUS_EVENTS=1) ---------------------
//
// SteamVR tells a game when the user leaves it (the dashboard), so the game
// pauses and stops reading input, and when it should quit. On the headset
// "leaving" is visionOS taking the user away (the Digital Crown, the home
// view). The shim reads this whenever the game polls events or asks
// ShouldApplicationPause / IsInputAvailable, from any of the game's threads,
// and turns each change into SteamVR's events. Only KLVR_FOCUS_EVENTS=1 asks.
enum {
    KLVR_APP_FOREGROUND = 0,  // shown and taking input
    KLVR_APP_BACKGROUND = 1,  // the user is elsewhere: pause, ignore input
    KLVR_APP_QUIT       = 2,  // the user asked to quit: save and exit
};
int      klvr_plat_app_focus(void);
// The game answered VREvent_Quit with AcknowledgeQuit_Exiting: it is saving
// and will exit by itself.
void     klvr_plat_quit_acknowledged(void);
// The game answered VREvent_Quit with AcknowledgeQuit_UserPrompt: it is asking
// the user (save first?) and has input again, and it exits by itself if the
// user says so. Do not end it for ignoring the quit. The shim treats a quit
// the platform keeps reporting as answered until the platform reports anything
// else; a platform may also stop reporting it here.
void     klvr_plat_quit_prompting(void);

// ---- Airlock: the Windows build's null display (platform/klvr_platform_win32.c) ----
//
// vrclient_x64.dll, for a Windows game in the Mac's CrossOver, shows nothing
// (klvr_plat_presents() == 0) and accepts eye textures of any type, chiefly
// D3D11 (klvr_compositor.cpp). Each one Submit accepts and drops is handed
// here first, so the platform can count it and note what it was: `type` is
// OpenVR's ETextureType, `bounds` {uMin, vMin, uMax, vMax}, `flags` the
// EVRSubmitFlags. The texture is never copied, kept or drawn. Windows only.
#if defined(_WIN32)
void     klvr_plat_foreign_submit(int eye, int type, void *handle, const float bounds[4], uint32_t flags);
// The SteamVR keyboard's mode as set while the game runs (the Windows build's
// control file, "keyboard off|default|1|launch"): -1 keeps KLVR_KEYBOARD as
// read at start, 0 off, 1 the platform's text entry, 2 default. The shim asks
// on every keyboard call. Windows only.
int      klvr_plat_keyboard_mode(void);
#endif

// ---- logging --------------------------------------------------------------
void     klvr_plat_log(const char *line);

#ifdef __cplusplus
}
#endif
#endif
