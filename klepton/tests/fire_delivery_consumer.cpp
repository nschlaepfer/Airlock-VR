// Actual production pulse consumer. Action-set eligibility is supplied by the
// test; the OpenVR action test separately covers real context/loss arbitration.
#include "../runtime/openvr/src/klvr_optical_fire.h"
extern "C" void test_fire_read(double, int, uint64_t *, double *, int *);
static KlvrOpticalFireDelivery delivery[2];
extern "C" void test_fire_consumer_reset(void) { delivery[0] = {}; delivery[1] = {}; }
extern "C" int test_fire_tick(double time, int hand, int eligible) {
    uint64_t sequence; double age; int down;
    test_fire_read(time, hand, &sequence, &age, &down);
    return delivery[hand].update(sequence, age, down, eligible != 0, 100 + time);
}
