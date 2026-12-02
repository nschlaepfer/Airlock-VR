// A scriptable platform for the Linux test harness: no headset, no GPU.
//
// Tests write `klvr_null` directly (head, hands, controller state, display)
// and read back what the shim sent (haptics, stages). Vulkan entry points come
// from `klvr_null.vk_proc`, so a test can supply fakes and inspect the copy
// the shim records.
//
// Airlock: the outputs the shim writes from several of the game's threads at
// once (the frame clock, head reads, haptics, stages, the log) are written
// atomically or under a lock, so tests/test_threads.cpp can run the shim from a
// polling, a submitting and a haptics thread under ThreadSanitizer and find
// only the shim's own races, not this harness's.
#include "klvr_platform_null.h"
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <time.h>

klvr_null_state klvr_null = {
    .display = {
        .eye_w = 1920, .eye_h = 1824, .refresh_hz = 90.0f,
        .tan = { { 1.0f, 0.9f, 1.1f, 1.2f }, { 0.9f, 1.0f, 1.1f, 1.2f } },
        .eye_in_head = { { { -0.032f, 0, 0 }, { 0, 0, 0, 1 } }, { { 0.032f, 0, 0 }, { 0, 0, 0, 1 } } },
    },
    .head = { .valid = 1, .pose = { { 0, 1.6f, 0 }, { 0, 0, 0, 1 } } },
    .stage_count = 3,
};

void klvr_plat_display(klvr_display *out) { *out = klvr_null.display; }

