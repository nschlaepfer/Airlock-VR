// Airlock: the shim from several of the game's threads at once (the Fallout 4 VR shim pack, item 5;
// docs/FALLOUT4VR.md, step 10). Alyx used legacy input and Submit from its own threads only; Fallout 4 VR polls
// controller state on its own OpenVR thread, submits from the game thread during play and from a loading-screen
// thread during loads, and fires haptics from the game. Three roles run at once, from a cold start, so first-use
// initialisation races as well:
//   poll     GetControllerState and GetControllerStateWithPose for both hands, PollNextEvent(WithPose) and
//            PollNextOverlayEvent (which pump the keyboard: the platform's text entry polled, the answer turned into
//            events), focus, IsDashboardVisible, the HMD's identity and display rate, the app key
//   submit   WaitGetPoses and both eyes' Submit (the game thread), and a second submitter with no WaitGetPoses
//            (the loading screen), through the Vulkan copy path
//   haptics  TriggerHapticPulse on both hands, reading controller state between pulses as a game does
// `make test` runs it plain and, where the compiler has it, again under ThreadSanitizer (-fsanitize=thread), where
// any data race fails the run. Plain, it still checks what the packet counter's race used to break: every packet
// number handed out is unique. Modes: "alyx" (no knob) and "fo4vr" (every pack knob on, KLVR_KEYBOARD=1 with the null
// platform's text entry, the main thread flipping the platform's focus and its text entry's state and opening,
// reading and hiding scene and overlay keyboards while the others run).
#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>
#include <vector>
#include "openvr.h"
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
#include "klvr_platform_null.h"

extern char **environ;
static int g_fail = 0, g_pass = 0;
#define CHECK(c) do { if (c) g_pass++; else { g_fail++; fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); } } while (0)

// A thread-safe stand-in for the game's Vulkan device: it only counts.
static std::atomic<int> g_blits{0}, g_queue_submits{0};
static VKAPI_ATTR VkResult VKAPI_CALL fake_CreateCommandPool(VkDevice, const VkCommandPoolCreateInfo *, const VkAllocationCallbacks *,
                                                             VkCommandPool *p) { *p = (VkCommandPool)0x10; return VK_SUCCESS; }
static char g_cb[8][8];
static std::atomic<int> g_cb_next{0};
static VKAPI_ATTR VkResult VKAPI_CALL fake_AllocateCommandBuffers(VkDevice, const VkCommandBufferAllocateInfo *, VkCommandBuffer *c) {
    *c = (VkCommandBuffer)(void *)g_cb[g_cb_next++ & 7];
    return VK_SUCCESS;
}
static VKAPI_ATTR VkResult VKAPI_CALL fake_Begin(VkCommandBuffer, const VkCommandBufferBeginInfo *) { return VK_SUCCESS; }
static VKAPI_ATTR VkResult VKAPI_CALL fake_End(VkCommandBuffer) { return VK_SUCCESS; }
static VKAPI_ATTR void VKAPI_CALL fake_Barrier(VkCommandBuffer, VkPipelineStageFlags, VkPipelineStageFlags, VkDependencyFlags, uint32_t,
                                               const VkMemoryBarrier *, uint32_t, const VkBufferMemoryBarrier *, uint32_t,
                                               const VkImageMemoryBarrier *) {}
static VKAPI_ATTR void VKAPI_CALL fake_Blit(VkCommandBuffer, VkImage, VkImageLayout, VkImage, VkImageLayout, uint32_t, const VkImageBlit *,
                                            VkFilter) { g_blits++; }
