#define klvr_plat_controller fire_test_unused_controller
#define klvr_plat_now fire_test_unused_now
#include "../runtime/openvr/platform/klvr_platform_null.c"
#undef klvr_plat_controller
#undef klvr_plat_now
extern double fire_test_native_now(void);
extern void fire_test_actual_klvr_plat_controller(int,klvr_controller *);
double klvr_plat_now(void) {return fire_test_native_now();}
void klvr_plat_controller(int h,klvr_controller *out) {fire_test_actual_klvr_plat_controller(h,out);}