double klvr_plat_now(void) {
    if (klvr_null.fixed_now) return klvr_null.fixed_now;
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

double klvr_plat_wait_frame(void) {
    __atomic_fetch_add(&klvr_null.frames_waited, 1, __ATOMIC_RELAXED);
    return klvr_plat_now() + 0.02;
}

void klvr_plat_head(double t, klvr_tracked *out) {
    __atomic_store(&klvr_null.last_head_time, &t, __ATOMIC_RELAXED);
    *out = klvr_null.head;
}

void klvr_plat_hand(int hand, double t, klvr_tracked *out) {
    (void)t;
    *out = klvr_null.hand[hand & 1];
}

void klvr_plat_controller(int hand, klvr_controller *out) {
    *out = klvr_null.ctl[hand & 1];
    out->input_provenance.source_kind=KLVR_INPUT_SOURCE_NULL_UNATTRIBUTED;
    out->input_provenance.sample_flags=0;
    out->input_provenance.attribution_flags=0;
}
int klvr_plat_optical_context(int hand,uint64_t *interruption) {
    if(interruption)*interruption=0;
    if(hand<0 || hand>1)return 0;
    const klvr_controller *c=&klvr_null.ctl[hand];
    if(interruption)*interruption=c->optical_interruption;
    return c->optical_source && c->connected && klvr_null.hand[hand].valid;
}

int klvr_plat_hand_skeleton(int hand, double t, klvr_hand_skeleton *out) {
    (void)t;
    *out = klvr_null.skeleton[hand & 1];
    return klvr_null.skeleton_state[hand & 1];
}

void klvr_plat_haptic(int hand, float amplitude, float frequency, float seconds) {
    __atomic_store(&klvr_null.haptic_amp[hand & 1], &amplitude, __ATOMIC_RELAXED);
    __atomic_store(&klvr_null.haptic_freq[hand & 1], &frequency, __ATOMIC_RELAXED);
    __atomic_store(&klvr_null.haptic_secs[hand & 1], &seconds, __ATOMIC_RELAXED);
    __atomic_fetch_add(&klvr_null.haptic_count[hand & 1], 1, __ATOMIC_RELEASE);
}

int klvr_plat_presents(void) { return !klvr_null.no_display; }
float klvr_plat_gpu_ms(uint32_t frames_ago, float *compositor) { (void)frames_ago; if (compositor) *compositor = 0; return 0; }
void klvr_plat_frame_closed(void) {}
float klvr_plat_gpu_report_scale(void) { return 1.0f; }
int klvr_plat_mem_free_mb(void) { const char *e = getenv("KLVR_RAISE_MEM_TEST_MB"); return e && *e ? atoi(e) : -1; }
void klvr_plat_async_frames(void) { klvr_null.async_frames = 1; }
int klvr_plat_stage_count(void) { return klvr_null.stage_count; }

int klvr_plat_begin_stage(void) {
    int s = klvr_null.next_stage;
    klvr_null.next_stage = (klvr_null.next_stage + 1) % klvr_null.stage_count;
    return s;
}

uint64_t klvr_plat_eye_image(int stage, int eye, uint32_t w, uint32_t h, int srgb) {
    klvr_null.eye_w[eye & 1] = w;
    klvr_null.eye_h[eye & 1] = h;
    klvr_null.eye_srgb = srgb;
    return klvr_null.vk_proc ? 0x1000u + (uint64_t)stage * 2 + (uint64_t)eye : 0;
}

uint64_t klvr_plat_eye_depth_image(int stage, int eye, uint32_t w, uint32_t h) { (void)stage; (void)eye; (void)w; (void)h; return 0; }
uint64_t klvr_plat_eye_depth_half(int eye, uint32_t w, uint32_t h) { (void)eye; (void)w; (void)h; return 0; }
uint64_t klvr_plat_eye_depth_staging(int stage, int eye, uint64_t bytes, void **mapped) {
    (void)stage; (void)eye; (void)bytes; if (mapped) *mapped = NULL; return 0;
}
void klvr_plat_eye_depth_map(int stage, int eye, float m22, float m23, uint32_t w, uint32_t h, uint32_t pitch) {
    (void)stage; (void)eye; (void)m22; (void)m23; (void)w; (void)h; (void)pitch;
}

void klvr_plat_end_stage(int stage, const klvr_pose *head, const float tan[2][4]) {
    memcpy(klvr_null.last_tan, tan, sizeof klvr_null.last_tan);
    __atomic_fetch_add(&klvr_null.stages_ended, 1, __ATOMIC_RELEASE);
    klvr_null.last_stage = stage;
    if (head) klvr_null.last_render_head = *head;
}

void *klvr_plat_vk_proc(const char *name) { return klvr_null.vk_proc ? klvr_null.vk_proc(name) : NULL; }

static pthread_mutex_t g_log_mu = PTHREAD_MUTEX_INITIALIZER;
void klvr_plat_log(const char *line) {
    pthread_mutex_lock(&g_log_mu);
    if (!klvr_null.quiet) fprintf(stderr, "%s\n", line);
    snprintf(klvr_null.last_log, sizeof klvr_null.last_log, "%s", line);
    pthread_mutex_unlock(&g_log_mu);
}

void klvr_plat_gpu_gate_wait(void) {}

// Airlock: a scripted text entry. It comes up when `text_available` says so
// and answers each poll with `text_state`, done ones with `text_reply`.
int klvr_plat_text_begin(const klvr_text_request *r) {
    klvr_null.text_begun++;
    klvr_null.text_request = *r;
    snprintf(klvr_null.text_description, sizeof klvr_null.text_description, "%s", r->description);
    snprintf(klvr_null.text_existing, sizeof klvr_null.text_existing, "%s", r->existing);
    klvr_null.text_request.description = klvr_null.text_description;
    klvr_null.text_request.existing = klvr_null.text_existing;
    return klvr_null.text_available;
}
int klvr_plat_text_poll(char *out, uint32_t size) {
    __atomic_fetch_add(&klvr_null.text_polls, 1, __ATOMIC_RELAXED);
    int s = __atomic_load_n(&klvr_null.text_state, __ATOMIC_ACQUIRE);
    if (s > 0 && out && size) snprintf(out, size, "%s", klvr_null.text_reply);
    return s;
}
void klvr_plat_text_end(void) { klvr_null.text_ended++; }
int klvr_plat_app_focus(void) { return __atomic_load_n(&klvr_null.app_focus, __ATOMIC_ACQUIRE); }
void klvr_plat_quit_acknowledged(void) { __atomic_fetch_add(&klvr_null.quit_acked, 1, __ATOMIC_RELAXED); }
void klvr_plat_quit_prompting(void) { __atomic_fetch_add(&klvr_null.quit_prompted, 1, __ATOMIC_RELAXED); }
