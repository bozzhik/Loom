import LoomCore

struct FrameWork {
    enum Moment {
        case scroll, gesture, frame

        var phrase: String {
            switch self {
            case .scroll: return "step of the scroll"
            case .gesture: return "step of the gesture"
            case .frame: return "frame"
            }
        }
    }

    static func scrolls(_ field: String) -> Bool { ["x", "y", "fromBottom", "fromTrailing"].contains(field) }

    private static func movement(_ key: PropKey) -> Set<String>? {
        switch key {
        case .onDrag: return ["dx", "dy", "vx", "vy"]
        case .onMagnify: return ["magnification"]
        case .onRotate: return ["degrees"]
        case .onScroll: return ["dx", "dy"]
        default: return nil
        }
    }

    private static func isArithmetic(_ builtin: Builtin) -> Bool {
        switch builtin {
        case .min, .max, .abs, .clamp, .sin, .cos, .tan, .atan2, .pow, .sqrt, .log: return true
        default: return false
        }
    }

    var slots: [String: Moment] = [:]
    var blocks: [(action: Int32, moment: Moment)] = []
    var watched: [(value: Int32, action: Int32)] = []

    init(_ review: DocumentReview, nodes: [Node], handlers: [Handler], names: [String: Int32]) {
        var scrolled: Set<Int> = []
        for node in nodes {
            var tracked = false
            var change: Int32?
            var watchedValue: Int32?
            for prop in node.props {
                switch (prop.key, prop.value) {
                case let (.scrollBinding, .constant(slot)), let (.geometryBinding, .constant(slot)):
                    guard node.kind.isScroll, let slot = slot.asInt else { continue }
                    scrolled.insert(slot)
                    tracked = true
                case let (.onChange, .action(action)): change = action
                case let (.changeOf, .expr(value)): watchedValue = value
                case let (.onChangeOf, .action(action)):
                    if let watchedValue { watched.append((watchedValue, action)) }
                case let (key, .action(action)):
                    guard let moving = Self.movement(key), let block = review.blocks[action] else { continue }
                    follow(block.statements, moving: moving, moment: .gesture, block.scope)
                    blocks.append((action, .gesture))
                default: continue
                }
            }
            if tracked, let change { blocks.append((change, .scroll)) }
        }
        for handler in handlers where handler.name == "tick" {
            guard let block = review.blocks[handler.action] else { continue }
            follow(block.statements, moving: Set(block.scope.locals.keys), moment: .frame, block.scope)
            blocks.append((handler.action, .frame))
        }
        if !scrolled.isEmpty { for (name, slot) in names where scrolled.contains(Int(slot)) { slots[name] = .scroll } }
    }

    private mutating func follow(_ statements: [StmtAST], moving: Set<String>, moment: Moment, _ scope: Scope) {
        var moving = moving
        for statement in statements {
            switch statement {
            case let .local(name, value, _, _, _):
                if Self.moves(value, moving) { moving.insert(name) } else { moving.remove(name) }
            case let .assign(name, value, _):
                if !moving.contains(name), Self.moves(value, moving), let slot = Self.slotName(.ident(name, Location(line: 0, column: 0)), scope) { slots[slot] = moment }
            case let .compound(name, op, value, _) where op == .add || op == .sub:
                if !moving.contains(name), Self.moves(value, moving), let slot = Self.slotName(.ident(name, Location(line: 0, column: 0)), scope) { slots[slot] = moment }
            case let .animate(_, body):
                follow(body, moving: moving, moment: moment, scope)
            case let .ifElse(condition, then, otherwise):
                let runs = Self.branches(condition)
                if runs.then { follow(then, moving: moving, moment: moment, scope) }
                if runs.otherwise { follow(otherwise, moving: moving, moment: moment, scope) }
            default:
                continue
            }
        }
    }

    static func branches(_ condition: ExprAST) -> (then: Bool, otherwise: Bool) {
        switch condition {
        case .ident("ended", _), .ident("began", _): return (false, true)
        case .unary(.not, .ident("ended", _)): return (true, false)
        default: return (true, true)
        }
    }

