import CLoomHost
import Foundation
import LoomCore

extension Screen: DocumentEventHost {
    public var documentEventTime: Double { clock.now }

    public func updateNow() {
        layoutChanges()
        loom_host_redraw()
    }

    func scrollLive(_ step: ScrollStep, on e: Element, precise: Bool) {
        userScrolled()
        guard step.axis == .vertical, e.kind == .scroll, followsLiveScroll else { return apply(step, to: e) }
        var step = step
        if documentLiveScroll !== e || liveScrollIsGesture != precise {
            let start = e.scrollOffset.y
            endLiveScroll()
            liveScrollIsGesture = precise
            reportLiveScroll(e, started: true)
            let offset = step.newOffset + Double(e.scrollOffset.y - start)
            step = ScrollStep(targetID: step.targetID, axis: step.axis, newOffset: Double(e.clampedScrollOffset(CGFloat(offset))), consumed: step.consumed)
        }
        apply(step, to: e)
        reportLiveScrollStep(e)
        cancelLiveEnd()
        cancelLiveEnd = clock.schedule(precise ? scrollRouter.gestureTimeout : Self.wheelRest) { [weak self] in self?.liveScrollRests = true }
    }

    func endLiveScroll() {
        cancelLiveEnd()
        liveScrollRests = false
        followLiveScroll()
        layoutChanges()
        followLiveScroll()
        if let e = documentLiveScroll { reportLiveScroll(e, started: false) }
    }

    func followLiveScroll() {
        if let e = documentLiveScroll { reportLiveScrollStep(e, now: false) }
    }

    func stepLiveScroll() { if liveScrollRests { endLiveScroll() } else { followLiveScroll() } }

    #if os(Linux) || os(Windows)
    func hearRustScroll(since before: [LoomRustScroll], precise: Bool) {
        guard followsLiveScroll, let hostedPage, let (old, new) = zip(before, hostedPage.scrolls).first(where: { $0.instance == $1.instance && $0.offset.y != $1.offset.y }) else { return }
        wakeHostedPage()
        guard let e = hostedPage.turnedList?.element else { return }
        let offset = e.scrollPosition
        e.settleScroll(at: offset + old.offset.y - new.offset.y)
        if glideOwner?.kind == .page { glideOwner?.element = e }
        if precise, glideOwner?.time == nil { Self.touchedScroll = e }
        scrollLive(ScrollStep(to: offset, of: e), on: e, precise: precise)
    }
    #endif
}
