// IVRInput: SteamVR Input, from the game's action manifest to PSVR2 Sense.
//
// A SteamVR Input game never names a button. It ships an action manifest
// (actions.json: "/actions/default/in/Teleport" is a boolean, and so on) and
// one binding file per controller type that maps actions onto controller
// components ("/user/hand/right/input/joystick" in "dpad" mode, north = the
// teleport). SteamVR evaluates those bindings every UpdateActionState. So
// does this file, against the Sense controllers, reading the binding file the
// game itself shipped for the controller type we present (Oculus Touch by
// default: see klvr_system.cpp).
#include "klvr_internal.h"
#include "klvr_json.h"
#include "klvr_skeleton.h"
#include "klvr_point_teleport.h"
#include "klvr_room_area.h"
#include "klvr_optical_fire.h"
#include "klvr_fire_trace.h"
#include <algorithm>
#include <cmath>

namespace {
struct PointTeleport {
    std::mutex mutex;
    bool enabled=false,cancel_pending=false,release_pending=false,delivered=false,disable_pending=false;
    int hand=0,phase=0;
    uint64_t epoch=0,delivered_epoch=0,blocked_epoch=0;
    bool blocked=false;
    double time=0,last_read=0,release_time=0,pose_time=0,sample_pose_time=0;
    bool pose_valid=false,sample_pose_valid=false;
    bool interrupted=false;
    klvr_point_registration_reader registration=nullptr;
    uint64_t sample_serial=0,world_epoch=0,world_revision=0;
    bool sample_release=false;
    bool engine_cancel_pending=false;
    klvr_pose aim_pose{},sample_pose{},sample_game_pose{};
} point;
struct PointSample {bool override_input=false,active=false,pressed=false;int hand=0;};
static void point_store_sample(bool release) {
    point.sample_pose=point.aim_pose;point.sample_pose_time=point.pose_time;
    point.sample_pose_valid=true;point.sample_release=release;
    auto pose=klvr::pmul(klvr::universe_from_floor(vr::TrackingUniverseStanding),klvr::to_pose(point.aim_pose));
    point.sample_game_pose={{pose.p.x,pose.p.y,pose.p.z},{pose.q.x,pose.q.y,pose.q.z,pose.q.w}};
}
PointSample point_sample(double now,bool set_active,int other_hand,bool connected) {
    std::lock_guard<std::mutex> lock(point.mutex);
    PointSample out{point.enabled,false,false,other_hand};
    point.sample_pose_valid=false;
    point.sample_release=false;
    if(point.sample_serial==UINT64_MAX) {if(point.delivered || point.release_pending)point.engine_cancel_pending=true;point.cancel_pending=true;point.interrupted=true;return out;}
    ++point.sample_serial;
    if(!point.enabled) return out;
    if(point.disable_pending) {
        point.enabled=false;point.disable_pending=false;point.cancel_pending=false;point.release_pending=false;
        point.delivered=false;point.blocked=false;point.interrupted=false;point.phase=0;point.last_read=0;point.time=0;point.epoch=0;point.world_epoch=0;point.world_revision=0;return out;
    }
    bool clock_ok=std::isfinite(now) && std::isfinite(point.time) && now-point.time>=-.02 && now-point.time<=.1;
    bool gap=point.last_read && (now<point.last_read || now-point.last_read>.15);
    point.last_read=now;
    const bool release_expired=point.release_pending && (now-point.release_time>.1 || now<point.release_time-.02);
    bool registration_ok=true;
    uint64_t world_epoch=0,world_revision=0;
    if(point.registration && (point.phase==1 || point.release_pending || point.delivered)) {
        registration_ok=point.pose_valid && point.registration(now,&world_epoch,&world_revision)!=0 && world_epoch && world_revision;
        if(registration_ok && point.world_epoch)
            registration_ok=point.world_epoch==world_epoch && point.world_revision==world_revision;
    }
    if(!clock_ok || release_expired || gap || !set_active || !connected || point.hand!=other_hand || point.cancel_pending || !registration_ok) {
        if(point.delivered || point.release_pending)point.engine_cancel_pending=true;
        // This can happen while the renderer still has fresh hand samples.
        // Acknowledge the cancelled attempt without implying arrival or a
        // valid destination. Local explicit cancellations may also be echoed;
        // the frontend ignores receipts for an attempt it already cancelled.
        if(point.delivered || point.release_pending || point.phase==1) point.interrupted=true;
        point.cancel_pending=false;point.release_pending=false;point.delivered=false;
        point.blocked=true;point.blocked_epoch=point.epoch;return out;
    }
    if(point.blocked && point.blocked_epoch==point.epoch) return out;
    point.blocked=false;
    if(point.registration && registration_ok && world_epoch) {
        point.world_epoch=world_epoch;point.world_revision=world_revision;
    }
    if(point.release_pending) {
        point.release_pending=false;
        // Never synthesize a click if the game never observed its aim phase.
        out.active=point.delivered && point.delivered_epoch==point.epoch;
        if(!out.active) point.interrupted=true;
        if(out.active && point.pose_valid)point_store_sample(true);
        point.delivered=false;point.blocked=true;point.blocked_epoch=point.epoch;
        return out;
    }
    if(point.phase==1) {
        point.delivered=true;point.delivered_epoch=point.epoch;
        out.active=out.pressed=true;
        if(point.pose_valid)point_store_sample(false);
    } else if(point.delivered) {
        // An unclassified release is a cancellation, not a travel request.
        point.engine_cancel_pending=true;
        point.interrupted=true;
        point.delivered=false;point.blocked=true;point.blocked_epoch=point.epoch;
    }
    return out;
}
}

static void point_publish(int enabled,int hand,uint64_t epoch,int phase,double time,const float *pose,bool require_pose) {
    std::lock_guard<std::mutex> lock(point.mutex);
    if(!enabled) {
        if(point.disable_pending) return; // Keep the cancellation until read.
        if(point.enabled && (point.delivered || point.release_pending || point.phase==1)) {
            point.engine_cancel_pending=true;
            point.disable_pending=true;point.cancel_pending=true;point.release_pending=false;return;
        }
        point.enabled=false;point.cancel_pending=false;point.release_pending=false;
        point.delivered=false;point.blocked=false;point.interrupted=false;point.phase=0;point.last_read=0;point.time=0;point.epoch=0;point.world_epoch=0;point.world_revision=0;return;
    }
    if(point.enabled && epoch<point.epoch) return;
    point.enabled=true;
    if(require_pose && (phase==1 || phase==2)) {
        bool valid=pose!=nullptr;float norm=0;
        if(pose) {for(int i=0;i<7;i++) valid=valid&&std::isfinite(pose[i]);
            for(int i=3;i<7;i++)norm+=pose[i]*pose[i];
            valid=valid&&std::fabs(norm-1)<.005f;
            for(int i=0;i<3;i++)valid=valid&&std::fabs(pose[i])<10000;}
        if(!valid) {point.cancel_pending=true;point.release_pending=false;point.sample_pose_valid=false;return;}
    }
    if(hand<0 || hand>1 || phase<0 || phase>3 || !std::isfinite(time)) {point.cancel_pending=true;return;}
    if(epoch==point.epoch && time<point.time && phase!=3) return;
    if((epoch!=point.epoch || hand!=point.hand) && (point.delivered || point.release_pending)) point.cancel_pending=true;
    if(epoch!=point.epoch || hand!=point.hand) {point.sample_pose_valid=false;point.interrupted=false;point.world_epoch=0;point.world_revision=0;}
    const double stamp=epoch==point.epoch && phase==3?std::max(point.time,time):time;
    point.hand=hand;point.epoch=epoch;point.time=stamp;
    if(point.blocked && point.blocked_epoch==epoch && phase==2) return;
    if(phase==1 || phase==2) {
        point.pose_valid=pose!=nullptr;
        if(pose) {for(int i=0;i<3;i++)point.aim_pose.p[i]=pose[i];
            for(int i=0;i<4;i++)point.aim_pose.q[i]=pose[i+3];point.pose_time=time;}
    }
    if(phase==3) {point.sample_pose_valid=false;point.cancel_pending=true;point.release_pending=false;point.phase=0;}
    else if(phase==2) {if(!point.release_pending)point.release_time=time;point.release_pending=true;point.phase=0;}
    else if(phase==1) {point.phase=1;}
    else if(!point.release_pending) {point.phase=0;}
}
extern "C" void klvr_point_teleport_publish(int enabled,int hand,uint64_t epoch,int phase,double time) {
    point_publish(enabled,hand,epoch,phase,time,nullptr,false);
}
extern "C" void klvr_point_teleport_publish_aim(int enabled,int hand,uint64_t epoch,int phase,double time,const float *pose) {
    point_publish(enabled,hand,epoch,phase,time,pose,true);
}
extern "C" int klvr_point_teleport_interrupted(uint64_t epoch) {
    std::lock_guard<std::mutex> lock(point.mutex);
    return point.enabled && point.epoch==epoch && point.interrupted;
}
static bool point_pose(int hand,double now,klvr_tracked *out) {
    std::lock_guard<std::mutex> lock(point.mutex);
    if(!point.enabled || point.cancel_pending || point.disable_pending || !point.sample_pose_valid || point.hand!=hand ||
       !std::isfinite(now) || now-point.sample_pose_time<-.02 || now-point.sample_pose_time>.1) return false;
    *out={};out->pose=point.sample_pose;out->valid=1;return true;
}
extern "C" void klvr_point_teleport_invalidate(void) {
    std::lock_guard<std::mutex> lock(point.mutex);
    if(point.enabled) {if(point.delivered || point.release_pending || point.sample_pose_valid)point.engine_cancel_pending=true;point.cancel_pending=true;point.release_pending=false;point.sample_pose_valid=false;}
}
extern "C" void klvr_point_teleport_set_pose_route(klvr_point_registration_reader reader) {
    std::lock_guard<std::mutex> lock(point.mutex);
    if(point.registration==reader)return;
    if(point.enabled && (point.delivered || point.release_pending || point.phase==1)) {
        point.engine_cancel_pending=true;
        point.cancel_pending=true;point.interrupted=true;point.release_pending=false;
    }
    point.registration=reader;point.sample_pose_valid=false;
    point.world_epoch=0;point.world_revision=0;
}
extern "C" int klvr_point_teleport_separate_pose(void) {
    std::lock_guard<std::mutex> lock(point.mutex);return point.registration!=nullptr;
}
static bool point_sample_current_locked(const klvr_point_aim_sample *s,double now) {
    if(!(s && point.registration && point.enabled && !point.cancel_pending && !point.disable_pending
        && point.sample_pose_valid && s->epoch==point.epoch && s->serial==point.sample_serial
        && s->hand==point.hand && s->world_epoch==point.world_epoch && s->world_revision==point.world_revision
        && s->observed_at==point.sample_pose_time && s->release_frame==point.sample_release))return false;
    for(int i=0;i<3;i++)if(s->pose[i]!=point.sample_game_pose.p[i])return false;
    for(int i=0;i<4;i++)if(s->pose[i+3]!=point.sample_game_pose.q[i])return false;
    uint64_t epoch=0,revision=0;
    if(std::isfinite(now) && now-point.sample_pose_time>=-.02 && now-point.sample_pose_time<=.1
       && point.registration(now,&epoch,&revision)!=0 && epoch==point.world_epoch && revision==point.world_revision)return true;
    point.engine_cancel_pending=true;
    if(point.delivered || point.release_pending || point.phase==1)point.interrupted=true;
    point.cancel_pending=true;point.release_pending=false;point.sample_pose_valid=false;
    return false;
}
extern "C" int klvr_point_teleport_copy_sample(int hand,double now,klvr_point_aim_sample *out) {
    if(!out)return 0;
    *out={};std::lock_guard<std::mutex> lock(point.mutex);
    klvr_point_aim_sample s{};s.epoch=point.epoch;s.serial=point.sample_serial;s.hand=hand;
    s.world_epoch=point.world_epoch;s.world_revision=point.world_revision;
    s.observed_at=point.sample_pose_time;s.release_frame=point.sample_release;
    for(int i=0;i<3;i++)s.pose[i]=point.sample_game_pose.p[i];
    for(int i=0;i<4;i++)s.pose[i+3]=point.sample_game_pose.q[i];
    if(!point_sample_current_locked(&s,now))return 0;
    *out=s;return 1;
}
extern "C" int klvr_point_teleport_sample_current(const klvr_point_aim_sample *s,double now) {
    std::lock_guard<std::mutex> lock(point.mutex);return point_sample_current_locked(s,now);
}
extern "C" void klvr_point_teleport_cancel_sample(const klvr_point_aim_sample *s) {
    if(!s)return;
    std::lock_guard<std::mutex> lock(point.mutex);
    if(!point.enabled || s->epoch!=point.epoch || s->serial!=point.sample_serial || s->hand!=point.hand)return;
    point.engine_cancel_pending=true;
    if(point.delivered || point.release_pending || point.phase==1)point.interrupted=true;
    point.cancel_pending=true;point.release_pending=false;point.sample_pose_valid=false;
}
extern "C" int klvr_point_teleport_take_engine_cancel(void) {
    std::lock_guard<std::mutex> lock(point.mutex);
    if(!point.registration || !point.engine_cancel_pending)return 0;
    point.engine_cancel_pending=false;return 1;
}
#include <atomic>
#include <cstdlib>
#include <string>
#include <vector>

