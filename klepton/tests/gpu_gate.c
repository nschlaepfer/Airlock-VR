// Host checks for the GPU gate in runtime/gfx/kl_vulkan.c (between its "Airlock: the GPU gate" marks). Run from klepton/:
//   sed -n '/Airlock: the GPU gate (kl_vulkan.h)/,/Airlock: the GPU gate (end)/p' runtime/gfx/kl_vulkan.c > build/gate_impl.c
//   cc -O2 -Wall -pthread -include stdatomic.h -include pthread.h -include stdio.h tests/gpu_gate.c -o build/gpu_gate && build/gpu_gate
#include <stdatomic.h>
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>
#include "../build/gate_impl.c"

static int failures, checks;
#define CHECK(c) do { checks++; if (!(c)) { failures++; printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); } } while (0)

enum { THREADS = 8, PER = 200 };
static _Atomic int submitted;
static _Atomic int order_ok = 1;

// A guest thread: waits at the gate before each "submit", as every submit site does.
static void *guest(void *arg) {
    (void)arg;
    for (int i = 0; i < PER; i++) {
        kl_vulkan_gpu_gate_wait();
        if (kl_vulkan_gpu_gate_closed()) atomic_store(&order_ok, 0);   // got through while closed
        atomic_fetch_add(&submitted, 1);
        usleep(50);
    }
    return NULL;
}

int main(void) {
    // Open by default: a submit costs one atomic read.
    CHECK(!kl_vulkan_gpu_gate_closed());
    kl_vulkan_gpu_gate_wait();
    CHECK(1);

    pthread_t t[THREADS];
    for (int i = 0; i < THREADS; i++) pthread_create(&t[i], NULL, guest, NULL);
    usleep(2000);
    kl_vulkan_gpu_gate(1);                                  // the scene deactivates
    usleep(5000);                                           // in-flight submits finish their step
    int frozen_at = atomic_load(&submitted);
    usleep(50000);
    CHECK(atomic_load(&submitted) == frozen_at);            // nothing gets through while closed
    CHECK(atomic_load(&g_gate_waiting) > 0 && atomic_load(&g_gate_waiting) <= THREADS);
    kl_vulkan_gpu_gate(1);                                  // closing twice is harmless
    kl_vulkan_gpu_gate(0);                                  // a layer is running again
    for (int i = 0; i < THREADS; i++) pthread_join(t[i], NULL);
    CHECK(atomic_load(&submitted) == THREADS * PER);        // every submission went through, none lost
    CHECK(atomic_load(&order_ok));
    CHECK(atomic_load(&g_gate_waiting) == 0);

    // Many close/open cycles with threads running never strand a waiter.
    atomic_store(&submitted, 0);
    for (int i = 0; i < THREADS; i++) pthread_create(&t[i], NULL, guest, NULL);
    for (int k = 0; k < 40; k++) { kl_vulkan_gpu_gate(k & 1); usleep(700); }
    kl_vulkan_gpu_gate(0);
    for (int i = 0; i < THREADS; i++) pthread_join(t[i], NULL);
    CHECK(atomic_load(&submitted) == THREADS * PER);
    CHECK(!kl_vulkan_gpu_gate_closed());

    printf("%d gpu-gate checks passed, %d failed\n", checks - failures, failures);
    return failures != 0;
}
