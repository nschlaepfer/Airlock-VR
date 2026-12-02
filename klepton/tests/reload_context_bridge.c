#include "reload_context_bridge.h"
// Inclusion permits seeding private state in this test translation unit only.
// No alternate queue, publisher, clock policy or reader is implemented here.
#include "../runtime/xr/kl_hand_gameplay.c"
void reload_context_fixture_reset(void) {
    pthread_mutex_lock(&lock);
    next_source=0; memset(&frame,0,sizeof frame); memset(&context,0,sizeof context);
    active=0; exhausted=0;
    pthread_mutex_unlock(&lock);
}
void reload_context_fixture_counters(uint64_t sequence, uint64_t generation,
                                     uint64_t next_source_value) {
    pthread_mutex_lock(&lock);
    context.sequence=sequence; context.generation=generation;
    next_source=next_source_value;
    pthread_mutex_unlock(&lock);
}
