import LoomCore

final class DocumentReview {
    struct Value {
        let expression: ExprAST
        let scope: Scope
        let index: Int32
    }

    struct Block {
        let statements: [StmtAST]
        let scope: Scope
    }

    let texts: [String]
    private(set) var values: [Value] = []
    private var lets: [ObjectIdentifier: [String: ExprAST]] = [:]
    private(set) var blocks: [Int32: Block] = [:]
    private var scopes: [Scope] = []

    init(texts: [String]) { self.texts = texts }

    func note(_ expression: ExprAST, _ scope: Scope, _ value: PropValue) {
        guard case let .expr(index) = value else { return }
        values.append(Value(expression: expression, scope: scope, index: index))
    }

    func note(let name: String, _ expression: ExprAST, _ scope: Scope) {
        scopes.append(scope)
        let known = lets[ObjectIdentifier(scope)]?[name] != nil
        lets[ObjectIdentifier(scope), default: [:]][name] = known ? .literal(.null) : expression
    }

    func value(of name: String, in scope: Scope) -> ExprAST? { lets[ObjectIdentifier(scope)]?[name] }

    func note(_ statements: [StmtAST], _ scope: Scope, action: Int32) {
        if blocks[action] == nil { blocks[action] = Block(statements: statements, scope: scope) }
    }

    func allows(_ check: String, line: Int, module: Int) -> Bool {
        guard texts.indices.contains(module), line > 0 else { return false }
        let lines = texts[module].split(separator: "\n", maxSplits: line, omittingEmptySubsequences: false)
        guard line <= lines.count, let marker = Self.end(of: "// allow " + check + ":", in: lines[line - 1]) else { return false }
        return lines[line - 1][marker...].contains { !$0.isWhitespace }
    }

    private static func end(of marker: String, in line: Substring) -> Substring.Index? {
        var start = line.startIndex
        while let slash = line[start...].firstIndex(of: "/") {
            if line[slash...].hasPrefix(marker) { return line.index(slash, offsetBy: marker.count) }
            start = line.index(after: slash)
        }
        return nil
    }
}

extension Codegen {
    mutating func reviewDocument(_ handlers: [Handler]) {
        guard let review else { return }
        reviewFrameWork(review, handlers)
    }

    mutating func advise(_ check: String, _ message: String, at loc: Location, module: Int) {
        let importedFile = module == 0 ? nil : modules?.sources[module]
        guard loc.offset < LoomCompiler.preludeBase || importedFile != nil, review?.allows(check, line: loc.line, module: module) != true,
              lintedInput.insert(ThemeLintSite(module: module, offset: loc.offset, name: check)).inserted else { return }
        var warning = error(message + ". If it is right here, end the line with // allow \(check): and the reason", loc)
        warning.file = importedFile
        warnings.append(warning)
    }
}