    private static func moves(_ e: ExprAST, _ moving: Set<String>) -> Bool {
        switch e {
        case let .ident(name, _): return moving.contains(name)
        case let .list(values): return values.contains { moves($0, moving) }
        case let .record(fields): return fields.contains { moves($0.1, moving) }
        case let .unary(.neg, value): return moves(value, moving)
        case let .binary(op, a, b): return [.add, .sub, .mul, .div].contains(op) && (moves(a, moving) || moves(b, moving))
        case let .ternary(_, a, b): return moves(a, moving) || moves(b, moving)
        case let .call(name, args, _): return Builtin.named(name).map(isArithmetic) == true && args.contains { moves($0, moving) }
        default: return false
        }
    }

    private static func slotName(_ target: ExprAST, _ scope: Scope) -> String? {
        var target = target, scope = scope
        for _ in 0..<Parser.maxDepth {
            switch target {
            case let .binding(name, _), let .ident(name, _):
                var at: Scope? = scope
                while let level = at, level.params[name] == nil {
                    if level.locals[name] != nil { return nil }
                    at = level.parent
                }
                guard let (value, origin) = at?.params[name] else { return scope.module == 0 ? name : nil }
                (target, scope) = (value, origin)
            default:
                return nil
            }
        }
        return nil
    }
}

struct FrameReading {
    var frame: String?
    var varies = false
    var levels: UInt64 = 0
    var pure = true
    var heavy: FrameSite?
    var step: ExprAST?
    var short = false

    var movable: Bool { frame == nil && levels == 0 && pure }

    mutating func join(_ other: FrameReading) {
        frame = frame ?? other.frame
        varies = varies || other.varies
        levels |= other.levels
        pure = pure && other.pure
        heavy = heavy ?? other.heavy
        step = step ?? other.step
    }
}

struct FrameSite {
    let expression: ExprAST
    let work: String
    let loc: Location
    let module: Int
    var function: String?
    var step: ExprAST?
}

struct FrameWorkScan {
    private static func work(_ op: EachOp) -> String? {
        switch op {
        case .filter: return "filter"
        case .sortBy: return "sort"
        case .groupBy: return "group"
        default: return nil
        }
    }

    private static func work(_ builtin: Builtin) -> String? {
        switch builtin {
        case .sort: return "sort"
        case .filterEq: return "filter"
        case .join: return "join"
        default: return nil
        }
    }

    private static func isVolatile(_ builtin: Builtin) -> Bool { builtin == .random || builtin == .uuid }

    private static func key(_ symbol: String, _ arguments: [UInt8]) -> String {
        var key = symbol + "("
        for argument in arguments { key.unicodeScalars.append(Unicode.Scalar(65 + argument)) }
        return key
    }

    let gen: Codegen
    let review: DocumentReview
    let work: FrameWork
    let written: Set<Int32>
    private var restless: Set<String> = []
    private var names: [ObjectIdentifier: [String: FrameReading]] = [:]
    private var calls: [String: (reading: FrameReading, found: [FrameSite])] = [:]
    private var found: [FrameSite] = []
    private var function: String?
    private var frames: [Int32: String] = [:]
    private var costs: [String: String?] = [:]

    init(gen: Codegen, review: DocumentReview, work: FrameWork) {
        self.gen = gen
        self.review = review
        self.work = work
        written = Codegen.writtenSlots(gen.actions)
        var visited: Set<String> = []
        for (action, _) in work.blocks {
            if let block = review.blocks[action] { collectWrites(block.statements, module: block.scope.module, &visited) }
        }
    }

