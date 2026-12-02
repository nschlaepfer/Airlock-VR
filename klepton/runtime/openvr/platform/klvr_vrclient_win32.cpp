// The front door of the Windows build: vrclient_x64.dll, the OpenVR runtime a Windows game's own openvr_api.dll loads.
//
// What openvr_api does with it (ValveSoftware/openvr, src/openvr_api_public.cpp and src/ivrclientcore.h, BSD-3; read
// at v1.0.10, the SDK whose interface versions Fallout 4 VR's openvr_api.dll names, and the same through v2.x):
//   - it takes the runtime folder from openvrpaths.vrpath's first "runtime" entry (or VR_OVERRIDE), checks that the
//     folder and its bin\ exist, and loads <runtime>\bin\vrclient_x64.dll (bin\, not bin\win64\: only Linux builds
//     add a platform folder; Wine's +loaddll showed the game loading SteamVR\bin\vrclient_x64.dll);
//   - it calls this DLL's one export, VRClientCoreFactory(const char *interface_name, int *return_code), for
//     "IVRClientCore_003", and drives everything through the object it gets:
//       VR_InitInternal2            -> Init(application_type, startup_info); any error and the DLL is unloaded again
//       VR_ShutdownInternal         -> Cleanup(), then FreeLibrary
//       VR_IsInterfaceVersionValid  -> IsInterfaceVersionValid(version) == VRInitError_None
//       VR_GetGenericInterface      -> GetGenericInterface(version, &error)
//       VR_IsHmdPresent             -> BIsHmdPresent(); before Init, openvr_api loads this DLL, asks, and unloads
//                                      it WITHOUT Cleanup, so nothing may start before Init
//       VR_GetVRInitErrorAsSymbol / AsEnglishDescription -> GetIDForVRInitError / GetEnglishStringForHmdError
// IVRClientCore_003's methods, in vtable order (pure virtual, no destructor): Init, Cleanup, IsInterfaceVersionValid,
// GetGenericInterface, BIsHmdPresent, GetEnglishStringForHmdError, GetIDForVRInitError. Each is served by the shim's
// own VR_* entry points (klvr_core.cpp), the ones Klepton's relinker hands Alyx in place of libopenvr_api.so.
//
// The calls arrive as MSVC makes a C++ virtual call on x64: `this` in RCX, then the arguments in order, which is what
// a plain function taking `void *self` first receives. Methods that return a struct differ (MSVC passes the result's
// address after `this`); the generated vtables route those through aggret_ thunks (tools/gen_vtables.py). None of the
// seven here returns one.
#include "../src/klvr_internal.h"
#include "klvr_platform_win32.h"
#include <windows.h>

namespace {

// Steam's own client starts OpenVR too, as VRApplication_SteamWatchdog ({"app_key": "steam.client",
// "is_system_process": true}), to watch a running SteamVR. Accepted, it took the null display for a headset and asked
// for IVRSteamPrivate_031 down to _001, hundreds of times a second (each "unknown version"). It is refused as SteamVR
// refuses a watchdog it has disabled, VRInitError_Init_WatchdogDisabledInSettings; openvr_api then unloads this DLL
// from Steam, and Steam goes on as with no runtime running. Games (Fallout 4 VR: VRApplication_Scene) are served.
vr::EVRInitError core_init(void *, vr::EVRApplicationType type, const char *startup_info) {
    if (type == vr::VRApplication_SteamWatchdog) {
        klvr_win_refused((int)type, startup_info, "VRInitError_Init_WatchdogDisabledInSettings: Steam's own client is "
                                                  "not served by this runtime");
        return vr::VRInitError_Init_WatchdogDisabledInSettings;
    }
    klvr_win_started((int)type, startup_info);
    vr::EVRInitError err = vr::VRInitError_None;
    vr::VR_InitInternal2(&err, type, startup_info);
    return err;
}

void core_cleanup(void *) {
    klvr_win_stopped();
    vr::VR_ShutdownInternal();
}

vr::EVRInitError core_is_interface_version_valid(void *, const char *version) {
    return vr::VR_IsInterfaceVersionValid(version) ? vr::VRInitError_None : vr::VRInitError_Init_InterfaceNotFound;
}

void *core_get_generic_interface(void *, const char *version, vr::EVRInitError *err) {
    return vr::VR_GetGenericInterface(version, err);
}

bool core_is_hmd_present(void *) { return true; }

const char *core_english(void *, vr::EVRInitError e) { return vr::VR_GetVRInitErrorAsEnglishDescription(e); }

const char *core_symbol(void *, vr::EVRInitError e) { return vr::VR_GetVRInitErrorAsSymbol(e); }

const void *const kClientCore003[] = {
    (const void *)&core_init,
    (const void *)&core_cleanup,
    (const void *)&core_is_interface_version_valid,
    (const void *)&core_get_generic_interface,
    (const void *)&core_is_hmd_present,
    (const void *)&core_english,
    (const void *)&core_symbol,
};
struct { const void *const *vtable; } g_client_core = { kClientCore003 };

} // namespace

// Exported by name through vrclient_x64.def, and the only export.
extern "C" void *VRClientCoreFactory(const char *interface_name, int *return_code);
extern "C" void *VRClientCoreFactory(const char *interface_name, int *return_code) {
    if (interface_name && strcmp(interface_name, "IVRClientCore_003") == 0) {
        if (return_code) *return_code = vr::VRInitError_None;
        return &g_client_core;
    }
    klvr::logf("VRClientCoreFactory(%s): not served (only IVRClientCore_003)", interface_name ? interface_name : "(null)");
    if (return_code) *return_code = vr::VRInitError_Init_InterfaceNotFound;
    return nullptr;
}

extern "C" BOOL WINAPI DllMain(HINSTANCE module, DWORD reason, LPVOID reserved);
extern "C" BOOL WINAPI DllMain(HINSTANCE module, DWORD reason, LPVOID reserved) {
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(module);
        klvr_win_loaded(module);
    }
    if (reason == DLL_PROCESS_DETACH && !reserved) klvr_win_unloading();   // FreeLibrary, not process exit
    return TRUE;
}