#if defined(__APPLE__)
extern "C" void kl_fault_print_frames(FILE *f, void *fp) __attribute__((weak_import));
#else
extern "C" void kl_fault_print_frames(FILE *f, void *fp) __attribute__((weak));
#endif
namespace klvr {
namespace {

// ---- physical inputs ------------------------------------------------------
enum Comp { C_None, C_Trigger, C_Grip, C_Stick, C_FaceLower, C_FaceUpper, C_Menu, C_System };

struct Reading { bool click = false, touch = false; float value = 0, x = 0, y = 0; };

Reading read(const klvr_controller &c, Comp comp) {
    Reading r;
    switch (comp) {
    case C_Trigger:
        r.value = c.trigger;
        r.click = (c.buttons & KLVR_BTN_TRIGGER) || c.trigger >= 0.95f;
        r.touch = (c.touches & KLVR_TOUCH_TRIGGER) || c.trigger > 0.0f;
        break;
    case C_Grip:
        r.value = c.grip;
        r.click = (c.buttons & KLVR_BTN_GRIP) || c.grip >= 0.95f;
        r.touch = (c.touches & KLVR_TOUCH_GRIP) || c.grip > 0.0f;
        break;
    case C_Stick:
        r.x = c.stick[0]; r.y = c.stick[1];
        r.value = std::sqrt(r.x * r.x + r.y * r.y);
        r.click = c.buttons & KLVR_BTN_STICK;
        r.touch = (c.touches & KLVR_TOUCH_STICK) || r.click || r.value > 0.1f;
        break;
    case C_FaceLower:
        r.click = c.buttons & KLVR_BTN_FACE_LOWER; r.touch = r.click || (c.touches & KLVR_TOUCH_FACE_LOWER);
        break;
    case C_FaceUpper:
        r.click = c.buttons & KLVR_BTN_FACE_UPPER; r.touch = r.click || (c.touches & KLVR_TOUCH_FACE_UPPER);
        break;
    case C_Menu: r.click = r.touch = c.buttons & KLVR_BTN_MENU; break;
    case C_System: r.click = r.touch = c.buttons & KLVR_BTN_SYSTEM; break;
    default: break;
    }
    if (r.click && comp != C_Stick) r.value = std::max(r.value, 1.0f);
    return r;
}

// "/user/hand/left/input/trigger" -> (0, C_Trigger). Every controller type's
// names are accepted, so a binding file for Index or Vive wands still lands
// somewhere sensible if it is the only one the game ships.
bool parse_input_path(const std::string &path, int &hand, Comp &comp) {
    static const char L[] = "/user/hand/left/input/", R[] = "/user/hand/right/input/";
    std::string rest;
    if (path.compare(0, sizeof L - 1, L) == 0) { hand = 0; rest = path.substr(sizeof L - 1); }
    else if (path.compare(0, sizeof R - 1, R) == 0) { hand = 1; rest = path.substr(sizeof R - 1); }
    else return false;
    if (rest == "trigger") comp = C_Trigger;
    else if (rest == "grip") comp = C_Grip;
    else if (rest == "joystick" || rest == "thumbstick" || rest == "trackpad") comp = C_Stick;
    else if (rest == "a" || rest == "x") comp = C_FaceLower;
    else if (rest == "b" || rest == "y") comp = C_FaceUpper;
    else if (rest == "application_menu" || rest == "menu") comp = C_Menu;
    else if (rest == "system") comp = C_System;
    else return false;
    return true;
}

int parse_hand_path(const std::string &path) {
    if (path.compare(0, 15, "/user/hand/left") == 0) return 0;
    if (path.compare(0, 16, "/user/hand/right") == 0) return 1;
    return -1;
}

std::string lower(std::string s) {
    for (auto &c : s) c = (char)tolower((unsigned char)c);
    return s;
}

// ---- actions and bindings -------------------------------------------------
enum ActionType { A_Unknown, A_Boolean, A_Vector1, A_Vector2, A_Vector3, A_Pose, A_Skeleton, A_Vibration };

enum Sub {
    S_Click, S_Touch, S_Value, S_Position, S_Constant, S_Toggle, S_Grab, S_Double,
    S_North, S_South, S_East, S_West, S_Center,
    S_Forced,                    // "button" mode with force_input: click made from position/force
};

struct Binding {
    int hand = 0;
    Comp comp = C_None;
    Sub sub = S_Click;
    bool dpad_click = false;     // dpad sub_mode "click": direction needs a press
    float constant = 0;
    float on_at = 0, off_at = 0; // S_Forced: click_activate/deactivate_threshold
    std::string pose;            // for pose actions: raw, tip, grip...
    // toggle/grab/forced state
    bool latch = false, prev = false;
    bool fixed_hand = false, double_held = false;
    double last_press = -1;
    bool sampled_active = false;
    bool optical_awaits_release = true;
    float sampled[3] = {0,0,0};
};

struct State {
    bool active = false, bstate = false, changed = false;
    float v[3] = { 0, 0, 0 }, dv[3] = { 0, 0, 0 };
    double update_time = 0;
    vr::VRInputValueHandle_t origin = 0;
};

struct Action {
    std::string name;            // lower case
    ActionType type = A_Unknown;
    int set = -1;
    int skeleton_hand = -1;      // from the manifest's "skeleton" field
    std::vector<Binding> bindings;
    State state[3];              // [0] any hand, [1] left only, [2] right only
    bool read_logged = false;    // KLVR_TRACE_ACTIONS: this press was read by the game
    bool pressed_said = false;   // always logged, once: the first press, and the first time the game read one, which
    bool read_said = false;      // Share Diagnostics carries, so a dead button shows where its press stopped
    bool analog_polled = false;  // KLVR_TRACE_ACTIONS: the game has polled this analog action
    bool analog_on = false;      // ...and has read it deflected since it was last at rest
    int callers_shown = 0;       // KLVR_TRACE_CALLERS
};

struct ActionSet { std::string name; };

std::mutex g_mu;
std::vector<Action> g_actions;
std::vector<ActionSet> g_sets;
std::vector<std::string> g_sources = { "", "/user/hand/left", "/user/hand/right", "/user/head" };
vr::ETrackedControllerRole g_dominant = vr::TrackedControllerRole_RightHand;
vr::ETrackedControllerRole g_pending_dominant = vr::TrackedControllerRole_RightHand;
bool g_supports_dominant = false;
bool g_rebind_wait[2] = {false,false};
bool g_optical_fire_ready[2] = {false,false};
KlvrOpticalFireDelivery g_optical_fire_delivery[2];
uint64_t g_room_input_interruption=0;
bool g_room_input_wait[2]={false,false};
uint64_t g_hand_input_interruption[2]={0,0};
// Capture bookkeeping is independent of gameplay and protected by g_mu.
uint64_t g_fire_config_generation=1, g_fire_evaluation_epoch=0, g_fire_evaluation_id=0;
klvr_fire_runtime_identity g_fire_identity={KLVR_FIRE_IDENTITY_SCHEMA,
    sizeof(klvr_fire_runtime_identity),KLVR_FIRE_IDENTITY_NONE,0,0,0,1,0,0,{},{},{}};
bool g_fire_identity_route_mutated=false;
bool g_fire_had_evaluation=false;
bool g_fire_hands_only_applied=false, g_fire_gamepad_known=false, g_fire_gamepad_any=false;
uint64_t g_fire_reference_epoch=0;
klvr_fire_trace_edge g_fire_delivered_reference[2]{},g_fire_pending_reference[2]{};
#ifdef KLVR_FIRE_IDENTITY_TESTING
std::atomic<void (*)(uint64_t)> g_identity_before_hash{nullptr},g_identity_before_snapshot_finish{nullptr};
#endif
static uint64_t fire_bits(double v) {uint64_t b;memcpy(&b,&v,sizeof b);return b;}
static uint32_t fire_bits(float v) {uint32_t b;memcpy(&b,&v,sizeof b);return b;}
static klvr_fire_trace_delivery fire_delivery(const KlvrOpticalFireDelivery &v) {
    return {v.seen,v.delivered,v.pending,(uint32_t)v.held};
}
static klvr_fire_trace_cache fire_cache(const State &s,uint32_t hand=0,uint32_t component=0) {
    return {(uint32_t)s.active,(uint32_t)s.bstate,(uint32_t)s.changed,hand,component,s.origin,fire_bits(s.update_time)};
}
static klvr_fire_trace_edge fire_reference(uint64_t sequence,const klvr_fire_trace_edge &sample,
                                          const klvr_fire_trace_edge &old) {
    if(sequence && sample.sequence==sequence)return sample;
    if(sequence && old.sequence==sequence)return old;
    klvr_fire_trace_edge out{};out.sequence=sequence;return out; // unknown/pre-capture
}
struct FireObservation {
    klvr_fire_trace_ticket ticket{};
    klvr_fire_trace_event event;
    bool committed=false;
    void begin(uint32_t kind) {
        ticket=klvr_fire_trace_reserve(0);
        if(ticket.epoch) {event={};event.kind=kind;event.config_generation=g_fire_config_generation;if(g_fire_config_generation==UINT64_MAX)event.flags|=KLVR_FIRE_TRACE_GENERATION_EXHAUSTED;}
    }
    ~FireObservation() {if(ticket.epoch)klvr_fire_trace_finish(ticket,committed?&event:nullptr);}
};

std::string g_manifest_dir;
std::atomic<bool> g_uses_input{false};  // an action manifest is set: no legacy input (legacy_controller_state)
double g_last_update = 0;
bool g_slide_available[2]={false,false};
unsigned g_fire_capture_ready_mask=0; // diagnostic routing only, never Fire admission
uint64_t g_slide_epoch[2]={1,1};
uint32_t g_slide_runtime_token=0;
struct SlideAvailabilityPublication {
    std::atomic<uint64_t> sequence{0},epoch[2]{{1},{1}},room_interruption{0},hand_interruption[2]{{0},{0}};
    std::atomic<double> updated_at{0};
    std::atomic<unsigned> available_mask{0},fire_capture_ready_mask{0};
    std::atomic<uint32_t> runtime_token{0};
} g_slide_publication;
static_assert(std::atomic<uint64_t>::is_always_lock_free && std::atomic<double>::is_always_lock_free,
              "render-side slide availability must not acquire a hidden atomic lock");

// Dominant-hand selection remaps input components, not anatomical poses,
// skeletons or haptics. The game still receives each physical hand in place.
int physical_hand(const Binding &b) {
    return g_supports_dominant && g_dominant==vr::TrackedControllerRole_LeftHand
        && b.comp!=C_None && !b.fixed_hand ? 1-b.hand : b.hand;
}
// Haptics follow the weapon hand the same way (Glovebox 0.1.5): Alyx binds recoil to the right hand only, and a
// left-handed player holds the gun in the left controller, so that is the one that must rumble.
int haptic_hand(const Binding &b) {
    return g_supports_dominant && g_dominant==vr::TrackedControllerRole_LeftHand && !b.fixed_hand ? 1-b.hand : b.hand;
}

void reset_binding_state(Binding &b) {
    b.latch=b.prev=b.double_held=false;b.last_press=-1;b.sampled_active=false;
    b.optical_awaits_release=true;
    b.sampled[0]=b.sampled[1]=b.sampled[2]=0;
}

// Called only under g_mu. These snapshots describe action routing, not held
// equipment. Keep the epoch monotonic across manifests and short interruptions.
static void set_slide_available_locked(int hand,bool available,bool invalidate=false) {
    if(invalidate || g_slide_available[hand]!=available) {
        if(g_slide_epoch[hand]!=UINT64_MAX) ++g_slide_epoch[hand];
        else available=false;
    }
    g_slide_available[hand]=available;
}
static void publish_slide_available_locked() {
    // One writer (g_mu), atomic fields and a sequence fence: the renderer has
    // bounded reads and never waits on manifest parsing or action evaluation.
    g_slide_publication.sequence.fetch_add(1,std::memory_order_acq_rel);
    g_slide_publication.updated_at.store(g_last_update,std::memory_order_relaxed);
    g_slide_publication.runtime_token.store(g_slide_runtime_token,std::memory_order_relaxed);
    g_slide_publication.available_mask.store((g_slide_available[0]?1u:0u)|(g_slide_available[1]?2u:0u),std::memory_order_relaxed);
    g_slide_publication.fire_capture_ready_mask.store(g_fire_capture_ready_mask,std::memory_order_relaxed);
    g_slide_publication.room_interruption.store(g_room_input_interruption,std::memory_order_relaxed);
    for(int h=0;h<2;h++) {
        g_slide_publication.epoch[h].store(g_slide_epoch[h],std::memory_order_relaxed);
        g_slide_publication.hand_interruption[h].store(g_hand_input_interruption[h],std::memory_order_relaxed);
    }
    g_slide_publication.sequence.fetch_add(1,std::memory_order_release);
}
static void invalidate_slide_available_locked() {
    // Manifest/role invalidation also retires the read-only capture route.
    g_fire_capture_ready_mask=0;
    for(int h=0;h<2;h++)set_slide_available_locked(h,false,true);
    publish_slide_available_locked();
}
static bool slide_available_locked(int hand,double now,const klvr_controller *sample=nullptr) {
    if(!runtime_initialized() || !std::isfinite(now) || !std::isfinite(g_last_update) || g_last_update<=0 ||
       now<g_last_update || now-g_last_update>0.2 || g_slide_epoch[hand]==UINT64_MAX)return false;
    const int dominant=g_dominant==vr::TrackedControllerRole_LeftHand?0:1;
    if(hand!=dominant || g_pending_dominant!=g_dominant || g_rebind_wait[hand] || g_room_input_wait[hand])return false;
    uint64_t interruption=0;
    if(klvr_room_input_state(&interruption)==1 || interruption!=g_room_input_interruption)return false;
    klvr_controller current{};
    if(sample)current=*sample;else klvr_plat_controller(hand,&current);
    if(!current.connected || !(current.buttons&KLVR_BTN_OPTICAL_FIRE_MODE) ||
       (current.optical_source && current.optical_interruption!=g_hand_input_interruption[hand]))return false;
    for(const auto &action:g_actions) if(action.name=="/actions/weapon/in/releaseslide") {
        if(!action.state[hand+1].active)return false;
        for(const auto &binding:action.bindings)
            if(physical_hand(binding)==hand && binding.comp==C_FaceUpper &&
               binding.sampled_active && !binding.optical_awaits_release)return true;
        return false;
    }
    return false;
}

// Handles: action = index + 1, set = index + 1 | kSetTag. Zero is invalid.
constexpr uint64_t kSetTag = 1ull << 32;
constexpr vr::VRInputValueHandle_t kLeft = 1, kRight = 2, kHead = 3;

Action *action_of(vr::VRActionHandle_t h) {
    return h && h <= g_actions.size() ? &g_actions[h - 1] : nullptr;
}

int set_index(const std::string &name) {
    std::string n = lower(name);
    for (size_t i = 0; i < g_sets.size(); i++) if (g_sets[i].name == n) return (int)i;
    g_sets.push_back({ n });
    return (int)g_sets.size() - 1;
}

std::string set_of_action(const std::string &action) {
    // "/actions/<set>/in/<name>" -> "/actions/<set>"
    size_t p = action.find('/', 9);
    return p == std::string::npos ? action : action.substr(0, p);
}

Action &action_named(const std::string &name) {
    std::string n = lower(name);
    for (auto &a : g_actions) if (a.name == n) return a;
    g_actions.push_back(Action());
    Action &a = g_actions.back();
    a.name = n;
    a.set = set_index(set_of_action(n));
    // GetActionHandle may create an undeclared Fire action after a manifest
    // commit. Preserve that existing behavior, but do not advertise an older
    // static declaration as the current route. No hashing on this API path.
    if(n=="/actions/weapon/in/fire") {
        g_fire_identity_route_mutated=true;
        g_fire_identity.flags=(g_fire_identity.flags&~KLVR_FIRE_IDENTITY_ROUTES_HASH)|KLVR_FIRE_IDENTITY_ROUTES_UNAVAILABLE;
        memset(g_fire_identity.static_fire_routes_sha256,0,32);
        if(g_fire_identity.status==KLVR_FIRE_IDENTITY_READY)g_fire_identity.status=KLVR_FIRE_IDENTITY_INCOMPLETE;
    }
    return a;
}

ActionType type_of(const std::string &t) {
    std::string s = lower(t);
    if (s == "boolean") return A_Boolean;
    if (s == "vector1") return A_Vector1;
    if (s == "vector2") return A_Vector2;
    if (s == "vector3") return A_Vector3;
    if (s == "pose") return A_Pose;
    if (s == "skeleton") return A_Skeleton;
    if (s == "vibration") return A_Vibration;
    return A_Unknown;
}

void add_source_binding(const Json &src) {
    std::string path = lower(src["path"].str()), mode = lower(src["mode"].str());
    int hand; Comp comp;
    if (!parse_input_path(path, hand, comp)) {
        logf("binding: input path %s is not a Sense component, skipped", path.c_str());
        return;
    }
    const Json &params = src["parameters"];
    bool dpad_click = lower(params["sub_mode"].str()) == "click";
    for (auto &kv : src["inputs"].o) {
        std::string in = lower(kv.first), out = kv.second["output"].str();
        if (out.empty()) continue;
        Binding b;
        b.hand = hand;
        b.comp = comp;
        b.dpad_click = dpad_click;
        if (in == "click" || in == "held" || in == "single" || in == "long") b.sub = S_Click;
        else if (in == "double") b.sub = S_Double;
        else if (in == "touch") b.sub = S_Touch;
        else if (in == "pull" || in == "force" || in == "value") b.sub = S_Value;
        else if (in == "position") b.sub = mode == "toggle_button" ? S_Toggle : S_Position;
        else if (in == "grab") b.sub = S_Grab;
        else if (in == "north") b.sub = S_North;
        else if (in == "south") b.sub = S_South;
        else if (in == "east") b.sub = S_East;
        else if (in == "west") b.sub = S_West;
        else if (in == "center") b.sub = S_Center;
        else {
            logf("binding: %s input '%s' (mode %s) not served", path.c_str(), in.c_str(), mode.c_str());
            continue;
        }
        // "button" mode with "force_input" (SteamVR's "generate click from"):
        // the click comes from the component's position (a stick's deflection)
        // or its force/value crossing click_activate_threshold, and it lets go
        // under click_deactivate_threshold, not from the physical click.
        // Alyx binds /actions/move/in/Walk this way on every controller
        // (joystick, button mode, force_input position), and its continuous
        // locomotion zeroes the stick unless Walk is on for the move hand
        // (libserver 0x137b750). Read as the stick's click, pushing the stick
        // never walked.
        std::string force = lower(params["force_input"].str());
        bool explicit_threshold = !params["click_activate_threshold"].is_null();
        if (b.sub == S_Click && ((mode == "button" && (force == "position" || force == "force" || force == "value"))
            || ((mode=="trigger" || mode=="button") && explicit_threshold))) {
            auto threshold = [&](const char *k, float def) {
                const Json &j = params[k];
                return j.type == Json::Number ? (float)j.n : j.str().empty() ? def : (float)atof(j.str().c_str());
            };
            b.sub = S_Forced;
            b.on_at = threshold("click_activate_threshold", 0.25f);
            b.off_at = threshold("click_deactivate_threshold", 0.20f);
            logf("binding: %s from %s %s (on %.2f, off %.2f)", out.c_str(), path.c_str(), force.c_str(), b.on_at, b.off_at);
        }
        if (mode == "scalar_constant") {
            b.sub = S_Constant;
            b.constant = (float)atof(params["on/value"].str().c_str());
            if (b.constant == 0) b.constant = 1.0f;
        }
        // KLVR_UNBIND="/actions/set/in/name,...": drop these actions' bindings
        // (an A/B for bindings that fight each other on one component).
        // KLVR_WALK moves the player with the left stick, so the stick's
        // teleport (dpad) binding goes: both at once would start a teleport
        // arc on every step.
        // ...and the right stick's forward/back step actions (walkmantle,
        // moveback, shiftdashjump): with walking on the left stick, the right
        // stick only turns, like a continuous-locomotion layout.
        if (walk_enabled() && hand == 1 &&
            (lower(out) == "/actions/move/in/walkmantle" || lower(out) == "/actions/move/in/moveback" ||
             lower(out) == "/actions/move/in/shiftdashjump")) {
            static int said;
            if (said++ < 1) logf("binding: right-stick step/back actions dropped (KLVR_WALK: the right stick turns)");
            continue;
        }
        if (walk_enabled() && lower(out) == "/actions/move/in/teleport" && hand == 0) {
            static int said;
            if (said++ < 1) logf("binding: left-stick teleport dropped (KLVR_WALK walks with it)");
            continue;
        }
        if (const char *u = getenv("KLVR_UNBIND")) {
            std::string list = std::string(",") + lower(u) + ",";
            if (list.find("," + lower(out) + ",") != std::string::npos) {
                static int said;
                if (said++ < 8) logf("binding: %s from %s unbound (KLVR_UNBIND)", out.c_str(), path.c_str());
                continue;
            }
        }
        action_named(out).bindings.push_back(b);
    }
}

void load_bindings(const Json &doc) {
    const Json &bindings = doc["bindings"];
    for (auto &set : bindings.o) {
        const Json &s = set.second;
        for (auto &src : s["sources"].a) add_source_binding(src);
        for (auto &p : s["poses"].a) {
            int hand = parse_hand_path(p["path"].str());
            if (hand < 0) continue;
            Binding b;
            b.hand = hand;
            std::string path = lower(p["path"].str());
            size_t k = path.rfind('/');
            b.pose = k == std::string::npos ? "raw" : path.substr(k + 1);
            action_named(p["output"].str()).bindings.push_back(b);
        }
        for (auto &h : s["haptics"].a) {
            int hand = parse_hand_path(h["path"].str());
            if (hand < 0) continue;
            Binding b;
            b.hand = hand;
            action_named(h["output"].str()).bindings.push_back(b);
        }
        for (auto &k : s["skeleton"].a) {
            int hand = parse_hand_path(k["path"].str());
            if (hand < 0) {
                std::string p = lower(k["path"].str());
                hand = p.find("left") != std::string::npos ? 0 : p.find("right") != std::string::npos ? 1 : -1;
            }
            if (hand < 0) continue;
            Binding b;
            b.hand = hand;
            action_named(k["output"].str()).bindings.push_back(b);
        }
        if (s["chords"].size()) logf("binding: %zu chords in %s not served", s["chords"].size(), set.first.c_str());
    }
}

// Skeleton actions the binding file forgot still know their hand from the
// manifest ("skeleton": "/skeleton/hand/left"), which is how SteamVR binds them.
void default_skeleton_bindings() {
    for (auto &a : g_actions) {
        if (a.type != A_Skeleton || !a.bindings.empty() || a.skeleton_hand < 0) continue;
        Binding b;
        b.hand = a.skeleton_hand;
        a.bindings.push_back(b);
    }
}

// Alyx names its manifest "cfg\\actions.json": Windows separators, even in
// the Linux build. Darwin's fopen does not take them.
std::string slashes(std::string p) {
    for (auto &c : p) if (c == '\\') c = '/';
    return p;
}

std::string join_dir(const std::string &dir, const std::string &file) {
    std::string f = slashes(file);
    if (f.empty() || f[0] == '/') return f;
    return dir.empty() ? f : dir + "/" + f;
}

// ---- evaluation -----------------------------------------------------------
bool eval_digital(Binding &b, const klvr_controller &c, double now) {
    Reading r = read(c, b.comp);
    const float dz = 0.5f;
    switch (b.sub) {
    case S_Click: return r.click;
    case S_Double:
        if (r.click && !b.prev) {
            b.double_held=b.last_press>=0 && now>=b.last_press && now-b.last_press<=0.3;
            b.last_press=b.double_held ? -1 : now;
        } else if (!r.click) b.double_held=false;
        b.prev=r.click;
        return b.double_held;
    case S_Touch: return r.touch;
    case S_Value: return r.value >= 0.5f;
    case S_Position: return r.value >= dz;
    case S_Constant: return true;
    case S_Forced:
        // A stick's value is its deflection (read()), so "position" and
        // "force"/"value" both threshold r.value.
        b.latch = b.latch ? r.value > b.off_at : r.value >= b.on_at;
        return b.latch;
    case S_Toggle: {
        bool press = r.click;
        if (press && !b.prev) b.latch = !b.latch;
        b.prev = press;
        return b.latch;
    }
    case S_Grab: {
        // Index-style grab: close past 0.7, release under 0.5.
        float v = std::max(r.value, r.click ? 1.0f : 0.0f);
        b.latch = b.latch ? v > 0.5f : v >= 0.7f;
        return b.latch;
    }
    case S_North: case S_South: case S_East: case S_West: case S_Center: {
        if (b.dpad_click && !r.click) return false;
        float x = r.x, y = r.y, m = std::sqrt(x * x + y * y);
        if (b.sub == S_Center) return b.dpad_click ? m < dz : false;
        if (m < dz) return false;
        bool horiz = std::fabs(x) > std::fabs(y);
        if (b.sub == S_North) return !horiz && y > 0;
        if (b.sub == S_South) return !horiz && y < 0;
        if (b.sub == S_East) return horiz && x > 0;
        return horiz && x < 0;
    }
    }
    return false;
}

void eval_analog(Binding &b, const klvr_controller &c, double now, float out[3]) {
    Reading r = read(c, b.comp);
    out[0] = out[1] = out[2] = 0;
    switch (b.sub) {
    case S_Position: out[0] = r.x; out[1] = r.y; break;
    case S_Value: out[0] = r.value; break;
    case S_Constant: out[0] = b.constant; break;
    default: out[0] = eval_digital(b, c, now) ? 1.0f : 0.0f; break;
    }
}

// KLVR_TRACE_ACTIONS=1: every change of an action the game can see, and the
// first time the game reads a pressed boolean. Proves the chain from raw bits
// to the game's own GetDigitalActionData, e.g. with KLVR_FAKE_INPUT.
bool trace_actions() {
    static int on = -1;
    if (on < 0) { const char *e = getenv("KLVR_TRACE_ACTIONS"); on = e && *e && *e != '0'; }
    return on;
}

// set_hands[set]: which hands the set is active for this update, bit 0 left
// and bit 1 right; 0 is inactive.
void update_locked(const uint8_t set_hands[],FireObservation *observation) {
    auto *trace=observation && observation->ticket.epoch ? &observation->event.data.evaluation:nullptr;
    double now = klvr_plat_now();
    const uint32_t runtime_token=vr::VR_GetInitToken();
    klvr_controller ctl[2];
    for (int h = 0; h < 2; h++) { memset(&ctl[h], 0, sizeof ctl[h]); klvr_plat_controller(h, &ctl[h]); }
    // Preserve only routing eligibility from the already-read source, before
    // recovery neutralizes controls. Capture must be able to diagnose a held
    // finger stalled behind room/rebind/Fire neutral rearming. It must not use
    // those waits or any recognized press as a prerequisite for recording.
    unsigned raw_capture_sources=0;
    for(int h=0;h<2;h++) if(ctl[h].connected && ctl[h].optical_source &&
        (ctl[h].buttons&KLVR_BTN_OPTICAL_FIRE_MODE))raw_capture_sources|=1u<<h;
    if(trace) {
        trace->now_bits=fire_bits(now);trace->previous_update_bits=fire_bits(g_last_update);
        trace->runtime_token=runtime_token;trace->dominant=g_dominant;trace->pending_dominant=g_pending_dominant;
        trace->supports_dominant=g_supports_dominant;
        if(g_fire_reference_epoch!=observation->ticket.epoch) {
            g_fire_reference_epoch=observation->ticket.epoch;
            for(int h=0;h<2;h++) {g_fire_delivered_reference[h]={};g_fire_pending_reference[h]={};}
        }
        for(int h=0;h<2;h++) {
            auto &t=trace->hand[h];t.sampled=ctl[h];t.before=fire_delivery(g_optical_fire_delivery[h]);
            t.ready_before=g_optical_fire_ready[h];t.room_wait_before=g_room_input_wait[h];t.rebind_wait_before=g_rebind_wait[h];
            const auto &p=ctl[h].input_provenance;
            auto &edge=t.sampled_edge;edge.sequence=ctl[h].optical_fire_press_sequence;
            if(edge.sequence && edge.sequence==p.sampled_fire_press_sequence && (p.sample_flags&KLVR_INPUT_PACKET_SAMPLED)) {
                edge.packet_revision=p.edge_origin_revision;edge.press_time_bits=p.fire_press_time_bits;
                edge.supplied_tag=p.edge_origin_tag;edge.transport_flags=p.transport_flags;
                edge.tag_status=p.edge_tag_status;edge.attribution_flags=p.attribution_flags;edge.known=1;
            }
            t.delivered_before=fire_reference(t.before.delivered,edge,g_fire_delivered_reference[h]);
            t.pending_before=fire_reference(t.before.pending,edge,g_fire_pending_reference[h]);
        }
    }
    const uint64_t fire_sequence[2]={ctl[0].optical_fire_press_sequence,ctl[1].optical_fire_press_sequence};
    const double fire_age[2]={ctl[0].optical_fire_press_age,ctl[1].optical_fire_press_age};
    uint64_t interruption=0;
    const int room_state=klvr_room_input_state(&interruption);
    const bool new_interruption=interruption!=g_room_input_interruption;
    if(trace) {trace->room_epoch=interruption;trace->room_state=room_state;trace->room_epoch_changed=new_interruption;}
    if(new_interruption) {
        g_room_input_interruption=interruption;
        g_room_input_wait[0]=g_room_input_wait[1]=true;
    }
    for(int h=0;h<2;h++) {
        const auto &c=ctl[h];
        const bool hand_interrupted=c.optical_source &&
            c.optical_interruption!=g_hand_input_interruption[h];
        if(trace && hand_interrupted)trace->hand[h].gates|=KLVR_FIRE_GATE_HAND_INTERRUPTED;
        if(c.optical_source) g_hand_input_interruption[h]=c.optical_interruption;
        if(hand_interrupted || (c.optical_source && !c.connected)) g_room_input_wait[h]=true;
        if(room_state!=1 && !g_room_input_wait[h])continue;
        // The mode bit avoids an extra skeleton read in the usual Pew path.
        // The existing source contract also covers optical pinch mode; it is
        // independent of which firing gesture the user chose.
        bool optical=c.optical_source || (c.buttons&KLVR_BTN_OPTICAL_FIRE_MODE)!=0;
        if(!optical) {klvr_hand_skeleton skeleton{};optical=klvr_plat_hand_skeleton(h,now,&skeleton)!=0;}
        if(!optical) {if(c.connected)g_room_input_wait[h]=false;continue;}
        if(room_state==1) g_room_input_wait[h]=true;
        const bool neutral=c.connected && !(c.buttons&~KLVR_BTN_OPTICAL_FIRE_MODE)
            && c.trigger<=0.35f && c.grip<=0.35f && std::fabs(c.stick[0])<=0.2f && std::fabs(c.stick[1])<=0.2f;
        // Even if loss and recovery happened between input updates and the
        // frontend already sent neutral, expose one inactive update first.
        // Otherwise the first neutral packet becomes an active release edge
        // against the game's previous held action.
        if(room_state!=1 && neutral && !new_interruption && !hand_interrupted) g_room_input_wait[h]=false;
        // A tracker callback can arrive without another rendered hand packet.
        // Expose an inactive action, not an active falling edge. Retain the
        // recovery barrier until a neutral control packet arrives afterward.
        if(g_room_input_wait[h]) {if(trace)trace->hand[h].gates|=KLVR_FIRE_GATE_ROOM_ZEROED;ctl[h]={};}
    }
    PointSample teleport;
    const int other_hand=g_dominant==vr::TrackedControllerRole_LeftHand?1:0;
    for(const auto &a:g_actions) if(a.name=="/actions/move/in/teleport") {
        const bool active=a.set>=0 && (set_hands[a.set]&(1u<<other_hand));
        teleport=point_sample(now,active,other_hand,ctl[other_hand].connected);break;
    }
    for (int h=0;h<2;h++) if(g_rebind_wait[h]) {
        const auto &c=ctl[h];
        bool neutral=!(c.buttons&~KLVR_BTN_OPTICAL_FIRE_MODE) && c.trigger<=0.35f && c.grip<=0.35f && std::fabs(c.stick[0])<=0.2f && std::fabs(c.stick[1])<=0.2f;
        if(neutral) g_rebind_wait[h]=false;
        else {if(trace)trace->hand[h].gates|=KLVR_FIRE_GATE_REBIND_ZEROED;int connected=ctl[h].connected;ctl[h]={};ctl[h].connected=connected;}
    }

    // An optical finger pose can outlive the game's weapon action context.
    // Require an observed release after that context resumes; otherwise a
    // closed finger in a menu, during a pause or across reconnect fires as soon
    // as Alyx enables weapon input. Keep this gate separate from grip/menu and
    // leave ordinary controller trigger semantics unchanged.
    const int weapon_hand=g_dominant==vr::TrackedControllerRole_LeftHand?0:1;
    uint8_t weapon_hands=0;
    for(const auto &a:g_actions) if(a.name=="/actions/weapon/in/fire") {
        if(a.set>=0) weapon_hands=set_hands[a.set];break;
    }
    const bool interrupted=!std::isfinite(now) || !std::isfinite(g_last_update)
        || (g_last_update>0 && (now<g_last_update || now-g_last_update>0.2));
    // A blocked update must publish false too: unblocking may leave the same
    // interruption serial, and cannot resurrect a pre-recovery snapshot.
    g_fire_capture_ready_mask=!interrupted && now>0 && room_state!=1 && g_pending_dominant==g_dominant
        ? raw_capture_sources & weapon_hands & (1u<<weapon_hand):0;
    if(trace) {trace->weapon_hand=weapon_hand;trace->weapon_hands=weapon_hands;}
    bool optical_fire[2]={false,false};
    for(int h=0;h<2;h++) {
        const auto &c=ctl[h];
        const bool allowed=h==weapon_hand && c.connected && (weapon_hands&(1u<<h))
            && (c.buttons&KLVR_BTN_OPTICAL_FIRE_MODE);
        const bool was_ready=g_optical_fire_ready[h];
        if(!allowed || interrupted) g_optical_fire_ready[h]=false;
        else if(!(c.buttons&KLVR_BTN_OPTICAL_FIRE)) g_optical_fire_ready[h]=true;
        // Consume even rejected history. A tap made in a menu, during loss,
        // or before neutral rearm must not be replayed when input resumes.
        optical_fire[h]=g_optical_fire_delivery[h].update(fire_sequence[h],fire_age[h],
            (c.buttons&KLVR_BTN_OPTICAL_FIRE)!=0,allowed && !interrupted && was_ready,now);
        if(trace) {
            auto &t=trace->hand[h];t.after=fire_delivery(g_optical_fire_delivery[h]);
            t.ready_after=g_optical_fire_ready[h];t.room_wait_after=g_room_input_wait[h];t.rebind_wait_after=g_rebind_wait[h];
            const bool eligible=allowed && !interrupted && was_ready;
            t.gates|=(allowed?KLVR_FIRE_GATE_ALLOWED:0)|(interrupted?KLVR_FIRE_GATE_CLOCK_INTERRUPTED:0)|(eligible?KLVR_FIRE_GATE_ELIGIBLE:0);
            t.delivery_result=optical_fire[h];
            t.delivery_class=!eligible || !std::isfinite(now) || now<0 ? KLVR_FIRE_DELIVERY_REJECTED:
                !fire_sequence[h] || fire_sequence[h]==UINT64_MAX ? KLVR_FIRE_DELIVERY_LEVEL:
                t.before.held ? (optical_fire[h]?KLVR_FIRE_DELIVERY_HELD:KLVR_FIRE_DELIVERY_SEPARATING_RELEASE):
                optical_fire[h]?KLVR_FIRE_DELIVERY_EMITTED:KLVR_FIRE_DELIVERY_IDLE;
            t.delivered_after=fire_reference(t.after.delivered,t.sampled_edge,t.delivered_before);
            t.pending_after=fire_reference(t.after.pending,t.sampled_edge,t.pending_before);
            g_fire_delivered_reference[h]=t.delivered_after;g_fire_pending_reference[h]=t.pending_after;
        }

    }

    for (auto &a : g_actions) {
        if (a.type == A_Pose || a.type == A_Skeleton || a.type == A_Vibration) continue;
        uint8_t hands = a.set >= 0 ? set_hands[a.set] : 0;
        bool set_on = hands != 0;
        // Stateful gestures (double clicks, toggles, threshold hysteresis)
        // advance once per update, then all restricted queries share it.
        for(auto &b:a.bindings) {
            int h=physical_hand(b);
            if(!set_on || !(hands&(1u<<h)) || !ctl[h].connected) {reset_binding_state(b);continue;}
            b.sampled_active=true;
            auto effective=ctl[h];
            // Discrete weapon gestures held across a menu, disconnect or
            // suspended action loop must not become a fresh reload/eject or
            // inventory click on recovery. Rearm each button independently;
            // do not require releasing a carrying grip or alter controllers.
            const bool optical_button=a.name.rfind("/actions/weapon/in/",0)==0
                && (b.comp==C_FaceLower || b.comp==C_FaceUpper || (b.comp==C_Stick && b.sub==S_Click));
            if(optical_button) {
                if(!(effective.buttons&KLVR_BTN_OPTICAL_FIRE_MODE)) b.optical_awaits_release=true;
                else {
                    if(interrupted) b.optical_awaits_release=true;
                    if(b.optical_awaits_release) {
                        reset_binding_state(b);b.sampled_active=true;
                        if(interrupted || read(effective,b.comp).click) continue;
                        b.optical_awaits_release=false;
                    }
                }
            }
            if((a.name=="/actions/weapon/in/fire" || (a.name=="/actions/default/in/triggerpull" && h==weapon_hand))
               && (effective.buttons&KLVR_BTN_OPTICAL_FIRE_MODE)) {
                // Curl fires the gun; the original trigger remains available
                // to menu selection and physical object use independently.
                effective.trigger=optical_fire[h] ? 1.0f:0.0f;
                effective.buttons &= ~KLVR_BTN_TRIGGER;
                if(effective.trigger>0) effective.buttons |= KLVR_BTN_TRIGGER;
            }
            if(a.type==A_Boolean) b.sampled[0]=eval_digital(b,effective,now)?1.0f:0.0f;
            else eval_analog(b,effective,now,b.sampled);
        }
        for (int slot = 0; slot < 3; slot++) {
            State &st = a.state[slot];
            State nw;
            nw.update_time = st.update_time;
            uint32_t fire_selected_hand=0,fire_selected_component=0;
            for (auto &b : a.bindings) {
                if (!set_on) break;
                int hand=physical_hand(b);
                if (slot && hand != slot - 1) continue;
                if (!b.sampled_active) continue;
                nw.active = true;
                if (a.type == A_Boolean) {
                    if (b.sampled[0]!=0 && !nw.bstate) {
                        nw.bstate = true;
                        nw.origin = hand ? kRight : kLeft;
                        fire_selected_hand=hand+1;fire_selected_component=b.comp;
                    }
                } else {
                    const float *v=b.sampled;
                    float mag = std::fabs(v[0]) + std::fabs(v[1]) + std::fabs(v[2]);
                    float cur = std::fabs(nw.v[0]) + std::fabs(nw.v[1]) + std::fabs(nw.v[2]);
                    if (mag > cur || !nw.origin) {
                        memcpy(nw.v, v, sizeof nw.v);
                        nw.origin = hand ? kRight : kLeft;
                    }
                }
            }
            if(a.name=="/actions/move/in/teleport" && teleport.override_input) {
                nw=State{};nw.update_time=st.update_time;
                if(slot==0 || slot-1==teleport.hand) {
                    nw.active=teleport.active;nw.bstate=teleport.pressed;
                    nw.origin=teleport.hand?kRight:kLeft;
                }
            }
            if (a.type == A_Boolean) {
                nw.changed = nw.bstate != st.bstate;
                // Alyx can consume the release-change flag even on an inactive
                // teleport packet. A tracking/context cancellation is not a
                // deliberate release and must not carry that edge.
                if(a.name=="/actions/move/in/teleport" && teleport.override_input && !nw.active)
                    nw.changed=false;
            } else {
                for (int k = 0; k < 3; k++) nw.dv[k] = nw.v[k] - st.v[k];
                nw.changed = nw.dv[0] != 0 || nw.dv[1] != 0 || nw.dv[2] != 0;
            }
            if (nw.changed) nw.update_time = now;
            if (!nw.origin) nw.origin = st.origin;
            if (slot == 0 && a.type == A_Boolean && nw.bstate && !a.pressed_said) {
                a.pressed_said = true;
                logf("action %s pressed for the first time (%s controller)", a.name.c_str(),
                     nw.origin == kRight ? "right" : "left");
            }
            if (slot == 0 && trace_actions()) {
                if (a.type == A_Boolean && nw.changed)
                    logf("action %s = %d (%s)", a.name.c_str(), nw.bstate, nw.origin == kRight ? "right" : "left");
                else if (a.type != A_Boolean) {
                    bool was = std::fabs(st.v[0]) + std::fabs(st.v[1]) >= 0.5f;
                    bool is = std::fabs(nw.v[0]) + std::fabs(nw.v[1]) >= 0.5f;
                    if (was != is) logf("action %s = (%.2f %.2f) (%s)", a.name.c_str(), nw.v[0], nw.v[1],
                                        nw.origin == kRight ? "right" : "left");
                }
                if (a.type == A_Boolean && !nw.bstate) a.read_logged = false;
            }
            st = nw;
            if(trace && a.name=="/actions/weapon/in/fire")trace->cache[slot]=fire_cache(st,fire_selected_hand,fire_selected_component);
        }
    }
    g_fire_had_evaluation=true;
    g_fire_evaluation_epoch=trace?observation->ticket.epoch:0;
    g_fire_evaluation_id=trace?observation->ticket.id:0;
    g_last_update = now;
    // Publish at every game update, not only when Swift asks. A menu or loss
    // frame followed by recovery must still revoke an older neutral gesture.
    const bool new_runtime=g_slide_runtime_token!=runtime_token;
    g_slide_runtime_token=runtime_token;
    for(int h=0;h<2;h++)set_slide_available_locked(h,slide_available_locked(h,now,&ctl[h]),new_runtime);
    publish_slide_available_locked();
}

// Whether a restriction names a source we actually have: none (any), or a
// hand. Alyx polls every action for /user/gamepad as well as both hands, and
// treating that unknown handle as "any" reported the Sense controllers a
// second time as a gamepad - with the game then reading gamepad movement and
// turning off our stick and face buttons.
// KLVR_GAMEPAD_ANY=1 restores the old "any" answer (the A/B for replays).
bool restrict_is_device(vr::VRInputValueHandle_t restrict_to) {
    static const bool any = env_on("KLVR_GAMEPAD_ANY", false);
    g_fire_gamepad_known=true;g_fire_gamepad_any=any;
    return any || restrict_to == 0 || restrict_to == kLeft || restrict_to == kRight;
}

int slot_of(vr::VRInputValueHandle_t restrict_to) {
    return restrict_to == kLeft ? 1 : restrict_to == kRight ? 2 : 0;
}

// Which hand a pose/skeleton/haptic action follows, honouring a restriction.
int bound_hand(const Action &a, vr::VRInputValueHandle_t restrict_to, const Binding **which = nullptr) {
    for (auto &b : a.bindings) {
        if (restrict_to == kLeft && b.hand != 0) continue;
        if (restrict_to == kRight && b.hand != 1) continue;
        if (which) *which = &b;
        return b.hand;
    }
    if (a.type == A_Skeleton && a.skeleton_hand >= 0) return a.skeleton_hand;
    return -1;
}

// Offsets from the device ("raw") pose to SteamVR's other pose components.
// KLVR_TIP_OFFSET="x,y,z" moves the aim point.
Pose component_offset(const std::string &pose) {
    Pose p = { { 0, 0, 0 }, { 0, 0, 0, 1 } };
    if (pose == "tip") {
        p.p = { 0, 0, -0.05f };
        if (const char *v = getenv("KLVR_TIP_OFFSET")) sscanf(v, "%f,%f,%f", &p.p.x, &p.p.y, &p.p.z);
    }
    return p;
}

// Curls from Sense contact. Thumb: resting on a face button or the stick
// half-curls it, a press closes it. Index: follows the trigger once touched.
// Middle, ring and pinky: follow the grip (digital on Sense, so touch alone
// half-closes them, which is where a relaxed hand around the grip sits).
void curls_from(const klvr_controller &c, float curl[5]) {
    bool thumb_press = c.buttons & (KLVR_BTN_FACE_LOWER | KLVR_BTN_FACE_UPPER | KLVR_BTN_STICK);
    bool thumb_touch = c.touches & (KLVR_TOUCH_FACE_LOWER | KLVR_TOUCH_FACE_UPPER | KLVR_TOUCH_STICK);
    curl[0] = thumb_press ? 1.0f : thumb_touch ? 0.6f : 0.0f;
    bool index_touch = (c.touches & KLVR_TOUCH_TRIGGER) || c.trigger > 0;
    curl[1] = index_touch ? std::max(0.25f, c.trigger) : 0.0f;
    bool grip_touch = (c.touches & KLVR_TOUCH_GRIP) || (c.buttons & KLVR_BTN_GRIP);
    float g = std::max(c.grip, (c.buttons & KLVR_BTN_GRIP) ? 1.0f : grip_touch ? 0.5f : 0.0f);
    curl[2] = curl[3] = curl[4] = g;
}

} // namespace

static std::mutex g_skeleton_mu;
static klvr_hand_skeleton g_skeleton_sample[2];
static int g_skeleton_state[2];
static uint32_t g_skeleton_frame;

void input_frame_begin(const Frame &f) {
    klvr_hand_skeleton samples[2]; int states[2];
    for(int h=0;h<2;h++) states[h]=klvr_plat_hand_skeleton(h,f.display_time,&samples[h]);
    std::lock_guard<std::mutex> l(g_skeleton_mu);
    for(int h=0;h<2;h++) {g_skeleton_sample[h]=samples[h];g_skeleton_state[h]=states[h];}
    g_skeleton_frame=f.id;
}

static int hand_skeleton_sample(int hand,klvr_hand_skeleton &out) {
    Frame f=current_frame();
    {
        std::lock_guard<std::mutex> l(g_skeleton_mu);
        if(f.id && f.id==g_skeleton_frame) {out=g_skeleton_sample[hand];return g_skeleton_state[hand];}
    }
    return klvr_plat_hand_skeleton(hand,klvr_plat_now(),&out);
}

// Legacy input (IVRSystem::GetControllerState), laid out the way SteamVR
// reports a Touch controller: axis 0 stick, axis 1 trigger, axis 2 grip.
// Once the app has set an action manifest, SteamVR stops legacy input to it:
// the state is empty. Alyx sets one and still polls this, and it turns the
// player 90 degrees on k_EButton_A (X left, A right), so reporting the buttons
// here made X/square and A/cross turn. KLVR_LEGACY_INPUT=1 keeps them (A/B).
void legacy_controller_state(int hand, vr::VRControllerState_t *out) {
    klvr_controller c{};
    klvr_plat_controller(hand, &c);
    memset(out, 0, sizeof *out);
    // Airlock: atomic, because Fallout 4 VR polls this from its own OpenVR
    // thread while the game thread may too; the numbers run as before.
    static std::atomic<uint32_t> packet{0};
    out->unPacketNum = ++packet;
    static const bool keep_legacy = env_on("KLVR_LEGACY_INPUT", false);
    if (g_uses_input && !keep_legacy) return;
    auto bit = [](vr::EVRButtonId b) { return vr::ButtonMaskFromId(b); };
    if (c.buttons & KLVR_BTN_FACE_LOWER) out->ulButtonPressed |= bit(vr::k_EButton_A);
    if (c.buttons & KLVR_BTN_FACE_UPPER) out->ulButtonPressed |= bit(vr::k_EButton_ApplicationMenu);
    if (c.buttons & KLVR_BTN_MENU) out->ulButtonPressed |= bit(vr::k_EButton_ApplicationMenu);
    if (c.buttons & KLVR_BTN_SYSTEM) out->ulButtonPressed |= bit(vr::k_EButton_System);
    if (c.buttons & KLVR_BTN_STICK) out->ulButtonPressed |= bit(vr::k_EButton_Axis0);
    if ((c.buttons & KLVR_BTN_TRIGGER) || c.trigger >= 0.95f) out->ulButtonPressed |= bit(vr::k_EButton_Axis1);
    if ((c.buttons & KLVR_BTN_GRIP) || c.grip >= 0.95f) out->ulButtonPressed |= bit(vr::k_EButton_Grip) | bit(vr::k_EButton_Axis2);
    out->ulButtonTouched = out->ulButtonPressed;
    if (c.touches & KLVR_TOUCH_FACE_LOWER) out->ulButtonTouched |= bit(vr::k_EButton_A);
    if (c.touches & KLVR_TOUCH_FACE_UPPER) out->ulButtonTouched |= bit(vr::k_EButton_ApplicationMenu);
    if (c.touches & KLVR_TOUCH_STICK) out->ulButtonTouched |= bit(vr::k_EButton_Axis0);
    if ((c.touches & KLVR_TOUCH_TRIGGER) || c.trigger > 0) out->ulButtonTouched |= bit(vr::k_EButton_Axis1);
    if ((c.touches & KLVR_TOUCH_GRIP) || c.grip > 0) out->ulButtonTouched |= bit(vr::k_EButton_Axis2);
    out->rAxis[0] = { c.stick[0], c.stick[1] };
    out->rAxis[1] = { c.trigger, 0 };
    out->rAxis[2] = { c.grip, 0 };
}

// Airlock: KLVR_HAPTIC_HOLD_MS (Fallout 4 VR shim pack, item 10). A legacy
// game buzzes for longer by firing a pulse of at most 4 ms every frame, which
// at 15-22 game fps arrives as separate ticks 45-66 ms apart. A hold plays each
// pulse for at least that long, until the next one replaces it (the platform
// plays the newest: kl_ovrp_haptics_apply on the headset, which also plays any
// pulse for at least KL_HAPTICS_MIN_MS, 32 ms, so a hold only counts above
// that), and the re-fired pulses join up. 0 or unset: each pulse is asked for
// exactly as long as the game asked, as before.
static float haptic_hold_s() {
    float ms = env_float("KLVR_HAPTIC_HOLD_MS", 0);
    if (!(ms > 0)) return 0;
    if (ms > 1000) ms = 1000;
    logf("legacy haptic pulses held for at least %.0f ms (KLVR_HAPTIC_HOLD_MS)", ms);
    return ms / 1000;
}

void legacy_haptic_pulse(int hand, uint32_t, uint16_t us) {
    // SteamVR's legacy pulse is a single tick of `us` microseconds, 3999 max,
    // and its length is also its strength.
    float amp = std::min(1.0f, us / 3999.0f);
    static const float hold = haptic_hold_s();
    float secs = us / 1e6f;
    if (amp > 0 && secs < hold) secs = hold;   // a zero pulse stops the buzz, held or not
    klvr_plat_haptic(hand, amp, 0, secs);
}

} // namespace klvr

