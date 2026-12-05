internal import SymbolFacts
/// Answers queries from the syntax of the corpus: no build, no index, current to the bytes on disk.
public enum SyntaxResolver {
    /// The declarations of `table` that `pattern` names. A USR names nothing here: only the index store knows USRs.
    /// - Throws: ``QueryParseError/invalidRegex(_:reason:)`` for a regex that does not compile.
    /// - Complexity: O(*k*) in the declarations with the name; O(*n* · *m*) over every declaration for a regex.
    public static func resolve(_ pattern: SymbolQuery.Pattern, in table: SymbolTable) throws(QueryParseError)
        -> [SymbolMatch]
    {
        switch pattern {
        case .name(let name):
            return table.declarations(named: name).map(match)
        case .qualified(let types, let name):
            return table.declarations(named: name).filter { endsWith($0.declaration.containers, types) }.map(match)
        case .selector(let types, let name, let labels):
            return table.declarations(named: name).filter { entry in
                guard let signature = entry.declaration.signature else { return false }
                return signature.labels == labels && endsWith(entry.declaration.containers, types)
            }.map(match)
        case .usr:
            return []
        case .regex(let expression):
            let compiled = try NameExpression(expression)
            return table.entries.filter { compiled.matches($0.declaration.name) }.map(match)
        }
    }

    /// The references in `table` whose name is `match`'s name: every use of the name, not only those the compiler
    /// would resolve to `match`. A use through a written base (`Foo.bar`) is kept only when the base ends with
    /// `match`'s enclosing type, or names no type (`self.bar`, `value.bar`); a call only when its argument labels fit
    /// `match`'s parameters, and never for a property whose declared type is not a function. A leading-dot pattern whose
    /// subject has a written type is kept only when that type is `match`'s enclosing type or names no type.
    /// - Complexity: O(*k*) in the references with the name.
    public static func uses(of match: SymbolMatch, in table: SymbolTable) -> [Usage] {
        let container = match.containingType
        return table.uses(of: match.name).compactMap { use in
            let reference = use.reference
            // A pattern's subject type names the enum as a written base would.
            if let base = reference.base ?? patternType(reference, in: table), let container {
                let last = base.split(separator: ".").last.map(String.init) ?? base
                if table.typeNames.contains(last), last != container { return nil }
            }
            // The declaration's own name token is not a use.
            if use.file == match.file, reference.line == match.line, reference.column == match.column { return nil }
            // A call whose labels the declaration cannot take calls another overload or another function.
            if let signature = match.signature,
                !reference.canCall(signature, unlabeledFitsAny: match.kind == .enumCase)
            {
                return nil
            }
            // A property declared with a type that is not a function cannot be called.
            if reference.role == .call, match.kind == .variable || match.kind == .constant,
                let type = match.typeAnnotation, !type.contains("->")
            {
                return nil
            }
            return Usage(
                file: use.file, line: reference.line, column: reference.column, role: role(reference.role),
                symbol: match.qualifiedSelector, isResolved: false)
        }
    }

    /// The type a pattern's leading-dot member is matched against: its subject's type, then, for each enum case
    /// pattern it is nested in, the type of that case's associated value at the step's position, as the corpus
    /// declares it. `.some` keeps the type, which is already an optional's wrapped one. Nil when a step names no case
    /// of the type, or a value whose type has no single name.
    /// - Complexity: O(*s* · *k*) in the steps and the declarations with each step's name.
    static func patternType(_ reference: Reference, in table: SymbolTable) -> String? {
        guard var type = reference.subjectType else { return nil }
        for step in reference.subjectPath {
            if step.caseName == "some", step.argument == 0 { continue }
            let holder = table.declarations(named: step.caseName).first {
                $0.declaration.kind == .enumCase && $0.declaration.containers.last == type
            }
            guard let parameters = holder?.declaration.signature?.parameters, step.argument < parameters.count,
                let next = typeName(parameters[step.argument].type)
            else { return nil }
            type = next
        }
        return type
    }

    /// `Outer.Inner?` as `Inner`; nil for a type written with anything but names and dots (generics, tuples,
    /// functions).
    private static func typeName(_ written: String) -> String? {
        var text = Substring(written)
        while let last = text.last, last == "?" || last == "!" { text = text.dropLast() }
        guard !text.isEmpty, text.allSatisfy({ $0 == "." || $0 == "_" || $0.isLetter || $0.isNumber }) else {
            return nil
        }
        return text.split(separator: ".").last.map(String.init)
    }

    private static func match(_ entry: SymbolTable.Entry) -> SymbolMatch {
        SymbolMatch(entry.declaration, file: entry.file)
    }

    /// Whether `containers` ends with `suffix`: `Inner.member` names a member of `Outer.Inner`.
    private static func endsWith(_ containers: [String], _ suffix: [String]) -> Bool {
        containers.count >= suffix.count && Array(containers.suffix(suffix.count)) == suffix
    }

    private static func role(_ role: Reference.Role) -> Usage.Role {
        switch role {
        case .call: .call
        case .read: .read
        case .write: .write
        case .type: .type
        }
    }
}
