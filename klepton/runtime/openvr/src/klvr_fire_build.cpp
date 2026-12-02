#include "klvr_fire_build.h"
#include <stddef.h>
static_assert(sizeof(klvr_fire_build_identity) == 212, "fire build schema1 layout");
static_assert(offsetof(klvr_fire_build_identity, source_sha256) == 16, "source hash offset");
static_assert(offsetof(klvr_fire_build_identity, provenance_sha256) == 81, "provenance hash offset");
static_assert(offsetof(klvr_fire_build_identity, build_sha256) == 146, "build hash offset");

// Explicit absolute build-output header only: merely finding a stale header in
// src/ or an include directory must never enable identity. The build owner
// supplies -DKLVR_FIRE_BUILD_STAMP_HEADER=\"/absolute/output/.../stamp.h\" after
// freezing inputs. An explicitly requested but missing header is a build error.
#ifdef KLVR_FIRE_BUILD_STAMP_HEADER
#include KLVR_FIRE_BUILD_STAMP_HEADER
#endif

namespace {
template <unsigned long N> constexpr bool hash_valid(const char (&s)[N]) {
    if (N != KLVR_FIRE_BUILD_HASH_BYTES || s[N-1] != '\0') return false;
    bool nonzero = false;
    for (unsigned long i=0; i+1<N; ++i) {
        if (!((s[i]>='0' && s[i]<='9') || (s[i]>='a' && s[i]<='f'))) return false;
        nonzero = nonzero || s[i]!='0';
    }
    return nonzero;
}
constexpr klvr_fire_build_identity identity() {
    klvr_fire_build_identity value{};
    value.schema = KLVR_FIRE_BUILD_SCHEMA;
    value.bytes = sizeof(value);
#if defined(KLVR_FIRE_BUILD_STAMP_HEADER) && defined(KLVR_FIRE_BUILD_STAMP_SCHEMA) && defined(KLVR_FIRE_BUILD_STAMP_SOURCE_COUNT) && \
    defined(KLVR_FIRE_BUILD_STAMP_SOURCE_SHA256) && defined(KLVR_FIRE_BUILD_STAMP_PROVENANCE_SHA256) && \
    defined(KLVR_FIRE_BUILD_STAMP_BUILD_SHA256)
    constexpr auto source = KLVR_FIRE_BUILD_STAMP_SOURCE_SHA256;
    constexpr auto provenance = KLVR_FIRE_BUILD_STAMP_PROVENANCE_SHA256;
    constexpr auto build = KLVR_FIRE_BUILD_STAMP_BUILD_SHA256;
    if (KLVR_FIRE_BUILD_STAMP_SCHEMA == KLVR_FIRE_BUILD_SCHEMA &&
        KLVR_FIRE_BUILD_STAMP_SOURCE_COUNT > 0 && KLVR_FIRE_BUILD_STAMP_SOURCE_COUNT <= 100000 &&
        hash_valid(KLVR_FIRE_BUILD_STAMP_SOURCE_SHA256) &&
        hash_valid(KLVR_FIRE_BUILD_STAMP_PROVENANCE_SHA256) &&
        hash_valid(KLVR_FIRE_BUILD_STAMP_BUILD_SHA256)) {
        value.available = 1;
        value.source_count = KLVR_FIRE_BUILD_STAMP_SOURCE_COUNT;
        for (unsigned i=0; i<KLVR_FIRE_BUILD_HASH_BYTES; ++i) {
            value.source_sha256[i] = source[i];
            value.provenance_sha256[i] = provenance[i];
            value.build_sha256[i] = build[i];
        }
    }
#endif
    return value;
}
}

extern "C" __attribute__((used, visibility("default"))) KLVR_FIRE_BUILD_SECTION
const klvr_fire_build_identity klvr_fire_build_identity_blob = identity();

extern "C" int klvr_fire_build_identity_get(klvr_fire_build_identity *out) {
    if (!out) return 0;
    *out = klvr_fire_build_identity_blob;
    return klvr_fire_build_identity_blob.available ? 1 : 0;
}
