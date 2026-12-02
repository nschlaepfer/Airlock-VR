// The smaller interfaces: chaperone, settings, render models, applications.
//
// Only the calls whose default (zero) answer would mislead a game are here;
// everything else falls through to the generated stubs, which log by name.
#include "klvr_internal.h"
#include "klvr_room_area.h"
#include <cmath>
#include <cstdlib>
#include <string>

namespace {
std::mutex room_mu;
int room_state=0; // unconfigured, unavailable, tracked
uint64_t room_interruption=0;
bool optical_tracking_managed=false,optical_tracking_ready=false;
bool optical_proximity_blocked=false;
uint64_t optical_tracking_context=0;
float room_side=0;
vr::HmdQuad_t room_rect{};
}

extern "C" int klvr_room_area_update(int configured,const float *m,float side) {
    std::lock_guard<std::mutex> lock(room_mu);
    const int previous=room_state;
    auto unavailable=[&]{if(previous!=1) ++room_interruption;return 0;};
    room_state=configured?1:0;room_side=0;room_rect={};
    if(!configured) return 0;
    if(!m) return unavailable();
    if(!std::isfinite(side) || side<0.5f || side>5) return unavailable();
    for(int i=0;i<16;i++) if(!std::isfinite(m[i]) || std::fabs(m[i])>10000) return unavailable();
    if(std::fabs(m[3])+std::fabs(m[7])+std::fabs(m[11])>.001f || std::fabs(m[15]-1)>.001f || m[5]<.98f) return unavailable();
    auto dot=[&](int a,int b){return m[a]*m[b]+m[a+1]*m[b+1]+m[a+2]*m[b+2];};
    for(int a:{0,4,8}) if(std::fabs(dot(a,a)-1)>.01f) return unavailable();
    if(std::fabs(dot(0,4))+std::fabs(dot(0,8))+std::fabs(dot(4,8))>.015f) return unavailable();
    const float det=(m[1]*m[6]-m[2]*m[5])*m[8]+(m[2]*m[4]-m[0]*m[6])*m[9]+(m[0]*m[5]-m[1]*m[4])*m[10];
    if(det<.99f) return unavailable();
    const float h=side/2, corners[4][2]={{-h,-h},{h,-h},{h,h},{-h,h}};
    for(int i=0;i<4;i++) for(int k=0;k<3;k++) room_rect.vCorners[i].v[k]=m[12+k]+m[k]*corners[i][0]+m[8+k]*corners[i][1];
    room_side=side;room_state=2;return 1;
}

extern "C" void klvr_optical_tracking_update(int ready,uint64_t context) {
    std::lock_guard<std::mutex> lock(room_mu);
    if(!optical_tracking_managed || context!=optical_tracking_context || (optical_tracking_ready && !ready))
        ++room_interruption;
    optical_tracking_managed=true;optical_tracking_ready=ready!=0;optical_tracking_context=context;
}

extern "C" int klvr_room_input_state(uint64_t *interruption) {
    std::lock_guard<std::mutex> lock(room_mu);
    if(interruption) *interruption=room_interruption;
    return (optical_tracking_managed && !optical_tracking_ready) || optical_proximity_blocked ? 1:room_state;
}

extern "C" void klvr_optical_proximity_update(int blocked) {
    std::lock_guard<std::mutex> lock(room_mu);
    if(blocked && !optical_proximity_blocked) ++room_interruption;
    optical_proximity_blocked=blocked!=0;
}