static VKAPI_ATTR VkResult VKAPI_CALL fake_Submit(VkQueue, uint32_t, const VkSubmitInfo *, VkFence) { g_queue_submits++; return VK_SUCCESS; }
static std::atomic<uint64_t> g_fence_next{0x100};
static VKAPI_ATTR VkResult VKAPI_CALL fake_CreateFence(VkDevice, const VkFenceCreateInfo *, const VkAllocationCallbacks *, VkFence *f) {
    *f = (VkFence)(uintptr_t)g_fence_next++;
    return VK_SUCCESS;
}
static VKAPI_ATTR VkResult VKAPI_CALL fake_Wait(VkDevice, uint32_t, const VkFence *, VkBool32, uint64_t) { return VK_SUCCESS; }
static VKAPI_ATTR VkResult VKAPI_CALL fake_ResetFences(VkDevice, uint32_t, const VkFence *) { return VK_SUCCESS; }
static VKAPI_ATTR VkResult VKAPI_CALL fake_ResetCB(VkCommandBuffer, VkCommandBufferResetFlags) { return VK_SUCCESS; }
static void *fake_vk_proc(const char *n) {
    std::string s = n;
    if (s == "vkCreateCommandPool") return (void *)fake_CreateCommandPool;
    if (s == "vkAllocateCommandBuffers") return (void *)fake_AllocateCommandBuffers;
    if (s == "vkBeginCommandBuffer") return (void *)fake_Begin;
    if (s == "vkEndCommandBuffer") return (void *)fake_End;
    if (s == "vkCmdPipelineBarrier") return (void *)fake_Barrier;
    if (s == "vkCmdBlitImage") return (void *)fake_Blit;
    if (s == "vkQueueSubmit") return (void *)fake_Submit;
    if (s == "vkCreateFence") return (void *)fake_CreateFence;
    if (s == "vkWaitForFences") return (void *)fake_Wait;
    if (s == "vkResetFences") return (void *)fake_ResetFences;
    if (s == "vkResetCommandBuffer") return (void *)fake_ResetCB;
    return nullptr;
}

template <class T> static T *iface(const char *version) {
    vr::EVRInitError e = vr::VRInitError_Unknown;
    void *p = vr::VR_GetGenericInterface(version, &e);
    if (!p || e != vr::VRInitError_None) { fprintf(stderr, "no %s\n", version); exit(2); }
    return (T *)p;
}

