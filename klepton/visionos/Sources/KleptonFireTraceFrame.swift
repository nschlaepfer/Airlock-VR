import Foundation

// One invocation and one hand only. This does not own a recorder session,
// mutate controls, or choose a native epoch. An adapter must independently
// qualify every reference against its still-active exact session lease.
struct KleptonFireTraceFrame:Sendable {
    typealias Operation=KleptonPewTraceCapture.AcceptedOperation
    enum Slot:Int,CaseIterable,Sendable {
        case inputRevision=0,weaponRole=1,update=2,overrideReset=3
        var bit:UInt32 {1 << rawValue}
        var kind:KleptonPewTrace.Operation.Kind {self == .update ? .update:.reset}
    }
    struct Snapshot:Sendable {
        let owner:UUID,hand:Int
        let attempted:UInt32,rejected:UInt32
        let chronologyInvalid:Bool
        let inputRevision:Operation?,weaponRole:Operation?,update:Operation?,overrideReset:Operation?
        // Nil after an unaccepted operation, even when an earlier one was
        // accepted. Never use a global/previous-frame "last accepted" fallback.
        let primary:Operation?
        func reference(_ slot:Slot)->Operation? {
            switch slot {
            case .inputRevision:return inputRevision
            case .weaponRole:return weaponRole
            case .update:return update
            case .overrideReset:return overrideReset
            }
        }
    }
    let owner:UUID,hand:Int
    private var attempted:UInt32=0,rejected:UInt32=0
    private var latestSlot:Int = -1,chronologyInvalid=false
    private var revision:Operation?,role:Operation?,update:Operation?,overrideReset:Operation?,primary:Operation?
    private var latestAccepted:Operation?

    private mutating func setReference(_ slot:Slot,_ operation:Operation?) {
        switch slot {
        case .inputRevision:revision=operation
        case .weaponRole:role=operation
        case .update:update=operation
        case .overrideReset:overrideReset=operation
        }
    }

    // Call after each actual recognizer update/reset, regardless of whether
    // opt-in recording accepted it. A nil token is evidence of no association,
    // not permission to keep using a preceding operation's token.
    mutating func didExecute(_ slot:Slot,accepted operation:Operation?) {
        let duplicate=attempted & slot.bit != 0
        attempted |= slot.bit
        if duplicate || slot.rawValue<latestSlot {
            chronologyInvalid=true;rejected |= slot.bit;primary=nil
            setReference(slot,nil)
            return
        }
        latestSlot=slot.rawValue
        var valid=operation.map {
            (0...1).contains(hand) && $0.owner==owner && $0.hand==hand && $0.kind==slot.kind
                && $0.sequence>0 && $0.sequence<UInt64.max && $0.identity.valid
        } ?? false
        if valid,let operation,let previous=latestAccepted {
            let seenSession=revision?.sessionID==operation.sessionID || role?.sessionID==operation.sessionID
                || update?.sessionID==operation.sessionID || overrideReset?.sessionID==operation.sessionID
            // A real recorder never reactivates a retired session. Permit a
            // forward transition, but do not accept A -> B -> cached A even
            // when A's sequence would increase. Epoch ownership stays separate.
            if (operation.sessionID != previous.sessionID && seenSession)
                || (operation.sessionID==previous.sessionID
                    && (operation.identity != previous.identity || operation.sequence<=previous.sequence)) {
                valid=false;chronologyInvalid=true
            }
        }
        let accepted=valid ? operation:nil
        if let accepted {latestAccepted=accepted}
        if !valid {rejected |= slot.bit}
        setReference(slot,accepted)
        primary=chronologyInvalid ? nil:accepted
    }

    // Copy before early/final invalidation, and again at final publication.
    // Later cancellation resets cannot retroactively become the cause of an
    // already committed invalidation. Snapshot value semantics enforce this.
    func snapshot()->Snapshot {
        .init(owner:owner,hand:hand,attempted:attempted,rejected:rejected,
              chronologyInvalid:chronologyInvalid,inputRevision:revision,weaponRole:role,
              update:update,overrideReset:overrideReset,primary:primary)
    }
}
