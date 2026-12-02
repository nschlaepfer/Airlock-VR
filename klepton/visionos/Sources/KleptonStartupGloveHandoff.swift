import Foundation

// A pure handoff model. The caller executes effects serially on the main actor
// and always reports the result of an in-flight open, even after intent changes.
// It owns only the startup space, never an existing game or room space.
struct KleptonStartupGloveHandoff {
    enum Destination:Equatable {case startup,roomSetup,roomPreview,game,closed}
    enum Phase:Equatable {case idle,opening(UInt64),active(UInt64),closing(UInt64)}
    enum OpenResult:Equatable {case opened,cancelled,failed}
    enum Effect:Equatable {
        case openStartup(ticket:UInt64)
        // Stop the owner-scoped visual session before awaiting dismissal.
        case stopAndDismissStartup(ticket:UInt64)
        case handoffReady(destination:Destination,intent:UInt64)
    }
    private(set) var desired:Destination = .closed
    private(set) var phase:Phase = .idle
    private(set) var appActive=false
    private(set) var lastOpenResult:OpenResult?
    private var nextTicket:UInt64=0
    private var intent:UInt64=0
    private var readyIntent:UInt64?=0
    private var spaceTicket:UInt64?
    private var disappearedWhileOpening=false

    var startupTicket:UInt64? {spaceTicket}
    func isCurrentHandoff(destination:Destination,intent requested:UInt64)->Bool {
        phase == .idle && desired==destination && intent==requested && (appActive || desired == .closed)
    }

    var readyEffect:Effect? {
        guard phase == .idle,appActive || desired == .closed else{return nil}
        return .handoffReady(destination:desired,intent:intent)
    }
    mutating func request(_ destination:Destination)->[Effect] {
        if desired != destination {desired=destination;intent &+= 1}
        return reconcile()
    }
    mutating func setAppActive(_ active:Bool)->[Effect] {
        appActive=active;return reconcile()
    }
    mutating func openCompleted(ticket:UInt64,result:OpenResult)->[Effect] {
        guard phase == .opening(ticket) else{return []}
        lastOpenResult=result
        if result == .opened && !disappearedWhileOpening {phase = .active(ticket)}
        else {
            phase = .idle;spaceTicket=nil
            // A cancelled/failed startup opening never loops itself. Explicit
            // Play/room intent remains eligible after the failed open ends.
            if desired == .startup {desired = .closed}
        }
        disappearedWhileOpening=false
        return reconcile()
    }
    mutating func dismissCompleted(ticket:UInt64)->[Effect] {
        guard phase == .closing(ticket) else{return []}
        phase = .idle;spaceTicket=nil
        return reconcile()
    }
    // A failed dismissal does not grant access to another immersive space.
    // Keep the original space identity for an explicit retry or its real disappearance.
    mutating func dismissFailed(ticket:UInt64)->[Effect] {
        guard phase == .closing(ticket),let original=spaceTicket else{return []}
        phase = .active(original)
        return []
    }
    mutating func startupUnavailable(ticket:UInt64)->[Effect] {
        guard spaceTicket==ticket else{return []}
        if desired == .startup {desired = .closed;intent &+= 1}
        return reconcile()
    }
    // The view reports its original startup ticket, not whichever operation
    // happens to be current when a delayed onDisappear is delivered.
    mutating func spaceDisappeared(ticket:UInt64)->[Effect] {
        guard spaceTicket==ticket else{return []}
        switch phase {
        case .opening:
            disappearedWhileOpening=true
            if desired == .startup {desired = .closed}
            return [] // Wait for the still-outstanding open result.
        case .active:
            phase = .idle;spaceTicket=nil
            if desired == .startup {desired = .closed}
            return reconcile()
        case .closing:return [] // Await dismiss completion before another open.
        case .idle:return []
        }
    }
    private mutating func reconcile()->[Effect] {
        switch phase {
        case .idle:
            if desired == .startup {
                guard appActive else{return []}
                nextTicket &+= 1;spaceTicket=nextTicket;phase = .opening(nextTicket)
                disappearedWhileOpening=false
                return [.openStartup(ticket:nextTicket)]
            }
            guard appActive || desired == .closed,readyIntent != intent else{return []}
            readyIntent=intent
            return [.handoffReady(destination:desired,intent:intent)]
        case .active:
            guard desired != .startup || !appActive else{return []}
            nextTicket &+= 1;phase = .closing(nextTicket)
            return [.stopAndDismissStartup(ticket:nextTicket)]
        case .opening,.closing:return []
        }
    }
}

