#ifndef KL_HLA_AIM_H
#define KL_HLA_AIM_H
#include <stddef.h>
#include <stdint.h>
#include "../openvr/src/klvr_point_teleport.h"
/* Generic runtimes return NULL. The linked OpenVR platform supplies immutable
 * native operations; no unresolved optional imports or guest callback owns them. */
typedef struct {
    double (*now)(void);
    void (*set_route)(klvr_point_registration_reader);
    int (*copy_sample)(int,double,klvr_point_aim_sample *);
    int (*sample_current)(const klvr_point_aim_sample *,double);
    void (*cancel_sample)(const klvr_point_aim_sample *);
    int (*take_cancel)(void);
    void (*invalidate)(void);
} kl_hla_aim_input;
const kl_hla_aim_input *kl_hla_aim_get_input(void);
struct mach_header_64;
typedef struct {void *base;uintptr_t *binding;int qualified;} kl_hla_aim_plan;
/* Loader-owned before relocation, like the entry observer. 1 qualified,
 * 0 unrelated/disabled, -1 refused, -2 already-active server mapping.
 * Guest calls must be quiescent before detach/unload. */
int kl_hla_aim_prepare(const struct mach_header_64 *,void *,size_t,kl_hla_aim_plan *);
/* Read-only pre-relocation payload qualification for the diagnostic observer. */
int kl_hla_aim_profile_matches(const struct mach_header_64 *,void *,size_t);
/* 1 attached, 0 native point adapter absent, -1 changed/conflicting plan. */
int kl_hla_aim_attach(const kl_hla_aim_plan *);
void kl_hla_aim_detach(void *base);
typedef struct {uint64_t callbacks,overrides[2],rejected;uint32_t active_images;} kl_hla_aim_stats;
void kl_hla_aim_read(kl_hla_aim_stats *out);
/* Fresh observed game mode: 0 unknown, 1 Blink, 2 Shift, 3 Continuous Head,
 * 4 Continuous Hand. This never changes the user's movement preference. */
int kl_hla_aim_movement_mode(double now);
#ifdef KL_HLA_AIM_TESTING
void kl_hla_aim_test_transform(const float *world,const float *pose,float *out);
void kl_hla_aim_test_mode(void *instance,void *player,double now);
#endif
#endif
