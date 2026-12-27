@testable import LoomRenderer
import LoomCore
import XCTest

final class KeyEntryTests: SteppedScreenTestCase {
    override var size: CGSize { CGSize(width: 200, height: 120) }
    private let inside = CGPoint(x: 30, y: 50), jump: UInt32 = 4
    private var records: [LoomRecord] = []
    private var submitted: [String] = []
    private var copied: [String] = []

    private func open(_ source: String) throws -> Screen {
        hold(Screen.copy, { [unowned self] text in
            copied.append(text)
            return true
        }) { Screen.copy = $0 }
        let screen = try super.open(source)
        screen.hear { [unowned self] name, args in
            if name == "submit" { submitted.append(args.map(\.text).joined()) } else if case let .record(fields)? = args.first { records.append(fields) }
        }
        return screen
    }

    private func entry(text: String = "12.5", selection: [Int] = [4, 4], modifiers: String = "") throws -> Screen {
        try open("""
        state amount = "\(text)"
        state sel = \(selection)
        state on = false
        VStack(spacing: 0, alignment: .leading) {
            TextField("Before").frame(width: 200, height: 40).id("before")
            KeyEntry(text: amount, selection: sel).frame(width: 200, height: 40).id("entry")
                .accessibility(label: "Amount", value: amount + " coins")\(modifiers)
                .onChange {
                    if newValue.kind == "select" { sel = [newValue.start, newValue.end] }
                    emit("edit", newValue)
                }.onTap { emit("submit", amount) }
            TextField("After").frame(width: 200, height: 40).id("after")
        }
        """)
    }

    private func focused(_ screen: Screen, at point: CGPoint? = nil) throws -> UInt32 {
        var session: UInt32?
        screen.onFieldSync = { field, _ in session = field?.session }
        clickShown(screen, point ?? inside)
        records = []
        return try XCTUnwrap(session)
    }

    private func type(_ screen: Screen, _ text: String, _ session: UInt32) {
        for character in text { screen.edit(0, session: session, range: nil, text: String(character), selected: nil) }
    }

    private func command(_ name: String, shift: Bool = false) -> LoomRecord {
        ["kind": "command", "name": .string(name), "shift": .bool(shift)]
    }

    private func node(_ screen: Screen) throws -> Access.Node { try XCTUnwrap(screen.accessNodes().first { $0.element.kind == .keyEntry }) }

    func testClicksFocusAndReportThePointInsideTheEntry() throws {
        let screen = try entry()
        clickShown(screen, inside)
        XCTAssertTrue(screen.editing)
        XCTAssertEqual(records.first, ["kind": "focus", "focused": true])
        XCTAssertEqual(records.map { $0["kind"] }, ["focus", "click"])
        screen.click(inside, clicks: 2, modifiers: 1)
        pass(screen, 0)
        XCTAssertEqual(records.map { $0["kind"] }, ["focus", "click", "click"])
        XCTAssertEqual(records[1], ["kind": "click", "x": 30.0, "y": 10.0, "clicks": 1, "shift": false, "wasFocused": false])
        XCTAssertEqual(records[2], ["kind": "click", "x": 30.0, "y": 10.0, "clicks": 2, "shift": true, "wasFocused": true])
    }

    func testADragReportsPointsUntilTheRelease() throws {
        let screen = try entry()
        screen.down(inside, button: 0, clicks: 2, modifiers: 0)
        screen.move(CGPoint(x: 90, y: 50), held: true)
        screen.move(CGPoint(x: 260, y: 10), held: true)
        screen.up(CGPoint(x: 260, y: 10), button: 0, clicks: 2, modifiers: 0)
        screen.move(CGPoint(x: 90, y: 50), held: false)
        let drags = records.filter { $0["kind"]?.text == "drag" }
        XCTAssertEqual(drags.map { [$0["x"]?.asDouble, $0["y"]?.asDouble] }, [[90, 10], [260, -30]])
        XCTAssertEqual(drags.map { $0["clicks"]?.asInt }, [2, 2])
    }