    private mutating func collectWrites(_ statements: [StmtAST], module: Int, _ visited: inout Set<String>) {
        for statement in statements {
            switch statement {
            case let .assign(name, _, _), let .compound(name, _, _, _), let .append(name, _, _), let .remove(name, _, _), let .setField(name, _, _, _, _), let .setIndex(name, _, _, _), let .toggle(name, _):
                if module == 0 { restless.insert(name) }
            case let .animate(_, body), let .forEach(_, _, _, body, _): collectWrites(body, module: module, &visited)
            case let .ifElse(condition, then, otherwise):
                let runs = FrameWork.branches(condition)
                if runs.then { collectWrites(then, module: module, &visited) }
                if runs.otherwise { collectWrites(otherwise, module: module, &visited) }
            case let .callAction(name, _, _):
                let symbol = gen.modules?.symbol(name, module: module) ?? name
                guard let function = gen.file.actionFunctions[symbol], visited.insert(symbol).inserted else { continue }
                collectWrites(function.body, module: gen.modules?.origins[symbol] ?? 0, &visited)
            default: continue
            }
        }
    }

    private func changes(_ e: ExprAST, _ steady: Set<String>, _ scope: Scope, _ visited: inout Set<String>) -> Bool {
        switch e {
        case .literal, .enumCase: return false
        case .awaitCall: return true
        case let .ident(name, _), let .binding(name, _):
            if steady.contains(name) { return false }
            return scope.module != 0 || gen.slots[name] == nil || work.slots[name] != nil || restless.contains(name)
        case let .field(value, _, _), let .unary(_, value): return changes(value, steady, scope, &visited)
        case let .lambda(params, body, _): return changes(body, steady.union(params), scope, &visited)
        case let .interpolation(parts), let .list(parts): return parts.contains { changes($0, steady, scope, &visited) }
        case let .record(fields): return fields.contains { changes($0.1, steady, scope, &visited) }
        case let .index(a, b), let .binary(_, a, b): return changes(a, steady, scope, &visited) || changes(b, steady, scope, &visited)
        case let .ternary(a, b, c): return [a, b, c].contains { changes($0, steady, scope, &visited) }
        case let .call(name, args, _):
            if args.contains(where: { changes($0, steady, scope, &visited) }) { return true }
            let symbol = gen.modules?.symbol(name, module: scope.module) ?? name
            guard let function = gen.pureDeclaration(symbol) else { return Builtin.named(name).map(Self.isVolatile) ?? (EachOp.named(name) == nil) }
            guard visited.insert(symbol).inserted else { return false }
            let origin = Scope(parent: nil, module: gen.modules?.origins[symbol] ?? 0)
            var known = Set(function.params)
            for binding in gen.file.funcBindings[symbol] ?? [] {
                if changes(binding.value, known, origin, &visited) { return true }
                known.insert(binding.name)
            }
            return changes(function.body, known, origin, &visited)
        }
    }

    mutating func scan() -> [(site: FrameSite, frame: String)] {
        var out: [(site: FrameSite, frame: String)] = []
        let slots = Set(work.slots.keys.compactMap { gen.slots[$0] }.map(Int.init))
        guard !slots.isEmpty else { return [] }
        for value in review.values {
            let compiled = gen.exprs[Int(value.index)]
            guard compiled.usesLocals || compiled.code.contains(where: Self.reachesFurther) || slots.contains(where: { compiled.deps.contains($0) }) else { continue }
            found = []
            let reading = read(value.expression, value.scope, [:], 0)
            if let frame = reading.frame { out += found.map { ($0, frame) } }
            if reading.varies, let frame = reading.frame { frames[value.index] = frame }
        }
        return out
    }

    private static func reachesFurther(_ instruction: Instr) -> Bool {
        switch instruction {
        case .apply, .each: return true
        default: return false
        }
    }

    mutating func scanBlocks() -> [(site: FrameSite, moment: FrameWork.Moment, frame: String?)] {
        var out: [(site: FrameSite, moment: FrameWork.Moment, frame: String?)] = []
        let watched = work.watched.compactMap { pair in frames[pair.value].map { (pair.action, work.slots[$0] ?? .frame, Optional($0)) } }
        for (action, moment, frame) in work.blocks.map({ ($0.action, $0.moment, nil) }) + watched {
            guard let block = review.blocks[action] else { continue }
            var visited: Set<String> = []
            guard let site = first(in: block.statements, block.scope, [:], &visited) else { continue }
            var reached: Set<String> = []
            if moment != .scroll, changes(site.expression, [], block.scope, &reached) { continue }
            out.append((site, moment, frame))
        }
        return out
    }

