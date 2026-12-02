#pragma once
#include <cmath>
#include <cstdint>

// One recent recognized press may survive between game input updates. Never
// accumulate a backlog of shots after a stall. Current held input stays a level;
// a new press serial while held exposes a release before the next press.
struct KlvrOpticalFireDelivery {
    uint64_t seen=0,delivered=0,pending=0;
    bool held=false;
    bool update(uint64_t sequence,double age,bool down,bool eligible,double now) {
        const bool fresh=sequence!=0 && sequence!=seen;
        seen=sequence;
        if(!eligible || !std::isfinite(now) || now<0) {pending=0;held=false;return false;}
        // Older publishers and scripted/physical-controller fixtures have no
        // press history. Preserve their observed level without inventing edges.
        if(sequence==0 || sequence==UINT64_MAX) {pending=0;held=down;return down;}
        if(fresh) {
            pending=0;
            const bool recent=std::isfinite(age) && age>=0 && age<=0.1;
            if(down || recent) pending=sequence;
        }
        // The producer recomputes age from the original edge timestamp on
        // EVERY read, even when the packet is unchanged. `pending` belongs to
        // this sequence: a newer sequence replaces it above. Use that fresh
        // same-packet age for expiry. `now` was sampled before controller reads
        // and cannot anchor a second deadline without shortening the lifetime
        // by the time spent collecting input. A cached/frozen age violates the
        // producer contract; publishing held packets must not renew edge time.
        if(pending && !down && (!std::isfinite(age) || age<0 || age>0.1)) pending=0;
        if(held) {
            if(down && sequence==delivered)return true;
            held=false;return false;
        }
        if(pending) {held=true;delivered=pending;pending=0;return true;}
        return false;
    }
};
