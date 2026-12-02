#ifndef RELOAD_CONTEXT_TEST_BRIDGE_H
#define RELOAD_CONTEXT_TEST_BRIDGE_H
#include "../runtime/xr/kl_hand_gameplay.h"
// Test-only controls for unreachable counter boundaries. All accepted Swift
// snapshots still come from the unmodified production native read function.
void reload_context_fixture_reset(void);
void reload_context_fixture_counters(uint64_t sequence, uint64_t generation,
                                     uint64_t next_source_value);
#endif