using namespace klvr;
namespace klvr { namespace impl {

// ---- IVRChaperone ---------------------------------------------------------
// A 2 m x 2 m play area centred on the floor origin. visionOS draws its own
// boundary, so the game's is never shown.
static float play_half() { return env_float("KLVR_PLAY_AREA_M", 2.0f) / 2; }

vr::ChaperoneCalibrationState IVRChaperone__GetCalibrationState(void *) {
    std::lock_guard<std::mutex> lock(room_mu);
    return room_state==1?vr::ChaperoneCalibrationState_Error_PlayAreaInvalid:vr::ChaperoneCalibrationState_OK;
}
bool IVRChaperone__GetPlayAreaSize(void *, float *x, float *z) {
    std::lock_guard<std::mutex> lock(room_mu);
    if(room_state) { if(x)*x=room_side;if(z)*z=room_side;return room_state==2; }
    if (x) *x = play_half() * 2;
    if (z) *z = play_half() * 2;
    return true;
}
bool IVRChaperone__GetPlayAreaRect(void *, vr::HmdQuad_t *q) {
    if (!q) return false;
    std::lock_guard<std::mutex> lock(room_mu);
    if(room_state) { *q=room_rect;return room_state==2; }
    float h = play_half();
    const float c[4][2] = { { -h, -h }, { h, -h }, { h, h }, { -h, h } };
    for (int i = 0; i < 4; i++) q->vCorners[i] = { { c[i][0], 0, c[i][1] } };
    return true;
}
void IVRChaperone__ReloadInfo(void *) {}
void IVRChaperone__SetSceneColor(void *, vr::HmdColor_t) {}
void IVRChaperone__GetBoundsColor(void *, vr::HmdColor_t *colors, int n, float, vr::HmdColor_t *camera) {
    for (int i = 0; colors && i < n; i++) colors[i] = { 0, 0, 0, 0 };
    if (camera) *camera = { 0, 0, 0, 0 };
}
bool IVRChaperone__AreBoundsVisible(void *) { return false; }
void IVRChaperone__ForceBoundsVisible(void *, bool) {}
void IVRChaperone__ResetZeroPose(void *, vr::ETrackingUniverseOrigin u) {
    if (u == vr::TrackingUniverseSeated) reset_seated_zero();
}

// ---- IVRSettings ----------------------------------------------------------
// No SteamVR settings store. Every read says "unset" so the game uses its own
// default, which is what it does on a fresh SteamVR install.
bool IVRSettings__GetBool(void *, const char *, const char *, vr::EVRSettingsError *e) {
    if (e) *e = vr::VRSettingsError_UnsetSettingHasNoDefault;
    return false;
}
int32_t IVRSettings__GetInt32(void *, const char *, const char *, vr::EVRSettingsError *e) {
    if (e) *e = vr::VRSettingsError_UnsetSettingHasNoDefault;
    return 0;
}
float IVRSettings__GetFloat(void *, const char *, const char *, vr::EVRSettingsError *e) {
    if (e) *e = vr::VRSettingsError_UnsetSettingHasNoDefault;
    return 0;
}
void IVRSettings__GetString(void *, const char *, const char *, char *buf, uint32_t size, vr::EVRSettingsError *e) {
    put_string("", buf, size);
    if (e) *e = vr::VRSettingsError_UnsetSettingHasNoDefault;
}
void IVRSettings__SetBool(void *, const char *, const char *, bool, vr::EVRSettingsError *e) { if (e) *e = vr::VRSettingsError_None; }
void IVRSettings__SetInt32(void *, const char *, const char *, int32_t, vr::EVRSettingsError *e) { if (e) *e = vr::VRSettingsError_None; }
void IVRSettings__SetFloat(void *, const char *, const char *, float, vr::EVRSettingsError *e) { if (e) *e = vr::VRSettingsError_None; }
void IVRSettings__SetString(void *, const char *, const char *, const char *, vr::EVRSettingsError *e) { if (e) *e = vr::VRSettingsError_None; }
void IVRSettings__RemoveSection(void *, const char *, vr::EVRSettingsError *e) { if (e) *e = vr::VRSettingsError_None; }
void IVRSettings__RemoveKeyInSection(void *, const char *, const char *, vr::EVRSettingsError *e) { if (e) *e = vr::VRSettingsError_None; }
bool IVRSettings__Sync(void *, bool, vr::EVRSettingsError *e) { if (e) *e = vr::VRSettingsError_None; return true; }
const char *IVRSettings__GetSettingsErrorNameFromEnum(void *, vr::EVRSettingsError) { return "VRSettingsError"; }

// ---- IVRRenderModels ------------------------------------------------------
// No SteamVR render models on this device. Alyx draws its own hands; a
// controller model request answers "not found" rather than "loading" so no
// one waits on it.
vr::EVRRenderModelError IVRRenderModels__LoadRenderModel_Async(void *, const char *name, vr::RenderModel_t **out) {
    static bool said = false;
    if (!said) { said = true; logf("IVRRenderModels: no render models served (first asked for %s)", name ? name : "?"); }
    if (out) *out = nullptr;
    return vr::VRRenderModelError_InvalidModel;
}
vr::EVRRenderModelError IVRRenderModels__LoadTexture_Async(void *, vr::TextureID_t, vr::RenderModel_TextureMap_t **out) {
    if (out) *out = nullptr;
    return vr::VRRenderModelError_InvalidTexture;
}
void IVRRenderModels__FreeRenderModel(void *, vr::RenderModel_t *) {}
void IVRRenderModels__FreeTexture(void *, vr::RenderModel_TextureMap_t *) {}
uint32_t IVRRenderModels__GetRenderModelCount(void *) { return 0; }
uint32_t IVRRenderModels__GetRenderModelName(void *, uint32_t, char *buf, uint32_t size) { put_string("", buf, size); return 0; }
uint32_t IVRRenderModels__GetComponentCount(void *, const char *) { return 0; }
uint32_t IVRRenderModels__GetComponentName(void *, const char *, uint32_t, char *buf, uint32_t size) { put_string("", buf, size); return 0; }
uint64_t IVRRenderModels__GetComponentButtonMask(void *, const char *, const char *) { return 0; }
uint32_t IVRRenderModels__GetComponentRenderModelName(void *, const char *, const char *, char *buf, uint32_t size) {
    put_string("", buf, size);
    return 0;
}
bool IVRRenderModels__GetComponentStateForDevicePath(void *, const char *, const char *, vr::VRInputValueHandle_t,
                                                     const vr::RenderModel_ControllerMode_State_t *, vr::RenderModel_ComponentState_t *) {
    return false;
}
bool IVRRenderModels__GetComponentState(void *, const char *, const char *, const vr::VRControllerState_t *,
                                        const vr::RenderModel_ControllerMode_State_t *, vr::RenderModel_ComponentState_t *) {
    return false;
}
bool IVRRenderModels__RenderModelHasComponent(void *, const char *, const char *) { return false; }
uint32_t IVRRenderModels__GetRenderModelThumbnailURL(void *, const char *, char *buf, uint32_t size, vr::EVRRenderModelError *e) {
    if (e) *e = vr::VRRenderModelError_InvalidModel;
    return put_string("", buf, size);
}
uint32_t IVRRenderModels__GetRenderModelOriginalPath(void *, const char *, char *buf, uint32_t size, vr::EVRRenderModelError *e) {
    if (e) *e = vr::VRRenderModelError_InvalidModel;
    return put_string("", buf, size);
}
const char *IVRRenderModels__GetRenderModelErrorNameFromEnum(void *, vr::EVRRenderModelError) { return "VRRenderModelError"; }

// ---- IVRApplications ------------------------------------------------------
vr::EVRApplicationError IVRApplications__IdentifyApplication(void *, uint32_t, const char *) { return vr::VRApplicationError_None; }
// Airlock: KLVR_APP_KEY names the running game (Fallout 4 VR shim pack, item 6:
// "steam.app.611660"); unset, it is Half-Life: Alyx's, as before. A key is at
// most k_unMaxApplicationKeyLength bytes with its NUL.
static std::string app_key() {
    const char *v = getenv("KLVR_APP_KEY");
    if (!v || !*v) return "steam.app.546560";   // Half-Life: Alyx
    std::string k = v;
    if (k.size() >= vr::k_unMaxApplicationKeyLength) k.resize(vr::k_unMaxApplicationKeyLength - 1);
    logf("application key: %s (KLVR_APP_KEY)", k.c_str());
    return k;
}
vr::EVRApplicationError IVRApplications__GetApplicationKeyByProcessId(void *, uint32_t, char *buf, uint32_t size) {
    static const std::string key = app_key();
    put_string(key.c_str(), buf, size);
    return vr::VRApplicationError_None;
}
bool IVRApplications__IsApplicationInstalled(void *, const char *) { return true; }
vr::EVRApplicationError IVRApplications__AddApplicationManifest(void *, const char *, bool) { return vr::VRApplicationError_None; }
vr::EVRSceneApplicationState IVRApplications__GetSceneApplicationState(void *) { return vr::EVRSceneApplicationState_Running; }

}} // namespace klvr::impl
