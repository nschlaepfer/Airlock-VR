// The Windows build's platform hooks for its front door (klvr_vrclient_win32.cpp). See klvr_platform_win32.c.
#ifndef KLVR_PLATFORM_WIN32_H
#define KLVR_PLATFORM_WIN32_H

#ifdef __cplusplus
extern "C" {
#endif

// DllMain, DLL_PROCESS_ATTACH: say where this DLL was loaded from and into what. openvr_api loads and unloads it
// more than once (VR_IsHmdPresent does, before VR_Init), so this can come several times in one run.
void klvr_win_loaded(void *module);
// DllMain, DLL_PROCESS_DETACH by FreeLibrary (not at process exit): closes the log file.
void klvr_win_unloading(void);
// How many times the DLL has been loaded into this process (klvr_win_loaded counts it), this time included.
long klvr_win_load_count(void);
// IVRClientCore::Init refused for an application this runtime does not serve (Steam's own client): logs why.
void klvr_win_refused(int application_type, const char *startup_info, const char *why);
// IVRClientCore::Init: the game started OpenVR. Starts the status line (every 5 s until Cleanup).
void klvr_win_started(int application_type, const char *startup_info);
// IVRClientCore::Cleanup: the game shut OpenVR down, and openvr_api is about to unload this DLL. Stops the status
// line (its thread must not outlive the DLL).
void klvr_win_stopped(void);

#ifdef __cplusplus
}
#endif
#endif
