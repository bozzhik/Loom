import LoomCore

typealias KeyEntry = LoomKeyEntry

extension LoomKeyEntry {
    init(_ e: Element) { self.init(text: e.style.text, markers: e.style.markers) }

    static func holds(_ e: Element) -> Bool { e.kind == .keyEntry }
}