    private mutating func first(in statements: [StmtAST], _ scope: Scope, _ outer: [String: Bool], _ visited: inout Set<String>) -> FrameSite? {
        var short = outer
        for statement in statements {
            var values: [ExprAST] = []
            switch statement {
            case let .local(name, value, _, _, _):
                values = [value]
                if let site = costly(values, scope, short, 0) { return site }
                short[name] = bounded(value, scope, short, 0)
                continue
            case let .assign(_, value, _), let .compound(_, _, value, _), let .append(_, value, _), let .remove(_, value, _): values = [value]
            case let .setField(_, index, _, value, _): values = [index, value].compactMap { $0 }
            case let .setIndex(_, index, value, _): values = [index, value]
            case let .emit(_, args), let .host(_, args, _): values = args
            case let .forEach(_, _, items, _, _): values = [items]
            case let .animate(_, body):
                if let site = first(in: body, scope, short, &visited) { return site }
            case let .callAction(name, args, _):
                if let site = costly(args, scope, short, 0) { return site }
                let symbol = gen.modules?.symbol(name, module: scope.module) ?? name
                guard let function = gen.file.actionFunctions[symbol], !function.isAsync, visited.insert(symbol).inserted else { continue }
                var inner: [String: Bool] = [:]
                for (index, parameter) in function.params.enumerated() { inner[parameter] = index < args.count && bounded(args[index], scope, short, 0) }
                if let site = first(in: function.body, Scope(parent: nil, module: gen.modules?.origins[symbol] ?? 0), inner, &visited) { return site }
            case let .ifElse(condition, then, otherwise):
                if let site = costly([condition], scope, short, 0) { return site }
                if Self.leaves(then) || Self.leaves(otherwise) { return nil }
            case .returnStmt, .awaitStmt, .tryCatch: return nil
            case .toggle, .timer, .cancelTimer: continue
            }
            if let site = costly(values, scope, short, 0) { return site }
        }
        return nil
    }

    private static func leaves(_ statements: [StmtAST]) -> Bool {
        statements.contains { statement in
            switch statement {
            case .returnStmt, .awaitStmt, .tryCatch: return true
            case let .ifElse(_, then, otherwise): return leaves(then) || leaves(otherwise)
            default: return false
            }
        }
    }

    private mutating func costly(_ values: [ExprAST], _ scope: Scope, _ short: [String: Bool], _ depth: Int) -> FrameSite? {
        for value in values { if let site = costly(value, scope, short, depth) { return site } }
        return nil
    }

    private mutating func costly(_ e: ExprAST, _ scope: Scope, _ short: [String: Bool], _ depth: Int) -> FrameSite? {
        guard depth < Parser.maxDepth else { return nil }
        switch e {
        case .literal, .enumCase, .awaitCall, .ident, .binding, .lambda: return nil
        case let .field(value, _, _), let .unary(_, value), let .ternary(value, _, _), let .binary(.and, value, _), let .binary(.or, value, _), let .binary(.coalesce, value, _):
            return costly(value, scope, short, depth + 1)
        case let .interpolation(parts), let .list(parts): return costly(parts, scope, short, depth + 1)
        case let .record(fields): return costly(fields.map(\.1), scope, short, depth + 1)
        case let .binary(_, a, b), let .index(a, b): return costly([a, b], scope, short, depth + 1)
        case let .call(name, args, loc):
            let symbol = gen.modules?.symbol(name, module: scope.module) ?? name
            if let declaration = gen.pureDeclaration(symbol) {
                if let site = costly(args, scope, short, depth + 1) { return site }
                let known = args.map { bounded($0, scope, short, 0) }
                return costs(symbol, declaration, known, depth).map { FrameSite(expression: e, work: $0, loc: loc, module: scope.module) }
            }
            if let site = costly(args, scope, short, depth + 1) { return site }
            guard let list = args.first, let kind = Self.kind(name, args), !bounded(list, scope, short, 0) else { return nil }
            return FrameSite(expression: e, work: kind, loc: loc, module: scope.module)
        }
    }