int main(int argc, char **argv) {
    std::string mode = argc == 2 ? argv[1] : "";
    if (mode != "alyx" && mode != "fo4vr") { fprintf(stderr, "usage: test_threads alyx|fo4vr\n"); return 2; }
    std::vector<std::string> names;
    for (char **e = environ; *e; e++)
        if (!strncmp(*e, "KLVR_", 5)) names.push_back(std::string(*e, strcspn(*e, "=")));
    for (auto &n : names) unsetenv(n.c_str());
    bool fo4 = mode == "fo4vr";
    if (fo4) {   // every pack knob; set before any thread starts, never while they run
        setenv("KLVR_KEYBOARD", "1", 1);
        setenv("KLVR_HMD_IDENTITY", "oculus_rift", 1);
        setenv("KLVR_FOCUS_EVENTS", "1", 1);
        setenv("KLVR_REPORT_GAME_HZ_MIN", "10", 1);
        setenv("KLVR_APP_KEY", "steam.app.611660", 1);
        setenv("KLVR_HAPTIC_HOLD_MS", "70", 1);
    }
    klvr_null.quiet = 1;
    for (int h = 0; h < 2; h++) {
        klvr_null.ctl[h].connected = 1;
        klvr_null.ctl[h].trigger = 0.5f;
        klvr_null.ctl[h].buttons = KLVR_BTN_FACE_LOWER;
        klvr_null.hand[h].valid = 1;
        klvr_null.hand[h].pose = { { h ? 0.2f : -0.2f, 1.2f, -0.3f }, { 0, 0, 0, 1 } };
    }
    klvr_null.vk_proc = fake_vk_proc;
    vr::EVRInitError e;
    vr::VR_InitInternal2(&e, vr::VRApplication_Scene, nullptr);
    auto *sys = iface<vr::IVRSystem>(vr::IVRSystem_Version);
    auto *comp = iface<vr::IVRCompositor>(vr::IVRCompositor_Version);
    auto *ov = iface<vr::IVROverlay>(vr::IVROverlay_Version);
    auto *apps = iface<vr::IVRApplications>(vr::IVRApplications_Version);
    vr::VROverlayHandle_t kb_overlay = 0;   // an overlay with its own keyboard, made before the threads start
    if (fo4) {
        CHECK(ov->CreateOverlay("threads.keyboard", "Keyboard", &kb_overlay) == vr::VROverlayError_None);
        klvr_null.text_available = 1;
        snprintf(klvr_null.text_reply, sizeof klvr_null.text_reply, "%s", "Natalia \xCE\xA9");   // never written again
    }

    const int kPolls = 20000, kFrames = 4000, kPulses = 20000;
    std::atomic<int> ready{0};
    std::atomic<bool> go{false};
    auto start = [&] { ready++; while (!go.load()) std::this_thread::yield(); };
    std::vector<uint32_t> packets_poll, packets_haptics;
    unsigned events_seen = 0;

    std::thread poll([&] {
        start();
        vr::VRControllerState_t st;
        vr::TrackedDevicePose_t pose;
        vr::VREvent_t ev;
        char buf[64];
        for (int i = 0; i < kPolls; i++) {
            for (vr::TrackedDeviceIndex_t d = 1; d <= 2; d++) {
                if (sys->GetControllerState(d, &st, sizeof st)) packets_poll.push_back(st.unPacketNum);
                if (sys->GetControllerStateWithPose(vr::TrackingUniverseStanding, d, &st, sizeof st, &pose))
                    packets_poll.push_back(st.unPacketNum);
            }
            while (i & 1 ? sys->PollNextEvent(&ev, sizeof ev) : sys->PollNextEventWithPose(vr::TrackingUniverseStanding, &ev, sizeof ev, &pose))
                events_seen++;
            if (kb_overlay)
                while (ov->PollNextOverlayEvent(kb_overlay, &ev, sizeof ev)) events_seen++;
            if ((i & 15) == 0) {
                sys->IsInputAvailable();
                sys->ShouldApplicationPause();
                ov->IsDashboardVisible();
                sys->GetStringTrackedDeviceProperty(0, vr::Prop_TrackingSystemName_String, buf, sizeof buf);
                sys->GetFloatTrackedDeviceProperty(0, vr::Prop_DisplayFrequency_Float);
                apps->GetApplicationKeyByProcessId(1, buf, sizeof buf);
            }
        }
    });

    vr::VRVulkanTextureData_t vk{};
    vk.m_nImage = 0x777;
    vk.m_pDevice = (VkDevice_T *)0x1;
    vk.m_pPhysicalDevice = (VkPhysicalDevice_T *)0x2;
    vk.m_pInstance = (VkInstance_T *)0x3;
    vk.m_pQueue = (VkQueue_T *)0x4;
    vk.m_nWidth = 4000;
    vk.m_nHeight = 2000;
    vk.m_nFormat = VK_FORMAT_R8G8B8A8_SRGB;
    vk.m_nSampleCount = 1;
    const vr::Texture_t tex = { &vk, vr::TextureType_Vulkan, vr::ColorSpace_Auto };
    const vr::VRTextureBounds_t left = { 0, 0, 0.5f, 1 }, right = { 0.5f, 0, 1, 1 };
    vr::VRVulkanTextureData_t splash = vk;   // the loading screen draws its own, smaller image
    splash.m_nImage = 0x888;
    splash.m_nWidth = 2048;
    splash.m_nHeight = 1024;
    const vr::Texture_t splash_tex = { &splash, vr::TextureType_Vulkan, vr::ColorSpace_Auto };
    std::atomic<int> submit_errors{0};
    std::thread game([&] {
        start();
        vr::TrackedDevicePose_t render[vr::k_unMaxTrackedDeviceCount], next[vr::k_unMaxTrackedDeviceCount];
        for (int f = 0; f < kFrames; f++) {
            comp->WaitGetPoses(render, vr::k_unMaxTrackedDeviceCount, next, vr::k_unMaxTrackedDeviceCount);
            if (comp->Submit(vr::Eye_Left, &tex, &left)) submit_errors++;
            if (comp->Submit(vr::Eye_Right, &tex, &right)) submit_errors++;
        }
    });
    std::thread loading([&] {   // nothing else first: a lock taken here would order it after the game thread
        start();
        vr::TrackedDevicePose_t last[3];
        for (int f = 0; f < kFrames; f++) {
            if (comp->Submit(vr::Eye_Left, &splash_tex, &left)) submit_errors++;
            if (comp->Submit(vr::Eye_Right, &splash_tex, &right)) submit_errors++;
            if (f & 1) comp->GetLastPoses(last, 3, nullptr, 0);
        }
    });

    std::thread haptics([&] {
        start();
        vr::VRControllerState_t st;
        for (int i = 0; i < kPulses; i++) {
            vr::TrackedDeviceIndex_t d = 1 + (i & 1);
            sys->TriggerHapticPulse(d, 0, (unsigned short)(1 + (i * 37) % 3999));
            if (sys->GetControllerState(d, &st, sizeof st)) packets_haptics.push_back(st.unPacketNum);
        }
    });

    while (ready.load() < 4) std::this_thread::yield();
    go = true;
    int keyboard_errors = 0;
    if (fo4) {   // the platform's focus and text entry flip, and the game opens, reads and hides keyboards, while the others run
        const vr::EGamepadTextInputMode m = vr::k_EGamepadTextInputModeNormal;
        const vr::EGamepadTextInputLineMode lm = vr::k_EGamepadTextInputLineModeSingleLine;
        for (int i = 0; i < 2000; i++) {
            int focus = i % 5 == 1 ? KLVR_APP_BACKGROUND : i % 5 == 3 ? KLVR_APP_QUIT : KLVR_APP_FOREGROUND;
            __atomic_store_n(&klvr_null.app_focus, focus, __ATOMIC_RELEASE);
            if (focus == KLVR_APP_QUIT) sys->AcknowledgeQuit_Exiting();
            __atomic_store_n(&klvr_null.text_state, i % 3 == 0 ? 0 : i % 3 == 1 ? 1 : -1, __ATOMIC_RELEASE);
            vr::EVROverlayError r = i & 1 ? ov->ShowKeyboardForOverlay(kb_overlay, m, lm, 0, "Name", 20, "Nate", i)
                                          : ov->ShowKeyboard(m, lm, vr::KeyboardFlag_Minimal, "Name", 0, "Nate", i);
            if (r != vr::VROverlayError_None && r != vr::VROverlayError_KeyboardAlreadyInUse) keyboard_errors++;
            char buf[32];
            ov->GetKeyboardText(buf, sizeof buf);
            if (i % 4 == 0) ov->HideKeyboard();
            ov->IsDashboardVisible();
        }
        __atomic_store_n(&klvr_null.app_focus, KLVR_APP_FOREGROUND, __ATOMIC_RELEASE);
        __atomic_store_n(&klvr_null.text_state, 1, __ATOMIC_RELEASE);   // whatever is still open finishes
    }
    poll.join();
    game.join();
    loading.join();
    haptics.join();

    // Every packet number was handed out once: an unguarded counter hands two threads the same one.
    std::vector<uint32_t> all = packets_poll;
    all.insert(all.end(), packets_haptics.begin(), packets_haptics.end());
    std::sort(all.begin(), all.end());
    CHECK(all.size() == (size_t)kPolls * 4 + kPulses);
    CHECK(std::adjacent_find(all.begin(), all.end()) == all.end());
    CHECK(klvr_null.haptic_count[0] + klvr_null.haptic_count[1] == (unsigned)kPulses);
    CHECK(klvr_null.frames_waited == (unsigned)kFrames);
    CHECK(submit_errors.load() == 0);
    CHECK(g_blits.load() == 4 * kFrames && g_queue_submits.load() == 4 * kFrames);
    CHECK(klvr_null.stages_ended > 0);
    if (fo4) {
        // After the last flip to the foreground the game is told so, and the keyboard is closed.
        vr::VREvent_t ev;
        while (sys->PollNextEvent(&ev, sizeof ev)) events_seen++;
        while (ov->PollNextOverlayEvent(kb_overlay, &ev, sizeof ev)) events_seen++;
        CHECK(keyboard_errors == 0 && klvr_null.text_begun > 0 && klvr_null.text_polls > 0);
        CHECK(sys->IsInputAvailable() && !sys->ShouldApplicationPause());
        CHECK(ov->ShowKeyboard(vr::k_EGamepadTextInputModeNormal, vr::k_EGamepadTextInputLineModeSingleLine, 0, "", 0, "", 1) ==
              vr::VROverlayError_None);
        CHECK(events_seen > 0);
    }
    printf("%d thread checks (%s) passed, %d failed: %d polls, %d frames from two submitters, %d pulses, %zu packets, %u "
           "events, %u stages. Null platform; no game, no headset.\n",
           g_pass, mode.c_str(), g_fail, kPolls, kFrames, kPulses, all.size(), events_seen, klvr_null.stages_ended);
    return g_fail ? 1 : 0;
}
