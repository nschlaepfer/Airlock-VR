#ifndef KL_HLA_OBSERVER_UNWIND_H
#define KL_HLA_OBSERVER_UNWIND_H
#include <stddef.h>

/* Loader/observer lifecycle only, never called from a wrapped guest call.
 * acquire requires initialized, registered libgcc_s.so.1. release requires all
 * calls using that reference quiescent (including both unwind phases).
 * Loader mutation/unload must be serialized with acquisition by the caller. */
int kl_hla_observer_unwind_acquire(void);
int kl_hla_observer_unwind_release(void);
/* Call before unmapping a provider. Zero means leave that image mapped. */
int kl_hla_observer_unwind_provider_unloading(void *base);

#ifdef KL_HLA_OBSERVER_UNWIND_TESTING
typedef struct { void *tbase, *dbase, *func; } kl_hla_observer_unwind_bases;
typedef struct {
    void *provider_base;
    void (*register_frame)(const void *);
    void (*deregister_frame)(const void *);
    const void *(*find_fde)(void *, kl_hla_observer_unwind_bases *);
} kl_hla_observer_unwind_test_provider;
/* Test-only injection; rejected while any registration/reference is live. */
int kl_hla_observer_unwind_test_set_provider(const kl_hla_observer_unwind_test_provider *);
int kl_hla_observer_unwind_test_use_mock_provider(void *base);
/* Pure bounded parser; input is a synthetic byte range and explicit VM base. */
int kl_hla_observer_unwind_test_copy(const void *, size_t, size_t,
                                    size_t, size_t, void *, size_t);
#endif
#endif