    private mutating func costs(_ symbol: String, _ declaration: PureFunction, _ arguments: [Bool], _ depth: Int) -> String? {
        let key = Self.key(symbol, arguments.map { $0 ? 1 : 0 })
        if let known = costs[key] { return known }
        costs[key] = .some(nil)
        let scope = Scope(parent: nil, module: gen.modules?.origins[symbol] ?? 0)
        var short: [String: Bool] = [:]
        for (index, name) in declaration.params.enumerated() { short[name] = index < arguments.count && arguments[index] }
        var work: String?
        for binding in gen.file.funcBindings[symbol] ?? [] {
            work = work ?? costly(binding.value, scope, short, depth + 1)?.work
            short[binding.name] = bounded(binding.value, scope, short, 0)
        }
        work = work ?? costly(declaration.body, scope, short, depth + 1)?.work
        costs[key] = work
        return work
    }

    private static func kind(_ name: String, _ args: [ExprAST]) -> String? {
        if let op = EachOp.named(name), args.contains(where: { if case .lambda = $0 { return true }; return false }) { return work(op) }
        return Builtin.named(name).flatMap(work)
    }

    private mutating func join(_ parts: [ExprAST], _ scope: Scope, _ bound: [String: FrameReading], _ depth: Int) -> FrameReading {
        combine(parts.map { read($0, scope, bound, depth + 1) })
    }

    private mutating func combine(_ readings: [FrameReading]) -> FrameReading {
        var whole = FrameReading()
        for reading in readings { whole.join(reading) }
        if !whole.movable {
            found += readings.compactMap { $0.movable ? $0.heavy : nil }
            whole.heavy = nil
        }
        return whole
    }

    private mutating func branch(_ condition: ExprAST, _ parts: [ExprAST], _ scope: Scope, _ bound: [String: FrameReading], _ depth: Int) -> FrameReading {
        let first = read(condition, scope, bound, depth + 1)
        guard first.frame != nil else { return combine([first] + parts.map { read($0, scope, bound, depth + 1) }) }
        var whole = first
        let mark = found.count
        for part in parts { whole.join(read(part, scope, bound, depth + 1)) }
        found.removeSubrange(mark...)
        whole.heavy = nil
        return whole
    }

    private mutating func read(_ e: ExprAST, _ scope: Scope, _ bound: [String: FrameReading], _ depth: Int) -> FrameReading {
        guard depth < Parser.maxDepth else { return FrameReading(pure: false) }
        switch e {
        case .literal, .enumCase: return FrameReading()
        case .awaitCall, .lambda: return FrameReading(pure: false)
        case let .ident(name, _), let .binding(name, _): return bound[name] ?? named(name, nil, scope, depth)
        case let .field(.ident(name, _), field, _) where bound[name] == nil: return named(name, field, scope, depth)
        case let .field(base, _, _): return join([base], scope, bound, depth)
        case let .interpolation(parts), let .list(parts): return join(parts, scope, bound, depth)
        case let .record(fields): return join(fields.map(\.1), scope, bound, depth)
        case let .unary(_, value): return join([value], scope, bound, depth)
        case let .index(base, index): return join([base, index], scope, bound, depth)
        case let .ternary(condition, yes, no): return branch(condition, [yes, no], scope, bound, depth)
        case let .binary(op, a, b):
            switch op {
            case .and, .or, .coalesce: return branch(a, [b], scope, bound, depth)
            case .eq, .ne, .lt, .le, .gt, .ge: return stepped(join([a, b], scope, bound, depth), e)
            default: return join([a, b], scope, bound, depth)
            }
        case let .call(name, args, loc): return call(e, name, args, loc, scope, bound, depth)
        }
    }

