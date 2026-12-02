// Runtime parser-buffer identity. This is not source/kit provenance or replay
// completeness. All hashing runs at manifest load completion, outside g_mu.
#pragma once
#include <stdint.h>
#define KLVR_FIRE_IDENTITY_SCHEMA 1u
#define KLVR_FIRE_IDENTITY_ROUTES 32u
#define KLVR_FIRE_IDENTITY_SET_NAME 256u
enum { KLVR_FIRE_IDENTITY_NONE=0, KLVR_FIRE_IDENTITY_PENDING=1,
       KLVR_FIRE_IDENTITY_READY=2, KLVR_FIRE_IDENTITY_INCOMPLETE=3,
       KLVR_FIRE_IDENTITY_EXHAUSTED=4 };
enum { KLVR_FIRE_IDENTITY_MANIFEST_HASH=1u, KLVR_FIRE_IDENTITY_BINDING_HASH=2u,
       KLVR_FIRE_IDENTITY_BINDING_NONE=4u, KLVR_FIRE_IDENTITY_ROUTES_HASH=8u,
       KLVR_FIRE_IDENTITY_ROUTES_TRUNCATED=16u, KLVR_FIRE_IDENTITY_SET_NAME_TRUNCATED=32u,
       KLVR_FIRE_IDENTITY_READ_ERROR=64u, KLVR_FIRE_IDENTITY_ROUTES_UNAVAILABLE=128u };
enum { KLVR_FIRE_IDENTITY_SELECTION_NONE=0, KLVR_FIRE_IDENTITY_SELECTION_OVERRIDE=1,
       KLVR_FIRE_IDENTITY_SELECTION_DEFAULT=2 };
typedef struct {
    uint32_t schema, bytes, status, flags, selection_kind, selection_ordinal;
    uint64_t generation, manifest_bytes, binding_bytes;
    uint8_t manifest_sha256[32], binding_sha256[32], static_fire_routes_sha256[32];
} klvr_fire_runtime_identity;

#ifdef __cplusplus
#include <stddef.h>
#include <string>
namespace klvr {
struct FireIdentityRoute {
    uint32_t logical_hand, component, sub, dpad_click, fixed_hand;
    uint32_t constant_bits, on_bits, off_bits;
};
// Static declarations only. Dynamic hand mapping/latches/cache remain in the
// evaluation/config snapshot. Fixed storage bounds diagnostic work under g_mu.
struct FireIdentityRoutes {
    uint32_t present=0, type=0, set_plus_one=0, supports_dominant=0, hands_only=0;
    uint32_t total=0, count=0, set_name_bytes=0, flags=0;
    char set_name[KLVR_FIRE_IDENTITY_SET_NAME]{};
    FireIdentityRoute routes[KLVR_FIRE_IDENTITY_ROUTES]{};
};
void fire_identity_hash(const void *data, size_t bytes, uint8_t out[32]);
void fire_identity_finish(klvr_fire_runtime_identity &identity,
                          const std::string &manifest, const std::string &binding,
                          const FireIdentityRoutes &routes);
}
#endif
#ifdef KLVR_FIRE_IDENTITY_TESTING
#ifdef __cplusplus
extern "C" {
#endif
// Test-only pauses run outside g_mu. Never present in a shipping build.
void klvr_fire_identity_test_before_hash(void (*hook)(uint64_t));
void klvr_fire_identity_test_before_snapshot_finish(void (*hook)(uint64_t));
void klvr_fire_identity_test_seed_generation(uint64_t generation);
#ifdef __cplusplus
}
#endif
#endif