// Shared by the real session's async callbacks and host race tests. Replacing
// even the same owner starts a new generation; an old completion cannot win.
struct KleptonStartupGloveLifetime {
    struct Token:Equatable {let owner:UUID;let generation:UUID}
    private(set) var current:Token?
    mutating func begin(owner:UUID)->Token {
        let token=Token(owner:owner,generation:UUID());current=token;return token
    }
    func accepts(_ token:Token)->Bool {current==token}
    @discardableResult mutating func stop(owner:UUID)->Bool {
        guard current?.owner==owner else{return false};current=nil;return true
    }
}


// Executes the same pure effects used by the host race tests. Waiting for a
// system open/dismiss never prevents a newer user intent from being recorded.
// Only this pump performs the effects, so no second space opens mid-dismissal.
@MainActor final class KleptonStartupGloveDriver {
    typealias Destination=KleptonStartupGloveHandoff.Destination
    typealias OpenResult=KleptonStartupGloveHandoff.OpenResult
    struct RoomTicket:Equatable {let id:UUID;let destination:Destination}
    struct RoomOutcome {let ticket:RoomTicket?;let result:OpenResult}
    private enum RoomPhase {case opening,active,closing}
    private final class Room {
        let ticket:RoomTicket
        var phase=RoomPhase.opening
        var disappeared=false
        var stop:(@MainActor ()->Void)?
        var openingWaiters=[CheckedContinuation<Void,Never>]()
        var closingWaiters=[CheckedContinuation<Bool,Never>]()
        init(_ ticket:RoomTicket) {self.ticket=ticket}
    }
    private(set) var handoff=KleptonStartupGloveHandoff()
    private let open:@MainActor (UInt64) async -> OpenResult
    private let stop:@MainActor (UInt64) -> Void
    private let dismiss:@MainActor () async -> Bool
    private let changed:@MainActor (UInt64?,String?) -> Void
    private let roomChanged:@MainActor (RoomTicket?)->Void
    private var effects=[KleptonStartupGloveHandoff.Effect]()
    private var pumping=false
    private var automaticRequested=false
    private var startupOwnerStop:(ticket:UInt64,stop:@MainActor ()->Void)?
    private var pending:(id:UUID,destination:Destination,continuation:CheckedContinuation<Bool,Never>)?
    private var room:Room?
    private(set) var playReservation:UUID?
    private var gameIntent=false
    private(set) var gameCommitted=false