    private func stepped(_ reading: FrameReading, _ e: ExprAST) -> FrameReading {
        guard reading.varies, reading.levels == 0 else { return reading }
        var reading = reading
        reading.varies = false
        reading.step = e
        return reading
    }

    private mutating func named(_ name: String, _ field: String?, _ scope: Scope, _ depth: Int) -> FrameReading {
        var at: Scope? = scope
        while let level = at {
            let place = ObjectIdentifier(level)
            if let value = review.value(of: name, in: level) {
                if let known = names[place]?[name] { return known }
                names[place, default: [:]][name] = FrameReading()
                let mark = found.count
                var reading = read(value, level, [:], depth + 1)
                found.removeSubrange(mark...)
                if !reading.varies { reading.frame = nil }
                reading.heavy = nil
                reading.step = nil
                names[place, default: [:]][name] = reading
                return reading
            }
            if let (value, origin) = level.params[name] {
                let key = field.map { name + "." + $0 } ?? name
                if let known = names[place]?[key] { return known }
                let reading = read(field.map { .field(value, $0, nil) } ?? value, origin, [:], depth + 1)
                names[place, default: [:]][key] = reading
                return reading
            }
            if level.locals[name] != nil { return FrameReading() }
            at = level.parent
        }
        guard scope.module == 0, work.slots[name] != nil else { return FrameReading(pure: scope.module != 0 || !restless.contains(name)) }
        if let field, work.slots[name] == .scroll, !FrameWork.scrolls(field) { return FrameReading() }
        return FrameReading(frame: name, varies: true)
    }

    private mutating func call(_ e: ExprAST, _ name: String, _ args: [ExprAST], _ loc: Location, _ scope: Scope, _ bound: [String: FrameReading], _ depth: Int) -> FrameReading {
        let symbol = gen.modules?.symbol(name, module: scope.module) ?? name
        if let declaration = gen.pureDeclaration(symbol) { return called(e, symbol, declaration, args, loc, scope, bound, depth) }
        if let op = EachOp.named(name), args.contains(where: { if case .lambda = $0 { return true }; return false }) {
            return each(e, op, args, loc, scope, bound, depth)
        }
        let reading = join(args, scope, bound, depth)
        guard let builtin = Builtin.named(name), !Self.isVolatile(builtin) else {
            var reading = reading
            reading.pure = false
            return reading
        }
        switch builtin {
        case .count, .isEmpty: return stepped(reading, e)
        case .floor, .round, .ceil:
            if case .binary(.div, _, _)? = args.first { return stepped(reading, e) }
            return reading
        default:
            guard let kind = Self.work(builtin), let list = args.first, !bounded(list, scope, Self.short(bound), 0) else { return reading }
            return working(reading, FrameSite(expression: e, work: kind, loc: loc, module: scope.module, function: function))
        }
    }

    private mutating func working(_ reading: FrameReading, _ site: FrameSite) -> FrameReading {
        var reading = reading
        if reading.movable {
            reading.heavy = site
        } else if reading.frame != nil, !reading.varies, reading.levels == 0, reading.pure, let step = reading.step, function == nil {
            var site = site
            site.step = step
            found.append(site)
        }
        return reading
    }