using namespace klvr;
extern "C" int klvr_input_weapon_hand(void) {
    std::lock_guard<std::mutex> lock(g_mu);
    return g_dominant==vr::TrackedControllerRole_LeftHand?0:1;
}
extern "C" int klvr_input_release_slide_available(int hand,uint64_t *epoch) {
    if(epoch)*epoch=0;
    if(hand<0 || hand>1)return 0;
    double updated=0;uint64_t current_epoch=0,room_epoch=0,hand_epoch=0;unsigned mask=0;uint32_t runtime_token=0;bool coherent=false;
    for(int retry=0;retry<3;retry++) {
        const auto before=g_slide_publication.sequence.load(std::memory_order_acquire);
        if(before&1u)continue;
        updated=g_slide_publication.updated_at.load(std::memory_order_relaxed);
        current_epoch=g_slide_publication.epoch[hand].load(std::memory_order_relaxed);
        mask=g_slide_publication.available_mask.load(std::memory_order_relaxed);
        runtime_token=g_slide_publication.runtime_token.load(std::memory_order_relaxed);
        room_epoch=g_slide_publication.room_interruption.load(std::memory_order_relaxed);
        hand_epoch=g_slide_publication.hand_interruption[hand].load(std::memory_order_relaxed);
        std::atomic_thread_fence(std::memory_order_acquire);
        if(before==g_slide_publication.sequence.load(std::memory_order_relaxed)) {coherent=true;break;}
    }
    if(!coherent)return 0;
    if(epoch)*epoch=current_epoch;
    const double now=klvr_plat_now();
    if(!(mask&(1u<<hand)) || !runtime_initialized() || runtime_token!=vr::VR_GetInitToken() ||
       !std::isfinite(now) || !std::isfinite(updated) || updated<=0 || now<updated || now-updated>0.2)return 0;
    // Native transport reads only, outside g_mu; no engine calls or logging.
    // Serial comparison detects loss/recovery even before another game tick.
    uint64_t interruption=0;
    if(klvr_room_input_state(&interruption)==1 || interruption!=room_epoch)return 0;
    uint64_t current_hand_epoch=0;
    return klvr_plat_optical_context(hand,&current_hand_epoch)==1 && current_hand_epoch==hand_epoch ? 1:0;
}
extern "C" int klvr_input_fire_capture_ready(int hand) {
    if(hand<0 || hand>1)return 0;
    double updated=0;uint64_t room_epoch=0,hand_epoch=0;unsigned mask=0;uint32_t runtime_token=0;bool coherent=false;
    for(int retry=0;retry<3;retry++) {
        const auto before=g_slide_publication.sequence.load(std::memory_order_acquire);
        if(before&1u)continue;
        updated=g_slide_publication.updated_at.load(std::memory_order_relaxed);
        mask=g_slide_publication.fire_capture_ready_mask.load(std::memory_order_relaxed);
        runtime_token=g_slide_publication.runtime_token.load(std::memory_order_relaxed);
        room_epoch=g_slide_publication.room_interruption.load(std::memory_order_relaxed);
        hand_epoch=g_slide_publication.hand_interruption[hand].load(std::memory_order_relaxed);
        std::atomic_thread_fence(std::memory_order_acquire);
        if(before==g_slide_publication.sequence.load(std::memory_order_relaxed)) {coherent=true;break;}
    }
    if(!coherent)return 0;
    const double now=klvr_plat_now();
    if(!(mask&(1u<<hand)) || !runtime_initialized() || runtime_token!=vr::VR_GetInitToken() ||
       !std::isfinite(now) || !std::isfinite(updated) || updated<=0 || now<updated || now-updated>0.2)return 0;
    uint64_t interruption=0;
    if(klvr_room_input_state(&interruption)==1 || interruption!=room_epoch)return 0;
    uint64_t current_hand_epoch=0;
    return klvr_plat_optical_context(hand,&current_hand_epoch)==1 && current_hand_epoch==hand_epoch ? 1:0;
}
static void fire_trace_config_locked(klvr_fire_trace_config *out,uint64_t epoch) {
    *out={};out->schema=KLVR_FIRE_TRACE_SCHEMA;out->bytes=sizeof *out;
    out->flags=KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY;out->generation=g_fire_config_generation;
    if(g_fire_config_generation==UINT64_MAX)out->flags|=KLVR_FIRE_TRACE_GENERATION_EXHAUSTED;
    out->runtime_token=vr::VR_GetInitToken();out->supports_dominant=g_supports_dominant;
    out->dominant=g_dominant;out->pending_dominant=g_pending_dominant;out->hands_only_applied=g_fire_hands_only_applied;
    out->gamepad_any_known=g_fire_gamepad_known;out->gamepad_any=g_fire_gamepad_any;
    out->runtime_initialized=runtime_initialized();out->identity=g_fire_identity;
    out->last_evaluation_reference_status=g_fire_had_evaluation?1:0;
    if(epoch && g_fire_had_evaluation && g_fire_evaluation_epoch==epoch) {
        out->last_evaluation_epoch=g_fire_evaluation_epoch;out->last_evaluation_id=g_fire_evaluation_id;
        out->last_evaluation_reference_status=2;
    }
    for(const auto &a:g_actions) if(a.name=="/actions/weapon/in/fire") {
        out->fire_type=a.type;out->fire_set_plus_one=a.set+1;
        out->binding_total=a.bindings.size()>UINT32_MAX?UINT32_MAX:(uint32_t)a.bindings.size();
        out->binding_count=std::min(out->binding_total,(uint32_t)KLVR_FIRE_TRACE_BINDINGS);
        if(a.bindings.size()>KLVR_FIRE_TRACE_BINDINGS)out->flags|=KLVR_FIRE_TRACE_CONFIG_TRUNCATED;
        for(uint32_t i=0;i<out->binding_count;i++) {
            const auto &b=a.bindings[i];auto &t=out->bindings[i];
            t.logical_hand=b.hand;t.physical_hand=physical_hand(b);t.component=b.comp;t.sub=b.sub;t.dpad_click=b.dpad_click;t.fixed_hand=b.fixed_hand;
            t.constant_bits=fire_bits(b.constant);t.on_bits=fire_bits(b.on_at);t.off_bits=fire_bits(b.off_at);t.latch=b.latch;t.prev=b.prev;t.double_held=b.double_held;
            t.sampled_active=b.sampled_active;t.awaits_release=b.optical_awaits_release;t.last_press_bits=fire_bits(b.last_press);
            for(int j=0;j<3;j++)t.sampled_bits[j]=fire_bits(b.sampled[j]);
        }
        for(int slot=0;slot<3;slot++)out->cache[slot]=fire_cache(a.state[slot]);
        break;
    }
}
extern "C" int klvr_input_fire_trace_config(klvr_fire_trace_config *out) {
    if(!out)return 0;
    std::lock_guard<std::mutex> lock(g_mu);fire_trace_config_locked(out,0);return 1;
}
extern "C" uint64_t klvr_input_fire_trace_snapshot(uint64_t epoch) {
    if(!epoch)return 0;
    klvr_fire_trace_event event{};klvr_fire_trace_ticket ticket{};
    {
        std::lock_guard<std::mutex> lock(g_mu);
        ticket=klvr_fire_trace_reserve(epoch);if(!ticket.epoch)return 0;
        event.kind=KLVR_FIRE_TRACE_CONFIG;event.config_generation=g_fire_config_generation;
        if(g_fire_config_generation==UINT64_MAX)event.flags|=KLVR_FIRE_TRACE_GENERATION_EXHAUSTED;
        fire_trace_config_locked(&event.data.config,epoch);
    }
#ifdef KLVR_FIRE_IDENTITY_TESTING
    if(auto hook=g_identity_before_snapshot_finish.load())hook(ticket.id);
#endif
    klvr_fire_trace_finish(ticket,&event);return ticket.id;
}