    func testTypedCharactersAndKeysArriveAsRecords() throws {
        let screen = try entry(), session = try focused(screen)
        type(screen, "1., ", session)
        XCTAssertEqual(records, ["1", ".", ",", " "].map { ["kind": "insert", "text": .string($0)] })
        records = []
        for name in ["backspace", "delete", "left", "right", "home", "end", "up", "down", "a", "z", "pageup", "pagedown"] { screen.key(name, modifiers: 0) }
        XCTAssertEqual(records, ["deleteBackward", "deleteForward", "left", "right", "home", "end", "home", "end", "selectAll"].map { command($0) })
        records = []
        for name in ["backspace", "delete", "left", "right"] { screen.key(name, modifiers: jump) }
        for name in ["backspace", "left", "right", "home", "end"] { screen.key(name, modifiers: 1) }
        screen.key("left", modifiers: jump | 1)
        XCTAssertEqual(records, ["deleteToStart", "deleteToEnd", "home", "end", "deleteBackward"].map { command($0) }
            + ["left", "right", "home", "end", "home"].map { command($0, shift: true) })
    }

    func testPasteCopyAndCutUseTheDocumentsSelection() throws {
        let screen = try entry(text: "1🙂34.5", selection: [3, 1]), session = try focused(screen)
        screen.edit(4, session: session, range: nil, text: "7,25", selected: nil)
        screen.type("8")
        screen.key("c", modifiers: 16)
        screen.key("x", modifiers: 16)
        XCTAssertEqual(copied, ["🙂3", "🙂3"])
        XCTAssertEqual(records, [["kind": "paste", "text": "7,25"], ["kind": "paste", "text": "8"], command("cut")])
        set(screen, "sel", [2, 2])
        screen.key("c", modifiers: 16)
        screen.key("x", modifiers: 16)
        XCTAssertEqual(copied.count, 2)
        XCTAssertEqual(records.count, 3)
    }

    func testReturnSubmitsTheTextAndEscapeEndsEditing() throws {
        let screen = try entry()
        _ = try focused(screen)
        screen.key("enter", modifiers: 0)
        XCTAssertEqual(submitted, ["12.5"])
        screen.key("escape", modifiers: 0)
        XCTAssertFalse(screen.editing)
        XCTAssertEqual(records, [["kind": "focus", "focused": false]])
    }

    func testTabMovesThroughTheEntryInDocumentOrder() throws {
        let screen = try entry()
        clickShown(screen, CGPoint(x: 30, y: 10))
        for (key, back, expected) in [("tab", 0, true), ("tab", 0, false), ("tab", 1, true), ("tab", 1, false)] as [(String, UInt32, Bool)] {
            screen.key(key, modifiers: back)
            XCTAssertEqual(records.last, ["kind": "focus", "focused": .bool(expected)])
        }
        XCTAssertEqual(records.count, 4)
        screen.type("a")
        XCTAssertEqual(screen.text("before"), "a")
    }

    func testEveryKeySeesTheDocumentsAnswerToTheOneBefore() throws {
        let screen = try open("""
        state amount = ""
        component Field(text) {
            KeyEntry(text: text, selection: [0, count(text)]).frame(width: 200, height: 120).id("entry")
                .onChange { if newValue.kind == "insert" { amount = text + newValue.text } }.onTap { emit("submit", text) }
        }
        Field(text: amount)
        """)
        let session = try focused(screen)
        type(screen, "740", session)
        screen.key("c", modifiers: 16)
        screen.key("enter", modifiers: 0)
        XCTAssertEqual(copied, ["740"])
        XCTAssertEqual(submitted, ["740"])
    }

    private func checkBlockedEntry(_ modifier: String, click: Bool) throws -> Screen {
        let screen = try entry(selection: [0, 2], modifiers: modifier), session = try focused(screen)
        set(screen, "on", .bool(true))
        XCTAssertTrue(screen.editing)
        type(screen, "1", session)
        screen.edit(4, session: session, range: nil, text: "2", selected: nil)
        for name in ["backspace", "a", "x", "enter"] { screen.key(name, modifiers: 0) }
        if click { clickShown(screen, inside) }
        let blocked = try node(screen)
        XCTAssertFalse(blocked.enabled)
        screen.perform(blocked, .edit, value: .nan, text: "5")
        screen.perform(blocked, .select, value: .nan, text: "0 0 0 1")
        XCTAssertEqual(records, [])
        XCTAssertEqual(submitted, [])
        XCTAssertEqual(copied, [])
        screen.key("c", modifiers: 16)
        XCTAssertEqual(copied, ["12"])
        set(screen, "on", .bool(false))
        type(screen, "1", session)
        XCTAssertEqual(records, [["kind": "insert", "text": "1"]])
        return screen
    }

    func testABusyEntryKeepsTheKeyboardButIgnoresEdits() throws {
        _ = try checkBlockedEntry(".busy(on)", click: false)
    }

