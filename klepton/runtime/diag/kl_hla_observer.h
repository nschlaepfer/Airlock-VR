#ifndef KL_HLA_OBSERVER_H
#define KL_HLA_OBSERVER_H
#include <stddef.h>
#include <stdint.h>
struct mach_header_64;
/* Loader-owned, pre-init observation only. No entity dereference or input change.
 * The caller must quiesce guest calls before unload, as kl_unload already requires.
 * Entry counts cover three selected slots; slide bins count returns through a
 * fourth selected slot. Neither describes grab attempts or successful selection. */
#define KL_HLA_OBSERVER_ROUTES 4
typedef struct {
    void *image_base;
    uintptr_t *slots[KL_HLA_OBSERVER_ROUTES];
    uintptr_t targets[KL_HLA_OBSERVER_ROUTES];
    int qualified;
} kl_hla_observer_plan;
typedef struct {
    uint64_t teleport_controller_calls, player_move_calls, hand_use_calls;
    uint32_t active_images, attached_images, refused_images;
    /* Raw hand-ID rows 0/1/unknown; raw return columns 0/1/2/other.
     * Cells are independent relaxed snapshots, not a coherent total. No hand
     * anatomy, attempts, chosen candidate or success is inferred from them. */
    uint64_t slide_gate_returns[3][4];
} kl_hla_observer_stats;
/* 1 qualified, 0 disabled/unrelated, -1 refused, -2 duplicate active mapping.
 * Duplicate mappings must not be rebound over live observation slots. */
int kl_hla_observer_prepare(const char *path, const struct mach_header_64 *mh,
                            void *guest_base, size_t span, kl_hla_observer_plan *out);
int kl_hla_observer_attach(const kl_hla_observer_plan *plan);
void kl_hla_observer_detach(void *guest_base);
void kl_hla_observer_read(kl_hla_observer_stats *out);
#endif