static void fire_identity_routes_locked(FireIdentityRoutes &out) {
    out.supports_dominant=g_supports_dominant;out.hands_only=g_fire_hands_only_applied;
    for(const auto &a:g_actions) if(a.name=="/actions/weapon/in/fire") {
        out.present=1;out.type=a.type;out.set_plus_one=a.set+1;
        if(a.set>=0) {
            if((size_t)a.set>=g_sets.size())out.flags|=KLVR_FIRE_IDENTITY_ROUTES_UNAVAILABLE;
            else {
                const auto &name=g_sets[a.set].name;
                if(name.size()>sizeof out.set_name)out.flags|=KLVR_FIRE_IDENTITY_SET_NAME_TRUNCATED;
                else {out.set_name_bytes=(uint32_t)name.size();memcpy(out.set_name,name.data(),name.size());}
            }
        }
        out.total=a.bindings.size()>UINT32_MAX?UINT32_MAX:(uint32_t)a.bindings.size();
        out.count=std::min(out.total,(uint32_t)KLVR_FIRE_IDENTITY_ROUTES);
        if(a.bindings.size()>KLVR_FIRE_IDENTITY_ROUTES)out.flags|=KLVR_FIRE_IDENTITY_ROUTES_TRUNCATED;
        for(uint32_t i=0;i<out.count;i++) {
            const auto &b=a.bindings[i];auto &v=out.routes[i];
            v={uint32_t(b.hand),uint32_t(b.comp),uint32_t(b.sub),uint32_t(b.dpad_click),uint32_t(b.fixed_hand),
               fire_bits(b.constant),fire_bits(b.on_at),fire_bits(b.off_at)};
        }
        break;
    }
}
#ifdef KLVR_FIRE_IDENTITY_TESTING
extern "C" void klvr_fire_identity_test_before_hash(void (*hook)(uint64_t)) {g_identity_before_hash.store(hook);}
extern "C" void klvr_fire_identity_test_before_snapshot_finish(void (*hook)(uint64_t)) {g_identity_before_snapshot_finish.store(hook);}
extern "C" void klvr_fire_identity_test_seed_generation(uint64_t generation) {
    std::lock_guard<std::mutex> lock(g_mu);g_fire_config_generation=generation;
}
#endif
namespace klvr { namespace impl {

vr::EVRInputError IVRInput__SetActionManifestPath(void *, const char *raw_path) {
    if (!raw_path) return vr::VRInputError_InvalidParam;
    std::string p = slashes(raw_path);
    Json m;
    JsonSource manifest_source,binding_source;
    klvr_fire_runtime_identity identity{};
    FireIdentityRoutes routes;
    std::string err;
    if (!Json::parse_file(p, m, err,&manifest_source)) {
        logf("SetActionManifestPath(%s): %s", raw_path, err.c_str());
        return vr::VRInputError_MismatchedActionManifest;
    }
    {
    std::lock_guard<std::mutex> l(g_mu);
    if(g_fire_config_generation!=UINT64_MAX)++g_fire_config_generation;
    g_fire_evaluation_epoch=g_fire_evaluation_id=0;g_fire_had_evaluation=false;
    g_uses_input = true;
    g_optical_fire_ready[0]=g_optical_fire_ready[1]=false;
    g_last_update=0;
    invalidate_slide_available_locked();
    g_supports_dominant=m["supports_dominant_hand_setting"].type==Json::Bool && m["supports_dominant_hand_setting"].b;
    if(!g_supports_dominant) g_dominant=g_pending_dominant=vr::TrackedControllerRole_RightHand;
    // Loading the same manifest twice must not accumulate duplicate bindings.
    for(auto &a:g_actions) {a.bindings.clear();for(auto &state:a.state) state=State{};}
    size_t slash = p.find_last_of('/');
    g_manifest_dir = slash == std::string::npos ? "" : p.substr(0, slash);
    for (auto &s : m["action_sets"].a) set_index(s["name"].str());
    for (auto &a : m["actions"].a) {
        Action &act = action_named(a["name"].str());
        act.type = type_of(a["type"].str());
        std::string sk = lower(a["skeleton"].str());
        act.skeleton_hand = sk.find("left") != std::string::npos ? 0 : sk.find("right") != std::string::npos ? 1 : -1;
    }

    // Our controller type first, then anything the game shipped whose
    // component names we know.
    std::vector<std::string> tries;
    bool has_override=false;
    if (const char *f = getenv("KLVR_BINDING_FILE")) {tries.push_back(f);has_override=true;}
    char type[64] = "oculus_touch";
    if (const char *t = getenv("KLVR_CONTROLLER_TYPE")) snprintf(type, sizeof type, "%s", t);
    // frame_controller (Steam Frame) is the layout Alyx's ARM build was made for
    // and the closest to Sense, so it is the first fallback.
    const char *fallbacks[] = { type, "frame_controller", "oculus_touch", "knuckles", "holographic_controller", "vive_controller" };
    for (const char *want : fallbacks)
        for (auto &d : m["default_bindings"].a)
            if (d["controller_type"].str() == want) tries.push_back(join_dir(g_manifest_dir, d["binding_url"].str()));
    bool loaded = false;
    uint32_t ordinal=0;
    for (auto &f : tries) {
        if(ordinal!=UINT32_MAX)++ordinal;
        Json b;
        JsonSource candidate_source;
        if (!Json::parse_file(f, b, err,&candidate_source)) { logf("binding %s: %s", f.c_str(), err.c_str()); continue; }
        load_bindings(b);
        binding_source=std::move(candidate_source);
        identity.selection_kind=has_override && ordinal==1?KLVR_FIRE_IDENTITY_SELECTION_OVERRIDE:KLVR_FIRE_IDENTITY_SELECTION_DEFAULT;
        identity.selection_ordinal=ordinal;
        logf("SetActionManifestPath: %zu actions, %zu sets, bindings from %s", m["actions"].size(), g_sets.size(), f.c_str());
        loaded = true;
        break;
    }
    if (!loaded) logf("SetActionManifestPath: no usable binding file; only skeleton actions will work");
    default_skeleton_bindings();
    g_fire_hands_only_applied=env_on("KL_ALYX_HANDS_ONLY",false);
    if(g_fire_hands_only_applied) {
        // A deliberate left-little-finger menu gesture has a dedicated raw
        // menu bit. Keep it independent of weapon handedness and reload.
        for(auto &a:g_actions) if(a.name=="/actions/dev/in/togglemenu") {
            Binding b;b.hand=0;b.comp=C_Menu;b.sub=S_Click;b.fixed_hand=true;
            a.bindings.push_back(b);
        }
    }
    fire_identity_routes_locked(routes);
    identity.schema=KLVR_FIRE_IDENTITY_SCHEMA;identity.bytes=sizeof identity;
    identity.generation=g_fire_config_generation;
    identity.status=g_fire_config_generation==UINT64_MAX?KLVR_FIRE_IDENTITY_EXHAUSTED:KLVR_FIRE_IDENTITY_PENDING;
    identity.manifest_bytes=manifest_source.bytes.size();identity.binding_bytes=binding_source.bytes.size();
    identity.flags=routes.flags;
    if(!loaded)identity.flags|=KLVR_FIRE_IDENTITY_BINDING_NONE;
    if(manifest_source.read_error || binding_source.read_error)identity.flags|=KLVR_FIRE_IDENTITY_READ_ERROR;
    g_fire_identity_route_mutated=false;
    g_fire_identity=identity;
    } // Preserve the existing commit order, but never hash while g_mu is held.
#ifdef KLVR_FIRE_IDENTITY_TESTING
    if(auto hook=g_identity_before_hash.load())hook(identity.generation);
#endif
    fire_identity_finish(identity,manifest_source.bytes,binding_source.bytes,routes);
    {
        std::lock_guard<std::mutex> l(g_mu);
        // Another caller may commit while this digest is being calculated.
        // A saturated generation cannot distinguish commits, so never publish
        // its completed digest as if that generation were unique.
        if(identity.generation!=UINT64_MAX && g_fire_config_generation==identity.generation) {
            if(g_fire_identity_route_mutated) {
                identity.flags=(identity.flags&~KLVR_FIRE_IDENTITY_ROUTES_HASH)|KLVR_FIRE_IDENTITY_ROUTES_UNAVAILABLE;
                memset(identity.static_fire_routes_sha256,0,32);identity.status=KLVR_FIRE_IDENTITY_INCOMPLETE;
            }
            g_fire_identity=identity;
        }
    }
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetActionSetHandle(void *, const char *name, vr::VRActionSetHandle_t *out) {
    if (!name || !out) return vr::VRInputError_InvalidParam;
    std::lock_guard<std::mutex> l(g_mu);
    *out = kSetTag | (uint64_t)(set_index(name) + 1);
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetActionHandle(void *, const char *name, vr::VRActionHandle_t *out) {
    if (!name || !out) return vr::VRInputError_InvalidParam;
    std::lock_guard<std::mutex> l(g_mu);
    Action &a = action_named(name);
    *out = (vr::VRActionHandle_t)(&a - &g_actions[0] + 1);
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetInputSourceHandle(void *, const char *path, vr::VRInputValueHandle_t *out) {
    if (!path || !out) return vr::VRInputError_InvalidParam;
    std::lock_guard<std::mutex> l(g_mu);
    std::string p = lower(path);
    for (size_t i = 1; i < g_sources.size(); i++)
        if (g_sources[i] == p) { *out = i; return vr::VRInputError_None; }
    g_sources.push_back(p);
    *out = g_sources.size() - 1;
    logf("GetInputSourceHandle(%s) -> %llu (new)", path, (unsigned long long)*out);
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__UpdateActionState(void *, vr::VRActiveActionSet_t *sets, uint32_t size, uint32_t count) {
    if (count && (!sets || size < sizeof(vr::VRActionSetHandle_t))) return vr::VRInputError_InvalidParam;
    FireObservation observation; // destructor enqueues after the following lock dies
    std::lock_guard<std::mutex> l(g_mu);
    // A set can be listed more than once (once per hand, say), and each entry
    // enables it for the hands that entry names, so they accumulate. A
    // restricted entry's secondary set takes the OTHER hand(s), which is how
    // SteamVR lets one hand hold a weapon set while the other keeps its own.
    std::vector<uint8_t> hands(g_sets.size() + 1, 0);
    auto index_of = [](vr::VRActionSetHandle_t h, uint64_t n, uint64_t &idx) {
        idx = (h & ~kSetTag) - 1;
        return (h & kSetTag) && idx < n;
    };
    for (uint32_t i = 0; i < count; i++) {
        const vr::VRActiveActionSet_t *s = (const vr::VRActiveActionSet_t *)((const char *)sets + (size_t)i * size);
        uint64_t idx;
        if (!index_of(s->ulActionSet, g_sets.size(), idx)) return vr::VRInputError_InvalidHandle;
        uint8_t mine = 3;
        if (size >= offsetof(vr::VRActiveActionSet_t, ulSecondaryActionSet)) {
            vr::VRInputValueHandle_t r = s->ulRestrictedToDevice;
            mine = r == kLeft ? 1 : r == kRight ? 2 : 3;
        }
        hands[idx] |= mine;
        uint64_t sec;
        if (mine != 3 && size >= offsetof(vr::VRActiveActionSet_t, unPadding) && s->ulSecondaryActionSet &&
            index_of(s->ulSecondaryActionSet, g_sets.size(), sec))
            hands[sec] |= (uint8_t)(3 & ~mine);
    }
    // Which sets are live for which hands, each time that changes (bounded):
    // a control that does nothing is most often a set the game never enabled.
    static std::vector<uint8_t> last;
    static int said;
    if (hands != last && said < 40) {
        said++;
        last = hands;
        std::string line;
        for (size_t i = 0; i < g_sets.size(); i++) {
            if (!hands[i]) continue;
            line += " " + g_sets[i].name + (hands[i] == 3 ? "" : hands[i] == 1 ? "(left)" : "(right)");
        }
        logf("active action sets:%s", line.empty() ? " none" : line.c_str());
    }
    if(g_supports_dominant && g_dominant!=g_pending_dominant) {
        g_dominant=g_pending_dominant;
        for(auto &a:g_actions) for(auto &b:a.bindings) reset_binding_state(b);
        g_rebind_wait[0]=g_rebind_wait[1]=true;
        logf("dominant hand: %s (component bindings remapped; release held controls to rearm)",
             g_dominant==vr::TrackedControllerRole_LeftHand?"left":"right");
    }
    observation.begin(KLVR_FIRE_TRACE_EVALUATION);
    update_locked(hands.data(),&observation);
    observation.committed=true;
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetDigitalActionData(void *, vr::VRActionHandle_t h, vr::InputDigitalActionData_t *out,
                                                 uint32_t size, vr::VRInputValueHandle_t restrict_to) {
    if (!out || size < sizeof *out) return vr::VRInputError_InvalidParam;
    FireObservation observation; // never enqueue while g_mu is held
    std::lock_guard<std::mutex> l(g_mu);
    Action *a = action_of(h);
    if (!a) return vr::VRInputError_InvalidHandle;
    if (a->type != A_Boolean && a->type != A_Unknown) return vr::VRInputError_WrongType;
    memset(out, 0, sizeof *out);
    if(a->name=="/actions/weapon/in/fire")observation.begin(KLVR_FIRE_TRACE_QUERY);
    auto *trace=observation.ticket.epoch?&observation.event.data.query:nullptr;
    if(trace) {
        trace->runtime_token=vr::VR_GetInitToken();trace->restrict_to=restrict_to;
        trace->restriction_kind=restrict_to==0?0:restrict_to==kLeft?1:restrict_to==kRight?2:3;
        trace->evaluation_reference_status=g_fire_had_evaluation?1:0;
        if(g_fire_evaluation_epoch==observation.ticket.epoch) {trace->evaluation_epoch=g_fire_evaluation_epoch;trace->evaluation_id=g_fire_evaluation_id;trace->evaluation_reference_status=2;}
    }
    // A source we have no device for (Alyx asks for /user/gamepad): inactive,
    // not "any" - see restrict_is_device.
    if (!restrict_is_device(restrict_to)) {observation.committed=true;return vr::VRInputError_None;}
    if(trace)trace->restriction_accepted=1;
    const State &s = a->state[slot_of(restrict_to)];
    out->bActive = s.active;
    out->activeOrigin = s.origin;
    out->bState = s.bstate;
    out->bChanged = s.changed;
    double query_now=0;
    if(s.update_time)query_now=klvr_plat_now();
    out->fUpdateTime = s.update_time ? (float)(s.update_time - query_now) : 0.0f;
    if(trace) {
        trace->active=out->bActive;trace->state=out->bState;trace->changed=out->bChanged;trace->retained_origin=out->activeOrigin;
        trace->update_time_bits=fire_bits(out->fUpdateTime);trace->clock_sampled=s.update_time!=0;trace->now_bits=fire_bits(query_now);
    }
    observation.committed=true;
    if (s.bstate && !a->read_said) {
        a->read_said = true;
        logf("game read %s as pressed for the first time (restrict %llu)", a->name.c_str(), (unsigned long long)restrict_to);
    }
    if (s.bstate && !a->read_logged && trace_actions()) {
        a->read_logged = true;
        logf("game read %s = 1 (restrict %llu)", a->name.c_str(), (unsigned long long)restrict_to);
    }
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetAnalogActionData(void *, vr::VRActionHandle_t h, vr::InputAnalogActionData_t *out,
                                                uint32_t size, vr::VRInputValueHandle_t restrict_to) {
    if (!out || size < sizeof *out) return vr::VRInputError_InvalidParam;
    std::lock_guard<std::mutex> l(g_mu);
    Action *a = action_of(h);
    if (!a) return vr::VRInputError_InvalidHandle;
    if (a->type != A_Vector1 && a->type != A_Vector2 && a->type != A_Vector3 && a->type != A_Unknown)
        return vr::VRInputError_WrongType;
    memset(out, 0, sizeof *out);
    if (!restrict_is_device(restrict_to)) return vr::VRInputError_None;
    const State &s = a->state[slot_of(restrict_to)];
    out->bActive = s.active;
    out->activeOrigin = s.origin;
    out->x = s.v[0]; out->y = s.v[1]; out->z = s.v[2];
    out->deltaX = s.dv[0]; out->deltaY = s.dv[1]; out->deltaZ = s.dv[2];
    out->fUpdateTime = s.update_time ? (float)(s.update_time - klvr_plat_now()) : 0.0f;
    // KLVR_ANALOG_FRESH=1: report every analog action as updated this frame
    // (A/B: a held stick otherwise reports an ever older update time).
    static int fresh = -1;
    if (fresh < 0) fresh = env_on("KLVR_ANALOG_FRESH", false);
    if (fresh) out->fUpdateTime = 0.0f;
    if (trace_actions()) {
        // Every analog action the game polls, once, and then each time it
        // reads a deflected value for the first time after a rest.
        bool on = std::fabs(s.v[0]) + std::fabs(s.v[1]) >= 0.5f;
        if (!a->analog_polled) { a->analog_polled = true; logf("game polls analog %s (restrict %llu)", a->name.c_str(), (unsigned long long)restrict_to); }
        {   // Each (action, restriction) the first time it reads deflected, and its value.
            static std::vector<std::pair<std::string, uint64_t>> seen;
            auto key = std::make_pair(a->name, (uint64_t)restrict_to);
            if (on && std::find(seen.begin(), seen.end(), key) == seen.end()) {
                seen.push_back(key);
                logf("analog %s restrict %llu -> (%.2f %.2f) active %d origin %llu", a->name.c_str(),
                     (unsigned long long)restrict_to, s.v[0], s.v[1], s.active, (unsigned long long)s.origin);
            }
            static std::vector<std::pair<std::string, uint64_t>> polled;
            if (std::find(polled.begin(), polled.end(), key) == polled.end()) {
                polled.push_back(key);
                logf("analog poll %s restrict %llu", a->name.c_str(), (unsigned long long)restrict_to);
            }
        }
        if (on && !a->analog_on) {
            a->analog_on = true;
            logf("game read analog %s = (%.2f %.2f) active %d", a->name.c_str(), s.v[0], s.v[1], s.active);
            // KLVR_TRACE_CALLERS=1: who in the game read it (first 6 times per action).
            static int callers = -1;
            if (callers < 0) callers = env_on("KLVR_TRACE_CALLERS", false);
            if (callers && kl_fault_print_frames && a->callers_shown < 6) {
                a->callers_shown++;
                kl_fault_print_frames(stderr, nullptr);
                void **fp = (void **)__builtin_frame_address(0);
                for (int i = 0; fp && i < 4; i++) { logf("  raw frame %d: %p (out=%p)", i, fp[1], (void *)out); fp = (void **)fp[0]; }
            }
        }
        if (!on) a->analog_on = false;
    }
    return vr::VRInputError_None;
}

static vr::EVRInputError pose_at(vr::VRActionHandle_t h, vr::ETrackingUniverseOrigin u, double t,
                                 vr::InputPoseActionData_t *out, uint32_t size, vr::VRInputValueHandle_t restrict_to) {
    if (!out || size < sizeof *out) return vr::VRInputError_InvalidParam;
    int hand;
    std::string pose;
    bool skeletal;
    {
        std::lock_guard<std::mutex> l(g_mu);
        Action *a = action_of(h);
        if (!a) return vr::VRInputError_InvalidHandle;
        skeletal=a->type==A_Skeleton;
        if (a->type != A_Pose && !skeletal && a->type != A_Unknown) return vr::VRInputError_WrongType;
        const Binding *b = nullptr;
        // Skeletal actions expose their root through the same pose API. Their
        // model-space bones use the physical raw-device frame and anatomical
        // hand binding, including while the separate aim pose is overridden.
        hand = bound_hand(*a, skeletal?0:restrict_to, &b);
        pose = skeletal?"raw":b ? b->pose : "raw";
    }
    memset(out, 0, sizeof *out);
    if (hand < 0) { out->pose.mDeviceToAbsoluteTracking = identity34(); return vr::VRInputError_None; }
    klvr_controller c{};
    klvr_plat_controller(hand, &c);
    klvr_tracked g{};
    klvr_plat_hand(hand, t, &g);
    Pose off;
    if (pose == "grip" || pose == "handgrip") off = { { 0, 0, 0 }, { 0, 0, 0, 1 } };
    else off = pmul(raw_from_grip(hand), component_offset(pose));
    // Only the input action pose changes during deliberate teleport aim. The
    // standing head, skeleton and general device poses retain physical tracking.
    if(!skeletal && c.connected && !klvr_point_teleport_separate_pose() && point_pose(hand,klvr_plat_now(),&g)) off={{0,0,0},{0,0,0,1}};
    fill_pose(&out->pose, g, u, &off);
    out->pose.bDeviceIsConnected = c.connected;
    out->bActive = c.connected;
    out->activeOrigin = hand ? kRight : kLeft;
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetPoseActionDataRelativeToNow(void *, vr::VRActionHandle_t h, vr::ETrackingUniverseOrigin u,
                                                           float seconds, vr::InputPoseActionData_t *out, uint32_t size,
                                                           vr::VRInputValueHandle_t restrict_to) {
    return pose_at(h, u, klvr_plat_now() + seconds, out, size, restrict_to);
}

vr::EVRInputError IVRInput__GetPoseActionDataForNextFrame(void *, vr::VRActionHandle_t h, vr::ETrackingUniverseOrigin u,
                                                          vr::InputPoseActionData_t *out, uint32_t size,
                                                          vr::VRInputValueHandle_t restrict_to) {
    Frame f = current_frame();
    return pose_at(h, u, f.id ? f.display_time : klvr_plat_now(), out, size, restrict_to);
}

vr::EVRInputError IVRInput__GetPoseActionData(void *self, vr::VRActionHandle_t h, vr::ETrackingUniverseOrigin u,
                                              float seconds, vr::InputPoseActionData_t *out, uint32_t size,
                                              vr::VRInputValueHandle_t restrict_to) {
    return IVRInput__GetPoseActionDataRelativeToNow(self, h, u, seconds, out, size, restrict_to);
}

// ---- skeleton -------------------------------------------------------------
static vr::EVRInputError skeleton_hand(vr::VRActionHandle_t h, int &hand) {
    std::lock_guard<std::mutex> l(g_mu);
    Action *a = action_of(h);
    if (!a) return vr::VRInputError_InvalidHandle;
    if (a->type != A_Skeleton && a->type != A_Unknown) return vr::VRInputError_WrongType;
    hand = bound_hand(*a, 0);
    return hand < 0 ? vr::VRInputError_NoData : vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetSkeletalActionData(void *, vr::VRActionHandle_t h, vr::InputSkeletalActionData_t *out,
                                                  uint32_t size) {
    if (!out || size < sizeof *out) return vr::VRInputError_InvalidParam;
    int hand;
    vr::EVRInputError e = skeleton_hand(h, hand);
    memset(out, 0, sizeof *out);
    if (e == vr::VRInputError_NoData) return vr::VRInputError_None;
    if (e) return e;
    klvr_controller c{};
    klvr_plat_controller(hand, &c);
    out->bActive = c.connected;
    out->activeOrigin = hand ? kRight : kLeft;
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetDominantHand(void *, vr::ETrackedControllerRole *out) {
    if (!out) return vr::VRInputError_InvalidParam;
    std::lock_guard<std::mutex> l(g_mu);
    if(!g_supports_dominant) return vr::VRInputError_InvalidParam;
    *out = g_dominant;
    return vr::VRInputError_None;
}
vr::EVRInputError IVRInput__SetDominantHand(void *, vr::ETrackedControllerRole r) {
    std::lock_guard<std::mutex> l(g_mu);
    if(!g_supports_dominant || (r!=vr::TrackedControllerRole_LeftHand && r!=vr::TrackedControllerRole_RightHand))
        return vr::VRInputError_InvalidParam;
    g_pending_dominant = r;
    if(g_pending_dominant!=g_dominant)invalidate_slide_available_locked();
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetBoneCount(void *, vr::VRActionHandle_t h, uint32_t *n) {
    int hand;
    vr::EVRInputError e = skeleton_hand(h, hand);
    if (e && e != vr::VRInputError_NoData) return e;
    if (n) *n = kBoneCount;
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetBoneHierarchy(void *, vr::VRActionHandle_t, vr::BoneIndex_t *out, uint32_t count) {
    if (!out || count < kBoneCount) return vr::VRInputError_BufferTooSmall;
    for (int i = 0; i < kBoneCount; i++) out[i] = (vr::BoneIndex_t)skel_parent(i);
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetBoneName(void *, vr::VRActionHandle_t, vr::BoneIndex_t i, char *buf, uint32_t size) {
    const char *n = skel_bone_name(i);
    if (!n) return vr::VRInputError_InvalidBoneIndex;
    return put_string(n, buf, size) > size ? vr::VRInputError_BufferTooSmall : vr::VRInputError_None;
}

static void to_space(vr::EVRSkeletalTransformSpace space, vr::VRBoneTransform_t *xf) {
    if (space != vr::VRSkeletalTransformSpace_Model) return;
    vr::VRBoneTransform_t m[kBoneCount];
    skel_to_model(xf, m);
    memcpy(xf, m, sizeof m);
}

vr::EVRInputError IVRInput__GetSkeletalReferenceTransforms(void *, vr::VRActionHandle_t h, vr::EVRSkeletalTransformSpace space,
                                                           vr::EVRSkeletalReferencePose which, vr::VRBoneTransform_t *out,
                                                           uint32_t count) {
    if (!out || count < kBoneCount) return vr::VRInputError_BufferTooSmall;
    int hand;
    vr::EVRInputError e = skeleton_hand(h, hand);
    if (e == vr::VRInputError_NoData) hand = 0;
    else if (e) return e;
    vr::VRBoneTransform_t xf[kBoneCount];
    skel_reference(hand, which, xf);
    to_space(space, xf);
    memcpy(out, xf, sizeof xf);
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetSkeletalTrackingLevel(void *, vr::VRActionHandle_t h, vr::EVRSkeletalTrackingLevel *out) {
    int hand; vr::EVRInputError e=skeleton_hand(h,hand);
    if(e) return e;
    klvr_hand_skeleton sample{};
    int state=hand_skeleton_sample(hand,sample);
    constexpr uint32_t all=((1u<<26)-2);
    if (out) *out = state==1 && (sample.tracked&all)==all && skel_tracking_calibrated(hand)
        ? vr::VRSkeletalTracking_Full : vr::VRSkeletalTracking_Partial;
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetSkeletalBoneData(void *, vr::VRActionHandle_t h, vr::EVRSkeletalTransformSpace space,
                                                vr::EVRSkeletalMotionRange range, vr::VRBoneTransform_t *out, uint32_t count) {
    if (!out || count < kBoneCount) return vr::VRInputError_BufferTooSmall;
    int hand;
    vr::EVRInputError e = skeleton_hand(h, hand);
    if (e) return e;
    klvr_controller c{};
    klvr_plat_controller(hand, &c);
    if (!c.connected) return vr::VRInputError_NoData;
    float curl[5];
    curls_from(c, curl);
    vr::VRBoneTransform_t xf[kBoneCount];
    klvr_hand_skeleton sample{};
    int tracked=hand_skeleton_sample(hand,sample);
    if(tracked<0) return vr::VRInputError_NoData;
    klvr_tracked grip{}; Frame frame=current_frame();
    klvr_plat_hand(hand,frame.id?frame.display_time:klvr_plat_now(),&grip);
    if(tracked==1 && !grip.valid) return vr::VRInputError_NoData;
    // Joint geometry is local to its own source grip, not to a separately
    // filtered, predicted or earlier game-frame control pose. The root pose
    // action still supplies the filtered placement of that local skeleton.
    const auto &reference=tracked==1 && sample.has_grip_reference ? sample.grip_reference:grip.pose;
    Pose raw=pmul(to_pose(reference),raw_from_grip(hand));
    klvr_pose raw_pose={{raw.p.x,raw.p.y,raw.p.z},{raw.q.x,raw.q.y,raw.q.z,raw.q.w}};
    if(tracked!=1 || !grip.valid || !skel_tracked(hand,sample,raw_pose,curl,xf))
        skel_pose(hand, curl, range, xf);
    to_space(space, xf);
    memcpy(out, xf, sizeof xf);
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetSkeletalSummaryData(void *, vr::VRActionHandle_t h, vr::EVRSummaryType,
                                                   vr::VRSkeletalSummaryData_t *out) {
    if (!out) return vr::VRInputError_InvalidParam;
    int hand;
    vr::EVRInputError e = skeleton_hand(h, hand);
    if (e) return e;
    klvr_controller c{};
    klvr_plat_controller(hand, &c);
    memset(out, 0, sizeof *out);
    curls_from(c, out->flFingerCurl);
    for (int i = 0; i < 4; i++) out->flFingerSplay[i] = 0.2f;
    klvr_hand_skeleton sample{};
    int tracked=hand_skeleton_sample(hand,sample);
    if(tracked<0) return vr::VRInputError_NoData;
    if(tracked==1) skel_tracked_summary(sample,out->flFingerCurl,out->flFingerSplay);
    return vr::VRInputError_None;
}

// "Compressed" bone data is opaque to the game: it only ever hands it back to
// DecompressSkeletalBoneData (usually after sending it over the network). So
// the format is ours: a tag, then the 31 parent-space transforms.
namespace { struct Packed { uint32_t tag; uint32_t count; vr::VRBoneTransform_t xf[kBoneCount]; }; }

vr::EVRInputError IVRInput__GetSkeletalBoneDataCompressed(void *self, vr::VRActionHandle_t h, vr::EVRSkeletalMotionRange range,
                                                          void *buf, uint32_t size, uint32_t *required) {
    if (required) *required = sizeof(Packed);
    if (!buf || size < sizeof(Packed)) return vr::VRInputError_BufferTooSmall;
    Packed p;
    p.tag = 0x4b534c4b;   // "KLSK"
    p.count = kBoneCount;
    vr::EVRInputError e = IVRInput__GetSkeletalBoneData(self, h, vr::VRSkeletalTransformSpace_Parent, range, p.xf, kBoneCount);
    if (e) return e;
    memcpy(buf, &p, sizeof p);
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__DecompressSkeletalBoneData(void *, const void *buf, uint32_t size, vr::EVRSkeletalTransformSpace space,
                                                       vr::VRBoneTransform_t *out, uint32_t count) {
    if (!buf || size < sizeof(Packed)) return vr::VRInputError_InvalidParam;
    if (!out || count < kBoneCount) return vr::VRInputError_BufferTooSmall;
    Packed p;
    memcpy(&p, buf, sizeof p);
    if (p.tag != 0x4b534c4b || p.count != kBoneCount) return vr::VRInputError_InvalidCompressedData;
    to_space(space, p.xf);
    memcpy(out, p.xf, sizeof p.xf);
    return vr::VRInputError_None;
}

// ---- haptics --------------------------------------------------------------
vr::EVRInputError IVRInput__TriggerHapticVibrationAction(void *, vr::VRActionHandle_t h, float start, float duration,
                                                         float frequency, float amplitude, vr::VRInputValueHandle_t restrict_to) {
    std::vector<int> hands;
    {
        std::lock_guard<std::mutex> l(g_mu);
        Action *a = action_of(h);
        if (!a) return vr::VRInputError_InvalidHandle;
        if (a->type != A_Vibration && a->type != A_Unknown) return vr::VRInputError_WrongType;
        for (auto &b : a->bindings) {
            int hand = haptic_hand(b);
            if (restrict_to == kLeft && hand != 0) continue;
            if (restrict_to == kRight && hand != 1) continue;
            if (std::find(hands.begin(), hands.end(), hand) == hands.end()) hands.push_back(hand);
        }
    }
    if (start > 0.001f) {
        static bool said = false;
        if (!said) { said = true; logf("haptics: delayed starts (%.3fs) are played immediately", start); }
    }
    for (int hand : hands) klvr_plat_haptic(hand, amplitude, frequency, duration);
    return vr::VRInputError_None;
}

// ---- origins and UI -------------------------------------------------------
vr::EVRInputError IVRInput__GetActionOrigins(void *, vr::VRActionSetHandle_t, vr::VRActionHandle_t h,
                                             vr::VRInputValueHandle_t *out, uint32_t count) {
    std::lock_guard<std::mutex> l(g_mu);
    Action *a = action_of(h);
    if (!a) return vr::VRInputError_InvalidHandle;
    if (out) memset(out, 0, sizeof *out * count);
    uint32_t n = 0;
    for (int hand = 0; hand < 2; hand++)
        for (auto &b : a->bindings)
            if (physical_hand(b) == hand) { if (out && n < count) out[n] = hand ? kRight : kLeft; n++; break; }
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetOriginLocalizedName(void *, vr::VRInputValueHandle_t origin, char *buf, uint32_t size, int32_t) {
    const char *n = origin == kLeft ? "Left Hand" : origin == kRight ? "Right Hand" : origin == kHead ? "Headset" : "";
    return put_string(n, buf, size) > size ? vr::VRInputError_BufferTooSmall : vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetOriginTrackedDeviceInfo(void *, vr::VRInputValueHandle_t origin, vr::InputOriginInfo_t *out,
                                                       uint32_t size) {
    if (!out || size < sizeof *out) return vr::VRInputError_InvalidParam;
    memset(out, 0, sizeof *out);
    out->devicePath = origin;
    out->trackedDeviceIndex = origin == kLeft ? kLeftHand : origin == kRight ? kRightHand : origin == kHead ? kHmd
                                                                                                        : vr::k_unTrackedDeviceIndexInvalid;
    return vr::VRInputError_None;
}

vr::EVRInputError IVRInput__GetActionBindingInfo(void *, vr::VRActionHandle_t, vr::InputBindingInfo_t *, uint32_t, uint32_t,
                                                 uint32_t *returned) {
    if (returned) *returned = 0;
    return vr::VRInputError_None;
}
vr::EVRInputError IVRInput__ShowActionOrigins(void *, vr::VRActionSetHandle_t, vr::VRActionHandle_t) { return vr::VRInputError_None; }
vr::EVRInputError IVRInput__ShowBindingsForActionSet(void *, vr::VRActiveActionSet_t *, uint32_t, uint32_t, vr::VRInputValueHandle_t) {
    return vr::VRInputError_None;
}
vr::EVRInputError IVRInput__OpenBindingUI(void *, const char *, vr::VRActionSetHandle_t, vr::VRInputValueHandle_t, bool) {
    return vr::VRInputError_None;
}
vr::EVRInputError IVRInput__GetBindingVariant(void *, vr::VRInputValueHandle_t, char *buf, uint32_t size) {
    put_string("", buf, size);
    return vr::VRInputError_None;
}
vr::EVRInputError IVRInput__GetComponentStateForBinding(void *, const char *, const char *, const vr::InputBindingInfo_t *,
                                                        uint32_t, uint32_t, vr::RenderModel_ComponentState_t *) {
    return vr::VRInputError_NoData;
}
bool IVRInput__IsUsingLegacyInput(void *) { return false; }

}} // namespace klvr::impl
