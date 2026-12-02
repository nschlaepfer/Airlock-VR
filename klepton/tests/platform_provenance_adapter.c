// Test-only deterministic seams around the actual production platform file.
#define clock_gettime platform_fixture_clock
#ifdef PLATFORM_PROVENANCE_BASELINE
#define kl_ovrp_controller_input_with_fire_history platform_fixture_legacy_read
#else
#define kl_ovrp_controller_input_snapshot platform_fixture_packet_read
#endif
#ifndef PLATFORM_PROVENANCE_SOURCE
#define PLATFORM_PROVENANCE_SOURCE "../runtime/openvr/platform/klvr_platform_klepton.c"
#endif
#include PLATFORM_PROVENANCE_SOURCE
void platform_fixture_fake_tick(void) { fake_input_tick(); }
void platform_fixture_set_grace(int hand,double time) { g_hand_seen[hand]=time; }