    private mutating func each(_ e: ExprAST, _ op: EachOp, _ args: [ExprAST], _ loc: Location, _ scope: Scope, _ bound: [String: FrameReading], _ depth: Int) -> FrameReading {
        let mark = found.count
        let source = args.first.map { read($0, scope, bound, depth + 1) } ?? FrameReading()
        let level = (bound.values.reduce(0) { $0 | $1.levels } | source.levels)
        let own = level == 0 ? 1 : UInt64(1) &<< UInt64(UInt64.bitWidth - level.leadingZeroBitCount)
        guard level.leadingZeroBitCount > 0 else { return FrameReading(pure: false) }
        let others = args.dropFirst().map { arg -> FrameReading in
            guard case let .lambda(params, body, _) = arg else { return read(arg, scope, bound, depth + 1) }
            var inner = bound
            for param in params { inner[param] = FrameReading(varies: source.varies, levels: own) }
            return read(body, scope, inner, depth + 1)
        }
        var reading = combine([source] + others)
        reading.levels &= ~own
        if reading.movable { found.removeSubrange(mark...) }
        guard let kind = Self.work(op), let list = args.first, !bounded(list, scope, Self.short(bound), 0) else { return reading }
        return working(reading, FrameSite(expression: e, work: kind, loc: loc, module: scope.module, function: function))
    }

    private mutating func called(_ e: ExprAST, _ symbol: String, _ declaration: PureFunction, _ args: [ExprAST], _ loc: Location, _ scope: Scope, _ bound: [String: FrameReading], _ depth: Int) -> FrameReading {
        let given = args.map { read($0, scope, bound, depth + 1) }
        var whole = combine(given)
        let readings = zip(args, given).map { arg, given -> FrameReading in
            var reading = given
            reading.heavy = nil
            reading.step = nil
            reading.short = bounded(arg, scope, Self.short(bound), 0)
            return reading
        }
        let key = Self.key(symbol, readings.map { ($0.frame != nil ? 1 : 0) | ($0.varies ? 2 : 0) | ($0.levels != 0 ? 4 : 0) | ($0.pure ? 8 : 0) | ($0.short ? 16 : 0) })
        let body: (reading: FrameReading, found: [FrameSite])
        if let known = calls[key] {
            body = known
        } else {
            calls[key] = (FrameReading(pure: false), [])
            body = inside(symbol, declaration, readings, depth)
            calls[key] = body
        }
        found += body.found
        var result = body.reading
        result.heavy = nil
        result.step = nil
        result.levels = whole.levels
        whole.varies = false
        let heavy = whole.heavy
        whole.join(result)
        whole.heavy = heavy
        if whole.movable, whole.heavy == nil, let inner = body.reading.heavy {
            whole.heavy = FrameSite(expression: e, work: inner.work, loc: loc, module: scope.module, function: function)
        }
        return whole
    }

    private mutating func inside(_ symbol: String, _ declaration: PureFunction, _ arguments: [FrameReading], _ depth: Int) -> (reading: FrameReading, found: [FrameSite]) {
        let scope = Scope(parent: nil, module: gen.modules?.origins[symbol] ?? 0)
        let outer = (found, function)
        found = []
        function = declaration.name
        defer { (found, function) = outer }
        var bound: [String: FrameReading] = [:]
        for (index, name) in declaration.params.enumerated() { bound[name] = index < arguments.count ? arguments[index] : FrameReading() }
        var whole = FrameReading()
        var steady: [FrameSite] = []
        for binding in gen.file.funcBindings[symbol] ?? [] {
            var value = read(binding.value, scope, bound, depth + 1)
            if let site = value.heavy { steady.append(site) }
            whole.pure = whole.pure && value.pure
            whole.frame = whole.frame ?? value.frame
            value.heavy = nil
            value.step = nil
            value.short = bounded(binding.value, scope, Self.short(bound), 0)
            bound[binding.name] = value
        }
        let result = read(declaration.body, scope, bound, depth + 1)
        if let site = result.heavy { steady.append(site) }
        whole.join(result)
        if whole.frame != nil || !whole.pure || whole.levels != 0 {
            found += steady
            whole.heavy = nil
        } else {
            whole.heavy = steady.first
        }
        return (whole, found)
    }