    init(open:@escaping @MainActor (UInt64) async -> OpenResult,
         stop:@escaping @MainActor (UInt64)->Void,
         dismiss:@escaping @MainActor () async -> Bool,
         changed:@escaping @MainActor (UInt64?,String?)->Void = {_,_ in},
         roomChanged:@escaping @MainActor (RoomTicket?)->Void = {_ in}) {
        self.open=open;self.stop=stop;self.dismiss=dismiss;self.changed=changed;self.roomChanged=roomChanged
    }
    func beginAutomaticStartup() {
        guard !automaticRequested else{return}
        automaticRequested=true
        guard !gameIntent,room==nil,handoff.desired == .closed,handoff.phase == .idle else{return}
        enqueue(handoff.request(.startup))
    }
    func setAppActive(_ active:Bool) {
        if !active {
            if !gameCommitted {playReservation=nil;gameIntent=false}
            if let waiting=pending,!(gameCommitted && waiting.destination == .game) {
                pending=nil;waiting.continuation.resume(returning:false);enqueue(handoff.request(.closed))
            }
            if let owned=room {
                enqueue(handoff.request(.closed))
                Task { @MainActor in _=await self.closeRoom(owned.ticket) }
            }
        }
        enqueue(handoff.setAppActive(active))
        if active,pending != nil,let ready=handoff.readyEffect {enqueue([ready])}
    }
    // A process-wide reservation precedes save synchronization. A second window
    // or existing room sheet cannot replace it while the saves are awaiting IO.
    func reservePlay() async -> UUID? {
        guard handoff.appActive,playReservation==nil,!gameIntent,!gameCommitted,!Task.isCancelled else{return nil}
        let token=UUID();playReservation=token
        guard await prepare(.game),playReservation==token,!Task.isCancelled else {
            cancelPlay(token);return nil
        }
        return token
    }
    func playIsCurrent(_ token:UUID)->Bool {playReservation==token && canProceed(.game)}
    func commitPlay(_ token:UUID)->Bool {
        guard !gameCommitted,playIsCurrent(token) else{return false}
        gameCommitted=true
        return true
    }
    func cancelPlay(_ token:UUID) {
        guard !gameCommitted,playReservation==token else{return}
        playReservation=nil;gameIntent=false
        enqueue(handoff.request(.closed))
    }
    func prepare(_ destination:Destination) async -> Bool {
        guard destination != .startup,destination != .closed,!Task.isCancelled,
              handoff.appActive || (gameCommitted && destination == .game) else{return false}
        if destination != .game,gameIntent {return false}
        if destination == .game {gameIntent=true}
        let id=UUID()
        let accepted=await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if let previous=pending {previous.continuation.resume(returning:false)}
                pending=(id,destination,continuation)
                enqueue(handoff.request(destination))
                // Repeat fences still recheck external occupancy. There is no
                // fast path that grants a game while a room open is outstanding.
                if let ready=handoff.readyEffect {enqueue([ready])}
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id:id) }
        }
        if !accepted,destination == .game,pending==nil,playReservation==nil,!gameCommitted {gameIntent=false}
        return accepted && canProceed(destination) && !Task.isCancelled
    }
    func openRoom(_ destination:Destination,action:@MainActor () async -> OpenResult) async -> RoomOutcome {
        guard destination == .roomSetup || destination == .roomPreview,
              handoff.appActive,!gameIntent,!gameCommitted,room==nil,await prepare(destination),canProceed(destination),!gameIntent,room==nil else {
            return .init(ticket:nil,result:.cancelled)
        }
        let ticket=RoomTicket(id:UUID(),destination:destination)
        // Use one immutable identity from reservation through open/dismiss callbacks.
        let record=Room(ticket)
        room=record;roomChanged(ticket)
        let result=await action()
        if result != .opened || record.disappeared {
            record.stop?()
            if room === record {room=nil;roomChanged(nil)}
        } else {record.phase = .active}
        let waiters=record.openingWaiters;record.openingWaiters=[]
        for waiter in waiters {waiter.resume()}
        if result == .opened,!record.disappeared,
           (gameIntent || !handoff.appActive || handoff.desired != destination || Task.isCancelled) {
            _=await closeRoom(ticket)
            return .init(ticket:ticket,result:.cancelled)
        }
        return .init(ticket:ticket,result:record.disappeared ? .cancelled:result)
    }
    func roomSessionAllowed(_ ticket:RoomTicket)->Bool {
        guard let room,room.ticket==ticket,!room.disappeared,room.phase != .closing else{return false}
        return !gameIntent && handoff.appActive && handoff.desired==ticket.destination
    }
    func registerRoomStop(_ ticket:RoomTicket,stop:@escaping @MainActor ()->Void) {
        guard roomSessionAllowed(ticket) else{stop();return}
        room?.stop=stop
    }
    func roomDisappeared(_ ticket:RoomTicket) {
        guard let room,room.ticket==ticket else{return}
        room.disappeared=true;room.stop?()
        // Neither appearance/disappearance nor another caller may bypass the
        // platform's outstanding open/dismiss completion boundary.
        if room.phase == .active {self.room=nil;roomChanged(nil)}
    }
    @discardableResult func closeRoom(_ ticket:RoomTicket) async -> Bool {
        guard let owned=room,owned.ticket==ticket else{return true} // stale Done never dismisses another space
        if owned.phase == .opening {await withCheckedContinuation {owned.openingWaiters.append($0)}}
        guard room === owned else{return true}
        if owned.phase == .closing {return await withCheckedContinuation {owned.closingWaiters.append($0)}}
        owned.phase = .closing
        owned.stop?() // exact view owner, before the system dismissal
        let closed=await dismiss()
        if closed || owned.disappeared {
            if room === owned {room=nil;roomChanged(nil)}
        } else {owned.phase = .active}
        let waiters=owned.closingWaiters;owned.closingWaiters=[]
        for waiter in waiters {waiter.resume(returning:closed || owned.disappeared)}
        return closed || owned.disappeared
    }
    func canProceed(_ destination:Destination)->Bool {
        handoff.phase == .idle && handoff.desired==destination && handoff.appActive && room==nil
            && destination != .startup && destination != .closed && (destination == .game || !gameIntent)
    }
    func sessionAllowed(ticket:UInt64)->Bool {
        guard !gameIntent,room==nil,handoff.startupTicket==ticket,handoff.desired == .startup,handoff.appActive else{return false}
        switch handoff.phase {case .opening,.active:return true;case .idle,.closing:return false}
    }
    func registerStartupStop(ticket:UInt64,stop:@escaping @MainActor ()->Void) {
        guard sessionAllowed(ticket:ticket) else{stop();return}
        // Each scene registers its exact provider owner before starting ARKit.
        // Replacing an owner in the same scene cannot leave the older one live.
        if let previous=startupOwnerStop {previous.stop()}
        startupOwnerStop=(ticket,stop)
    }
    private func stopStartupOwner(ticket:UInt64) {
        guard let owned=startupOwnerStop,owned.ticket==ticket else{return}
        startupOwnerStop=nil;owned.stop()
    }
    func spaceDisappeared(ticket:UInt64) {
        stopStartupOwner(ticket:ticket)
        enqueue(handoff.spaceDisappeared(ticket:ticket))
    }
    func startupUnavailable(ticket:UInt64) {enqueue(handoff.startupUnavailable(ticket:ticket))}
    private func cancel(id:UUID) {
        guard let waiting=pending,waiting.id==id else{return}
        pending=nil;waiting.continuation.resume(returning:false)
        if waiting.destination == .game,!gameCommitted {gameIntent=false;playReservation=nil}
        enqueue(handoff.request(.closed))
    }
    private func finishPending(destination:Destination,accepted:Bool) {
        guard let waiting=pending,waiting.destination==destination else{return}
        pending=nil;waiting.continuation.resume(returning:accepted)
    }
    private func enqueue(_ next:[KleptonStartupGloveHandoff.Effect]) {
        effects.append(contentsOf:next);changed(handoff.startupTicket,nil)
        guard !pumping,!effects.isEmpty else{return}
        pumping=true;Task { @MainActor in await self.pump() }
    }
    private func pump() async {
        while !effects.isEmpty {
            let effect=effects.removeFirst()
            switch effect {
            case .openStartup(let ticket):
                let result=await open(ticket)
                if result != .opened {stopStartupOwner(ticket:ticket)}
                enqueue(handoff.openCompleted(ticket:ticket,result:result))
                if result != .opened {changed(handoff.startupTicket,"Surroundings could not open. You can still use the launcher and Play.")}
            case .stopAndDismissStartup(let ticket):
                if let original=handoff.startupTicket {stopStartupOwner(ticket:original);stop(original)}
                if await dismiss() {enqueue(handoff.dismissCompleted(ticket:ticket))}
                else {
                    enqueue(handoff.dismissFailed(ticket:ticket))
                    if let waiting=pending {pending=nil;waiting.continuation.resume(returning:false)}
                    changed(handoff.startupTicket,"Surroundings could not close. Try Play again.")
                }
            case .handoffReady(let destination,let intent):
                guard handoff.isCurrentHandoff(destination:destination,intent:intent),let waiting=pending,
                      waiting.destination==destination else{continue}
                var closed=true
                if let room {closed=await closeRoom(room.ticket)}
                guard pending?.id==waiting.id,handoff.isCurrentHandoff(destination:destination,intent:intent) else{continue}
                finishPending(destination:destination,accepted:closed)
                if !closed {changed(handoff.startupTicket,"The room preview could not close. Try Play again.")}
            }
        }
        pumping=false
    }
}