    func testADisabledEntryKeepsTheKeyboardButIgnoresEdits() throws {
        let screen = try checkBlockedEntry(".disabled(on)", click: true)
        set(screen, "on", .bool(true))
        screen.key("tab", modifiers: 0)
        XCTAssertEqual(records, [["kind": "insert", "text": "1"], ["kind": "focus", "focused": false]])
        screen.type("a")
        XCTAssertEqual(screen.text("after"), "a")
        screen.key("tab", modifiers: 1)
        XCTAssertEqual(records, [["kind": "insert", "text": "1"], ["kind": "focus", "focused": false]])
    }

    func testAHiddenEntryLosesTheKeyboard() throws {
        let screen = try entry(modifiers: ".hidden(on)"), session = try focused(screen)
        set(screen, "on", .bool(true))
        XCTAssertFalse(screen.editing)
        XCTAssertEqual(records, [["kind": "focus", "focused": false]])
        type(screen, "1", session)
        XCTAssertEqual(records, [["kind": "focus", "focused": false]])
    }

    func testComposedTextArrivesOnceWhenTheInputMethodFinishes() throws {
        let screen = try entry(), session = UInt64(try focused(screen))
        for text in ["7", "78"] { XCTAssertTrue(screen.imeSetComposingText(text, cursor: 1, session: session)) }
        XCTAssertEqual(records, [])
        for _ in 0 ..< 2 { XCTAssertTrue(screen.imeFinishComposingText(session: session)) }
        XCTAssertEqual(records, [["kind": "insert", "text": "78"]])
        XCTAssertTrue(screen.imeSetComposingText("9", cursor: 1, session: session))
        XCTAssertTrue(screen.imeCommitText("9", cursor: 1, session: session))
        XCTAssertTrue(screen.imeFinishComposingText(session: session))
        XCTAssertEqual(records, [["kind": "insert", "text": "78"], ["kind": "insert", "text": "9"]])
        XCTAssertTrue(screen.imeSetComposingText("5", cursor: 1, session: session))
        clickShown(screen, CGPoint(x: 30, y: 10))
        XCTAssertFalse(screen.imeFinishComposingText(session: session))
        XCTAssertEqual(records.last, ["kind": "focus", "focused": false])
    }

    func testRowsChangedBetweenKeysTakeTheHover() throws {
        let screen = try super.open("""
        state amount = ""
        VStack(spacing: 0, alignment: .leading) {
            KeyEntry(text: amount, selection: [0, 0]).frame(width: 200, height: 40)
                .onChange { if newValue.kind == "insert" { amount = amount + newValue.text } }
            List {
                for name in amount == "" ? ["a", "x"] : ["b", "c"] key name {
                    Rect().frame(width: 200, height: 40).onHover { emit("hover", name, hovering) }
                }
            }.frame(width: 200, height: 80)
        }
        """)
        let session = try focused(screen, at: CGPoint(x: 30, y: 10))
        screen.move(CGPoint(x: 30, y: 60), held: false)
        pass(screen, 0)
        XCTAssertEqual(events, ["hover a true"])
        type(screen, "12", session)
        pass(screen, 0)
        XCTAssertEqual(events, ["hover a true", "hover a false", "hover b true"])
    }

    func testTheInputMethodGetsNoText() throws {
        let screen = try entry(), session = try focused(screen)
        var seen: [String] = []
        screen.onFieldSync = { field, _ in seen.append(field?.edit.text ?? "none") }
        screen.edit(1, session: session, range: nil, text: "に", selected: nil)
        screen.edit(2, session: session, range: nil, text: "", selected: nil)
        screen.edit(3, session: session, range: 0..<2, text: "", selected: nil)
        screen.edit(0, session: session, range: nil, text: "", selected: nil)
        screen.edit(0, session: session + 1, range: nil, text: "9", selected: nil)
        XCTAssertTrue(screen.imeSetComposingText("9", cursor: 1, session: UInt64(session)))
        XCTAssertFalse(screen.imeSetComposingRegion(start: 0, end: 1, session: UInt64(session)))
        XCTAssertEqual(records, [])
        XCTAssertNil(screen.index(session, inside))
        XCTAssertEqual(screen.caret(session, 0..<0), CGRect(x: 0, y: 40, width: 200, height: 40))
        XCTAssertEqual(screen.fieldFrame(session), CGRect(x: 0, y: 40, width: 200, height: 40))
        XCTAssertNil(screen.fieldFrame(session + 1))
        XCTAssertTrue(screen.imeCommitText("9", cursor: 1, session: UInt64(session)))
        XCTAssertTrue(screen.imeDeleteSurrounding(before: 1, after: 0, codePoints: false, session: UInt64(session)))
        XCTAssertTrue(screen.imePerformAction(103, session: UInt64(session)))
        XCTAssertTrue(screen.imePerformAction(4, session: UInt64(session)))
        XCTAssertEqual(records, [["kind": "insert", "text": "9"], command("deleteBackward"), command("left")])
        XCTAssertEqual(submitted, ["12.5"])
        XCTAssertEqual(Set(seen), [""])
    }