    private func bounded(_ list: ExprAST, _ scope: Scope, _ short: [String: Bool], _ depth: Int) -> Bool {
        guard depth < 16 else { return false }
        switch list {
        case .literal: return true
        case let .call(name, args, _):
            switch name {
            case "filter", "sortBy", "sort", "map", "reverse", "unique", "chunk", "split":
                return args.first.map { bounded($0, scope, short, depth + 1) } ?? false
            case "range":
                return args.allSatisfy { if case .literal = $0 { return true }; return false }
            default:
                return gen.hasStaticRepeatBound(list)
            }
        case let .binary(.add, a, b), let .binary(.coalesce, a, b), let .ternary(_, a, b):
            return bounded(a, scope, short, depth + 1) && bounded(b, scope, short, depth + 1)
        case let .ident(name, _):
            if let known = short[name] { return known }
            var at: Scope? = scope
            while let level = at {
                if let value = review.value(of: name, in: level) { return bounded(value, level.parent ?? level, [:], depth + 1) }
                if let (value, origin) = level.params[name] { return bounded(value, origin, [:], depth + 1) }
                if level.locals[name] != nil { return false }
                at = level.parent
            }
            guard scope.module == 0, let slot = gen.slots[name], !written.contains(slot), let initial = gen.file.state.first(where: { $0.0 == name })?.1 else { return false }
            return Self.holdsItems(initial)
        default:
            return gen.hasStaticRepeatBound(list)
        }
    }

    private static func short(_ bound: [String: FrameReading]) -> [String: Bool] { bound.mapValues(\.short) }

    private static func holdsItems(_ e: ExprAST) -> Bool {
        switch e {
        case let .list(values): return !values.isEmpty
        case let .literal(value): return value.asList.map { !$0.isEmpty } ?? false
        default: return false
        }
    }
}

extension Codegen {
    static let frameWorkCheck = "frame-work"

    mutating func reviewFrameWork(_ review: DocumentReview, _ handlers: [Handler]) {
        let work = FrameWork(review, nodes: nodes, handlers: handlers, names: slots)
        guard !work.slots.isEmpty || !work.blocks.isEmpty else { return }
        var scan = FrameWorkScan(gen: self, review: review, work: work)
        for (site, frame) in scan.scan() {
            advise(Self.frameWorkCheck, Self.frameWorkMessage(site, frame, work.slots[frame] ?? .frame), at: site.loc, module: site.module)
        }
        for (site, moment, frame) in scan.scanBlocks() {
            advise(Self.frameWorkCheck, Self.frameWorkMessage(site, moment, frame ?? work.slots.first { $0.value == .scroll }?.key), at: site.loc, module: site.module)
        }
    }

    private static let frameWorkNames = ["sort": "sorted", "filter": "matching", "group": "groups", "join": "joined"]

    private static func frameWorkSource(_ e: ExprAST) -> String {
        let text = LoomFixtureExpression.source(e)
        return text.count > 160 || text.contains("…") ? "…" : text
    }

    static func frameWorkMessage(_ site: FrameSite, _ frame: String, _ moment: FrameWork.Moment) -> String {
        let start = "This \(site.work) runs again on every \(moment.phrase), because the same expression reads \(frame): the longer the list, the less of the frame is left for drawing. "
        if let step = site.step {
            return start + "Only a step of \(frame) matters here, so name it in a let above, and the work repeats only when the step changes: let step = \(frameWorkSource(step))"
        }
        let line = "let \(frameWorkNames[site.work] ?? "value") = \(frameWorkSource(site.expression))"
        if let function = site.function { return start + "Name the result in a let of the view and pass it to \(function)(): " + line }
        return start + "Name the result in a let above, which is evaluated again only when its data changes: " + line
    }

    static func frameWorkMessage(_ site: FrameSite, _ moment: FrameWork.Moment, _ frame: String?) -> String {
        let start = "This \(site.work) runs again on every \(moment.phrase), because the action around it does: the longer the list, the less of the frame is left for drawing. "
        guard moment == .scroll else { return start + "Run it when its data changes and keep the result in a state slot that the action reads" }
        return start + "Run the action only when a step of the scroll changes: .onChange(of: floor(\(frame ?? "offset") / 40)) { … }"
    }
}
