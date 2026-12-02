#include "../runtime/openvr/src/klvr_fire_trace.h"
void fire_native_test_reset(void);
unsigned fire_native_test_calls(void);
unsigned fire_native_test_kind(unsigned index);
unsigned fire_native_test_tagged(unsigned index);
void fire_native_test_packet(int hand,kl_ovrp_input_packet *out);
void fire_native_test_hook(void (*hook)(void));
void fire_native_test_corrupt_next_tag(void);
void fire_native_test_event(unsigned kind,klvr_fire_trace_event *out);
