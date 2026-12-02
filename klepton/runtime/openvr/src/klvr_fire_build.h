// Compiled native input provenance, separate from runtime binding identity.
// This describes the generator's recorded build inputs, not archive bytes,
// capture completeness, actual game consumption, or a cryptographic attestation.
#pragma once
#include <stdint.h>
#define KLVR_FIRE_BUILD_SCHEMA 1u
#define KLVR_FIRE_BUILD_HASH_BYTES 65u
#if defined(__APPLE__)
#define KLVR_FIRE_BUILD_SECTION __attribute__((section("__TEXT,__klfirebuild")))
#else
#define KLVR_FIRE_BUILD_SECTION
#endif
#ifdef __cplusplus
extern "C" {
#endif
typedef struct {
    uint32_t schema, bytes, available, source_count;
    char source_sha256[KLVR_FIRE_BUILD_HASH_BYTES];
    char provenance_sha256[KLVR_FIRE_BUILD_HASH_BYTES];
    char build_sha256[KLVR_FIRE_BUILD_HASH_BYTES];
} klvr_fire_build_identity;
// Named immutable object for symbol/section-based archive inspection without
// executing xrOS code. Layout is fixed at 212 bytes for schema1. Inspect this
// definition, not arbitrary string occurrences in an archive or executable.
__attribute__((visibility("default"))) KLVR_FIRE_BUILD_SECTION
extern const klvr_fire_build_identity klvr_fire_build_identity_blob;
// Copies a compile-time constant. No IO, allocation, clock, lock or game state.
// Returns 1 only for a valid generated stamp. Missing/invalid stamps return 0
// and empty hashes, never an invented digest. NULL returns 0 without a write.
__attribute__((visibility("default")))
int klvr_fire_build_identity_get(klvr_fire_build_identity *out);
#ifdef __cplusplus
}
#endif
