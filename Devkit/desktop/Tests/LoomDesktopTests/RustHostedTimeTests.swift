#if DEBUG && (os(Linux) || os(Windows))
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class RustHostedTimeTests: DesktopTextTestCase {
    private let window = TestRenderWindow()
    private let dims = CGPoint(x: 20, y: 20), shrinks = CGPoint(x: 20, y: 60)
    private var page = """
    VStack(spacing: 0) {
        Rect().fill(.red).frame(width: 200, height: 40).onTap {}
        Rect().fill(.blue).frame(width: 200, height: 40).pressScale(0.5).pressOpacity(1).onTap {}
        Spacer()
    }.fillWidth().fillHeight()
    """

    private func draw(inRust: Bool, _ steps: [(time: Double, act: (Screen) -> Void)], held: [Bool] = []) throws -> Data {
        let wasOn = RustHostedPage.isOn
        RustHostedPage.isOn = inRust
        defer { RustHostedPage.isOn = wasOn }
        let screen = try make(page)
        screen.clock.uptime = { [unowned self] in time }
        var drawn = 0
        return try captureData(size, frame: { [unowned self] scale in
            window.perform { screen.frame(size, scale: scale, time: time) }
            XCTAssertEqual(screen.drawsRustPage, inRust && (held.isEmpty || held[drawn]), "\(drawn)")
        }) { [unowned self] index in
            guard index < steps.count else { return false }
            drawn = index + 1
            window.perform { steps[index].act(screen) }
            time = steps[index].time
            return true
        }
    }

    private func compare(_ steps: [(time: Double, act: (Screen) -> Void)], moves: [Bool], line: UInt = #line) throws {
        let plain = try draw(inRust: false, [])
        for index in steps.indices {
            let part = Array(steps.prefix(index + 1)), swift = try draw(inRust: false, part)
            XCTAssertEqual(swift != plain, moves[index], "Swift at \(steps[index].time) s", line: line)
            XCTAssertEqual(try draw(inRust: true, part), swift, "at \(steps[index].time) s", line: line)
        }
    }

    private func press(_ p: CGPoint, at now: Double) -> (Screen) -> Void {
        { [unowned self] in time = now; $0.down(p, button: 0, clicks: 1, modifiers: 0) }
    }

    private func lift(_ p: CGPoint, at now: Double) -> (Screen) -> Void {
        { [unowned self] in time = now; $0.up(p, button: 0, clicks: 1, modifiers: 0) }
    }

    func testKeyframesGoOnWhenThePageIsHandedOverOrWornInAnotherTheme() throws {
        page = """
        ZStack(alignment: .topLeading) {
            Rect().fill(.red).frame(width: 40, height: 40).keyframes(opacity: [0, 1], duration: 0.5)
            Rect().fill(.red).frame(width: 40, height: 40).offset(x: 50).keyframes(x: [0, 40], duration: 1.7, repeat: true, curve: "linear")
            Rect().fill(.red).frame(width: 40, height: 40).offset(x: 150).keyframes(opacity: [0, 1], duration: 1, delay: 3.4)
            Text("Copy me").selectable().offset(y: 60)
        }.fillWidth().fillHeight()
        """
        let text = CGPoint(x: 20, y: 70), rests: (Screen) -> Void = { _ in }
        let copies: [(Double, (Screen) -> Void)] = [(1.5, rests), (3, { [unowned self] in time = 3; $0.down(text, button: 1, clicks: 1, modifiers: 0); $0.up(text, button: 1, clicks: 1, modifiers: 0) }), (3.2, rests), (4, { $0.openMenu = nil }), (4.7, rests)]
        let wears: [(Double, (Screen) -> Void)] = [(1.5, rests), (3, { $0.repaint(dark: true) }), (3.2, rests), (4, { $0.repaint(dark: false) }), (4.7, rests)]
        for (steps, held) in [(copies, [true, true, false, false, true, true]), (wears, [])] {
            for count in 0...steps.count {
                let part = Array(steps.prefix(count))
                XCTAssertEqual(try draw(inRust: true, part, held: held), try draw(inRust: false, part), "\(count) \(held.isEmpty)")
            }
        }
    }

    func testAPressAfterARestShrinksFromTheMomentItHappens() throws {
        try compare([(1, { _ in }), (10.02, press(shrinks, at: 10)), (10.06, { _ in }), (12, { _ in }), (20.02, lift(shrinks, at: 20)), (20.06, { _ in }), (22, { _ in })],
                    moves: [false, true, true, true, true, true, false])
    }

    func testAClickBetweenTwoPicturesLooksAsInSwift() throws {
        for (p, shows) in [(dims, false), (shrinks, true)] {
            let click: (Screen) -> Void = { [unowned self] in press(p, at: 1.001)($0); lift(p, at: 1.04)($0) }
            try compare([(1, { _ in }), (1.05, click), (1.08, { _ in }), (3, { _ in })], moves: [false, shows, shows, false])
        }
    }

    func testInputsKeepTheirOrderAndNeverComeBeforeTheLastPicture() throws {
        var times: [Double] = []
        let note: (Screen) -> Void = { times.append($0.hostedPage?.now ?? -1) }
        _ = try draw(inRust: true, [(1, { _ in }), (1.05, { [unowned self] in
            note($0)
            press(shrinks, at: 1)($0)
            note($0)
            time = 1.02
            $0.move(shrinks, held: true)
            note($0)
            lift(shrinks, at: 1.04)($0)
            note($0)
        }), (1.1, note)])
        XCTAssertEqual(times, [1, 1, 1.02, 1.04, 1.05])
    }
}
#endif