    func testAScreenReaderGetsATextFieldAndSetsItsValue() throws {
        let screen = try entry()
        let shown = try node(screen)
        XCTAssertEqual([shown.label, shown.value, shown.help], ["Amount", "12.5", "12.5 coins"])
        XCTAssertEqual(shown.role, .field)
        XCTAssertEqual(shown.allowed, [.focus, .edit, .reveal, .select])
        XCTAssertFalse(shown.focused)
        screen.perform(shown, .edit, value: .nan, text: "7")
        XCTAssertEqual(records, [["kind": "set", "text": "7"]])
        screen.perform(shown, .focus, value: .nan, text: "")
        XCTAssertEqual(records, [["kind": "set", "text": "7"], ["kind": "focus", "focused": true]])
        XCTAssertTrue(try node(screen).focused)
        let locked = try node(entry(modifiers: ".disabled(true)"))
        XCTAssertFalse(locked.enabled)
        XCTAssertEqual(locked.allowed, [.reveal])
        XCTAssertNil(try entry(modifiers: ".accessibility(role: \"sensitive\")").accessNodes().first { $0.element.kind == .keyEntry })
    }

    func testAReaderSelectsCharactersInTheDocument() throws {
        let screen = try entry(text: "1🙂34.5", selection: [2, 4])
        XCTAssertNil(try node(screen).text?.selection)
        _ = try focused(screen)
        let amount = try node(screen)
        XCTAssertEqual(amount.text?.runs.runs.map(\.characters), [[1, 4, 1, 1, 1, 1]])
        XCTAssertEqual(amount.text?.selection?.anchor.character, 2)
        XCTAssertEqual(amount.text?.selection?.caret.character, 4)
        screen.perform(amount, .select, value: .nan, text: "0 2 0 0")
        screen.key("c", modifiers: 16)
        XCTAssertEqual(copied, ["1🙂"])
        try screen.perform(node(screen), .select, value: .nan, text: "0 3 0 3")
        pass(screen, 0)
        XCTAssertEqual(records, [["kind": "select", "start": 0, "end": 2], ["kind": "select", "start": 3, "end": 3]])
        XCTAssertEqual(try node(screen).text?.selection?.anchor.character, 3)
        XCTAssertEqual(try node(screen).text?.selection?.caret.character, 3)
    }

    func testAProtectedEntryGivesNoTextOrSelection() throws {
        for inherited in [false, true] {
            let screen = try entry(text: "1234", selection: [0, 2], modifiers: inherited ? "" : ".secure()")
            screen.isSecret = inherited
            _ = try focused(screen)
            let hidden = try node(screen)
            XCTAssertEqual(hidden.role, .secret)
            XCTAssertEqual([hidden.value, hidden.help], ["", ""])
            XCTAssertNil(hidden.text)
            XCTAssertFalse(hidden.allowed.contains(.select))
            screen.perform(hidden, .select, value: .nan, text: "0 0 0 1")
            screen.key("c", modifiers: 16)
            screen.key("x", modifiers: 16)
            XCTAssertEqual(copied, [])
            XCTAssertEqual(records, [])
        }
    }

    func testBrokenSelectionsStayInsideTheText() throws {
        for (selection, expected) in [("[]", ""), ("nil", ""), ("[\"a\", 2]", ""), ("[-5, 2]", "12"), ("[3, 900]", "5"), ("[900, -900]", "12.5"), ("[2]", "")] {
            let screen = try open("KeyEntry(text: \"12.5\", selection: \(selection)).frame(width: 200, height: 120).id(\"entry\").onChange { emit(\"edit\", newValue) }")
            _ = try focused(screen)
            XCTAssertEqual(try KeyEntry(node(screen).element).selected, expected, selection)
        }
    }

    func testTheEntryTakesNoEditMenu() throws {
        let screen = try entry()
        screen.down(inside, button: 1, clicks: 1, modifiers: 0)
        XCTAssertNil(screen.openMenu)
        XCTAssertEqual(records, [])
    }
}
