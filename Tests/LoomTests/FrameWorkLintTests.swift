@testable import LoomCompiler
import LoomCore
import XCTest

final class FrameWorkLintTests: XCTestCase {
    private func findings(_ source: String, prelude: String = "", modules: [String: String] = [:]) throws -> [CompileError] {
        var found: [CompileError] = []
        _ = try LoomCompiler.compile(source, prelude: LoomCompiler.PreparedPrelude(prelude), libraries: LoomLibraries(), trust: .app, resources: nil,
                                     modules: { path, _ in LoomModuleSource(id: path, text: try XCTUnwrap(modules[path])) },
                                     theme: nil, reviewed: true, warnings: { found.append($0) }, localizationReferences: nil)
        return found.filter { $0.message.contains("runs again on every") }
    }

    private func scrolled(_ body: String, _ declarations: String = "") -> String {
        "state items = []\nstate y = 0\n\(declarations)\nScrollView(offset: $y) {\n\(body)\n}"
    }

    func testAListSortedNextToTheScrollOffsetIsReportedWithItsLet() throws {
        let found = try findings(scrolled(#"Text("\(count(sortBy(items, r => r.date))) \(y)")"#))
        XCTAssertEqual(found.map(\.line), [5])
        XCTAssertEqual(found.map(\.strict), [false])
        let message = try XCTUnwrap(found.first).message
        XCTAssertTrue(message.hasPrefix("This sort runs again on every step of the scroll, because the same expression reads y: the longer the list, the less of the frame is left for drawing."), message)
        XCTAssertTrue(message.contains("let sorted = sortBy(items, r => r.date)"), message)
    }

    func testTheSuggestedLetSilencesTheWarning() throws {
        XCTAssertEqual(try findings(scrolled("let sorted = sortBy(items, r => r.date)\n" + #"Text("\(count(sorted)) \(y)")"#)).count, 0)
    }

    func testFilteringGroupingAndJoiningAreReported() throws {
        XCTAssertEqual(try findings(scrolled(#"Text("a").offset(y: y * count(filter(items, r => r.pinned)))"#)).count, 1)
        XCTAssertEqual(try findings(scrolled(#"Text("\(count(groupBy(items, r => r.day))) \(y)")"#)).count, 1)
        XCTAssertEqual(try findings(scrolled(#"Text("\(join(items, ", ")) \(y)")"#)).count, 1)
        XCTAssertEqual(try findings(scrolled(#"Text("\(join(sort(items), ", ")) \(y)")"#)).count, 1)
    }

    func testAPlainExpressionNextToAScrollingOneIsNotReported() throws {
        XCTAssertEqual(try findings(scrolled(#"Text(join(items, ", ")).opacity(y > 40 ? 1 : 0.5).offset(y: y / 2)"#)).count, 0)
        XCTAssertEqual(try findings(scrolled("for r in slice(sortBy(items, r => r.date), 0, 20) { Text(r.name).opacity(y > 4 ? 1 : 0) }")).count, 0)
    }

    func testAShortRunningTextIsNotReported() throws {
        XCTAssertEqual(try findings(scrolled(#"Text("\(round(y)) of \(count(items)), \(formatDate(1700000000, "time"))")"#)).count, 0)
    }

    func testListsOfTheDocumentAreNotReported() throws {
        XCTAssertEqual(try findings(scrolled(#"Text("\(join(["a", "b"], ", ")) \(count(filter(range(12), i => i > 3))) \(y)")"#)).count, 0)
        XCTAssertEqual(try findings(scrolled(#"Text("\(join(names, ", ")) \(y)")"#, #"state names = ["a", "b"]"#)).count, 0)
        XCTAssertEqual(try findings(scrolled(#"Text("\(listed(["a", "b"])) \(y)")"#, #"func listed(names) = join(names, ", ")"#)).count, 0)
        XCTAssertEqual(try findings(scrolled(#"Text("\(listed(items)) \(y)")"#, #"func listed(names) = join(names, ", ")"#)).count, 1)
        XCTAssertEqual(try findings(scrolled("Text(\"\\(join(names, \", \")) \\(y)\")\nButton(\"a\") { names = items }", #"state names = ["a", "b"]"#)).count, 1)
    }

    func testAStepOfTheOffsetShieldsWhatReadsItFromALet() throws {
        XCTAssertEqual(try findings(scrolled("let page = floor(y / 200)\n" + #"Text("\(page) \(count(filter(items, r => r.page == page)))")"#)).count, 0)
        XCTAssertEqual(try findings(scrolled("let page = floor(y / 200)\n" + #"Text("\(page) \(count(filter(items, r => r.pinned)))")"#)).count, 0)
        XCTAssertEqual(try findings(scrolled("let past = y > 200\n" + #"Text("\(count(filter(items, r => r.shown == past)))")"#)).count, 0)
        XCTAssertEqual(try findings(scrolled("let half = y / 2\n" + #"Text("\(half) \(count(filter(items, r => r.pinned)))")"#)).map(\.line), [6])
    }

    func testAStepInsideTheWorkIsNamedInTheMessage() throws {
        let found = try findings(scrolled(#"Text("\(count(filter(items, r => r.page == floor(y / 200))))")"#))
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found.first?.message.hasSuffix("let step = floor(y / 200). If it is right here, end the line with // allow frame-work: and the reason") == true, found.first?.message ?? "")
    }

    func testWorkWhoseResultDiffersOnEveryStepIsNotReported() throws {
        XCTAssertEqual(try findings(scrolled(#"Text("\(count(filter(items, r => r.top > y)))")"#)).count, 0)
        XCTAssertEqual(try findings(scrolled(#"Text(join(map(items, r => "\(r.name) \(y)"), ", "))"#)).count, 0)
    }

    func testWorkUnderAConditionOfTheOffsetIsNotReported() throws {
        XCTAssertEqual(try findings(scrolled(#"Text("\(y > 100 ? join(items, ", ") : "")")"#)).count, 0)
        XCTAssertEqual(try findings(scrolled(#"Text(y > 100 ? "\(join(items, ", ")) \(y)" : "")"#)).count, 0)
        XCTAssertEqual(try findings(scrolled(#"Text(y < 0 && count(filter(items, r => r.pinned)) > 0 ? "a" : "b")"#)).count, 0)
    }

    func testWorkInAFunctionIsReportedWhereTheViewCanMoveIt() throws {
        let called = try findings(scrolled(#"Text("\(count(newest(items))) \(y)")"#, "func newest(list) = sortBy(list, r => r.date)"))
        XCTAssertEqual(called.map(\.line), [5])
        XCTAssertTrue(called.first?.message.contains("let sorted = newest(items)") == true, called.first?.message ?? "")
        let inside = try findings(scrolled("Text(headline())", #"func headline() = "\(count(sortBy(items, r => r.date))) \(y)""#))
        XCTAssertEqual(inside.map(\.line), [3])
        XCTAssertTrue(inside.first?.message.contains("pass it to headline(): let sorted = sortBy(items, r => r.date)") == true, inside.first?.message ?? "")
    }

    func testAComponentParameterCarriesTheOffsetAndTheWork() throws {
        let component = #"component Header(title, y) { Text("\(title) \(y)") }"#
        XCTAssertEqual(try findings(scrolled(#"Header(title: join(items, ", "), y: y)"#, component)).map(\.line), [5])
        XCTAssertEqual(try findings(scrolled(#"Header(title: join(items, ", "), y: 0)"#, component)).count, 0)
    }

    func testAModuleIsReportedInItsOwnFile() throws {
        let module = "export component Header(items, y) {\n    Text(\"\\(join(items, \", \")) \\(y)\")\n}"
        let found = try findings("import h from \"./header.loom\"\n" + scrolled("h.Header(items: items, y: y)"), modules: ["./header.loom": module])
        XCTAssertEqual(found.map(\.line), [2])
        XCTAssertEqual(found.first?.file, "./header.loom")
        let allowed = module.replacingOccurrences(of: "\")\n}", with: "\") // allow frame-work: two names at most\n}")
        XCTAssertEqual(try findings("import h from \"./header.loom\"\n" + scrolled("h.Header(items: items, y: y)"), modules: ["./header.loom": allowed]).count, 0)
    }

    func testAComponentOfTheHostIsNotReported() throws {
        let prelude = #"component Header(items, y) { Text("\(join(items, ", ")) \(y)") }"#
        XCTAssertEqual(try findings(scrolled("Header(items: items, y: y)"), prelude: prelude).count, 0)
    }

    func testOnlyTheFieldsThatScrollCountInAGeometryRecord() throws {
        func source(_ field: String) -> String {
            "state items = []\nstate g = [:]\nScrollView {\nText(\"\\(count(filter(items, r => r.pinned))) \\(g.\(field))\")\n}.geometry($g)"
        }
        for field in ["x", "y", "fromBottom", "fromTrailing"] { XCTAssertEqual(try findings(source(field)).count, 1, field) }
        for field in ["width", "height", "contentHeight"] { XCTAssertEqual(try findings(source(field)).count, 0, field) }
        XCTAssertEqual(try findings(source("y").replacingOccurrences(of: "ScrollView {", with: "VStack {")).count, 0)
    }

    func testAGestureThatMovesAValueIsReported() throws {
        func source(_ block: String) -> String {
            "state items = []\nstate drag = 0\nVStack { Text(\"\\(count(filter(items, r => r.pinned))) \\(drag)\") }.onDrag { \(block) }"
        }
        XCTAssertEqual(try findings(source("drag = dx")).map(\.line), [3])
        XCTAssertEqual(try findings(source("drag = ended ? 0 : dx")).count, 1)
        XCTAssertEqual(try findings(source("if ended { drag = 0 } else { drag = dx * 0.5 }")).count, 1)
        XCTAssertTrue(try XCTUnwrap(findings(source("drag = dx")).first).message.contains("every step of the gesture"))
    }

    func testAGestureThatOnlySetsAResultIsNotReported() throws {
        func source(_ block: String) -> String {
            "state items = []\nstate drag = 0\nVStack { Text(\"\\(count(filter(items, r => r.pinned))) \\(drag)\") }.onDrag { \(block) }"
        }
        XCTAssertEqual(try findings(source("if ended { drag = dx }")).count, 0)
        XCTAssertEqual(try findings(source("drag = dx > 40")).count, 0)
        XCTAssertEqual(try findings(source("drag = floor(dx / 40)")).count, 0)
        XCTAssertEqual(try findings(source("if began { drag = x }")).count, 0)
    }

    func testAValueThatEveryFrameMovesIsReported() throws {
        let source = "state items = []\nstate t = 0.0\non tick(dt) { t = t + dt }\nVStack { Text(\"\\(count(filter(items, r => r.pinned))) \\(t)\") }"
        let found = try findings(source)
        XCTAssertEqual(found.map(\.line), [4])
        XCTAssertTrue(found.first?.message.contains("runs again on every frame") == true)
        XCTAssertEqual(try findings(source.replacingOccurrences(of: "tick(dt)", with: "advance(dt)")).count, 0)
    }

    func testAListThatTheFrameItselfChangesIsNotReported() throws {
        func source(_ tick: String) -> String {
            "state items = []\nstate live = []\nstate t = 0.0\non tick(dt) { t = t + dt\n\(tick) }\nfunc advance() { live = map(live, r => r) }\nVStack { Text(\"\\(count(filter(live, r => r.pinned))) \\(t)\") }"
        }
        XCTAssertEqual(try findings(source("")).map(\.line), [7])
        XCTAssertEqual(try findings(source("live = map(live, r => r)")).count, 0)
        XCTAssertEqual(try findings(source("advance()")).count, 0)
        XCTAssertEqual(try findings(source("live = filter(live, r => t < r.end)")).count, 0)
        XCTAssertEqual(try findings(source("live = filter(items, r => r.pinned)")).map(\.line), [5])
        XCTAssertEqual(try findings(source("live = filter(items, r => r.end > dt)")).count, 0)
    }

    func testAnActionThatRunsOnEveryStepIsReported() throws {
        func source(_ change: String) -> String {
            "state items = []\nstate seen = []\nstate y = 0\nScrollView(offset: $y) { Text(\"a\") }\(change)"
        }
        let found = try findings(source(".onChange { seen = filter(items, r => r.top < y) }"))
        XCTAssertEqual(found.map(\.line), [4])
        XCTAssertTrue(found.first?.message.contains(".onChange(of: floor(y / 40)) { … }") == true, found.first?.message ?? "")
        XCTAssertEqual(try findings(source(".onChange(of: y) { seen = filter(items, r => r.top < y) }")).count, 1)
        XCTAssertEqual(try findings(source(".onChange(of: [y, 1]) { let near = filter(items, r => r.top < y)\nseen = near }")).count, 1)
        XCTAssertEqual(try findings(source(".onChange(of: floor(y / 40)) { seen = filter(items, r => r.top < y) }")).count, 0)
        XCTAssertEqual(try findings(source(".onTap { seen = filter(items, r => r.top < y) }")).count, 0)
    }

    func testAnActionReachesTheFunctionsItCalls() throws {
        let source = """
        state items = []
        state seen = []
        state y = 0
        func visible() = map(filter(range(count(items)), i => i * 40 > y), i => items[i].key)
        func scrolled() {
            let now = visible()
            seen = now
        }
        ScrollView(offset: $y) { Text("a") }.onChange { scrolled() }
        """
        XCTAssertEqual(try findings(source).map(\.line), [6])
    }

    func testWorkThatAnActionMayDoOnceIsNotReported() throws {
        func source(_ block: String) -> String {
            "state items = []\nstate seen = []\nstate y = 0\nScrollView(offset: $y) { Text(\"a\") }.onChange { \(block) }"
        }
        XCTAssertEqual(try findings(source("if y > 400 { seen = filter(items, r => r.pinned) }")).count, 0)
        XCTAssertEqual(try findings(source("if y < 400 { return }\nseen = filter(items, r => r.pinned)")).count, 0)
        XCTAssertEqual(try findings(source("seen = y > 400 ? filter(items, r => r.pinned) : []")).count, 0)
        XCTAssertEqual(try findings(source("after(1) { seen = filter(items, r => r.pinned) }")).count, 0)
    }

    func testAPlaceIsAllowedOnlyWithAReason() throws {
        let line = #"Text("\(join(items, ", ")) \(y)")"#
        XCTAssertEqual(try findings(scrolled(line + " // allow frame-work: three names at most")).count, 0)
        XCTAssertEqual(try findings(scrolled(line + " // allow frame-work:")).count, 1)
        XCTAssertEqual(try findings(scrolled(line + " // allow frame-work")).count, 1)
        XCTAssertEqual(try findings(scrolled(line + " // allow other: three names at most")).count, 1)
        XCTAssertEqual(try findings(scrolled("// allow frame-work: three names at most\n" + line)).count, 1)
    }

    func testAnOrdinaryCompileDoesNotCheck() throws {
        var found: [CompileError] = []
        let source = scrolled(#"Text("\(count(sortBy(items, r => r.date))) \(y)")"#)
        _ = try LoomCompiler.compile(source, warnings: { found.append($0) })
        XCTAssertEqual(found.map(\.message), [])
        XCTAssertEqual(try findings(source).count, 1)
    }

    func testTheCheckedDocumentIsTheSameDocument() throws {
        let source = scrolled(#"Text("\(count(sortBy(items, r => r.date))) \(y)")"#)
        let checked = try LoomCompiler.compile(source, prelude: LoomCompiler.PreparedPrelude(""), libraries: LoomLibraries(), trust: .app, resources: nil, modules: nil,
                                               theme: nil, reviewed: true, warnings: { _ in }, localizationReferences: nil)
        XCTAssertEqual(checked.encoded(), try LoomCompiler.compile(source, prelude: "").encoded())
    }

    func testTheWorkOfTheCheckGrowsWithTheDocument() throws {
        var source = "state items = []\nstate y = 0\nfunc f0(a) = \"\\(a)\"\n"
        for i in 1...60 { source += "func f\(i)(a) = f\(i - 1)(a) + f\(i - 1)(a)\n" }
        source += "component C0(a) { Text(\"\\(a) \\(y)\") }\n"
        for i in 1...20 { source += "component C\(i)(a) { let b = \"\\(a)\\(a)\"; C\(i - 1)(a: b) }\n" }
        source += "ScrollView(offset: $y) { C20(a: join(items, \", \")); Text(f60(\"\\(join(items, \", \")) \\(y)\")) }"
        let start = Date()
        _ = try findings(source)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }
}
