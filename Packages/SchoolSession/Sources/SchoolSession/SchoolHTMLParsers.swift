import Foundation

// Small, bounded reader for portal forms and tables. It never executes scripts,
// follows links or fetches resources. Only complete target forms/tables are accepted.
final class PortalHTML {
    let tag: String
    let attributes: [String: String]
    let raw: String
    private(set) var children: [PortalHTML] = []
    private(set) var closed = false

    private init(_ tag: String, attributes: [String: String] = [:], raw: String = "") {
        self.tag = tag
        self.attributes = attributes
        self.raw = raw
    }

    subscript(_ key: String) -> String? { attributes[key] }

    func hasClass(_ name: String) -> Bool {
        self["class"]?.split(whereSeparator: \.isWhitespace).contains(Substring(name)) == true
    }

    var text: String {
        if tag == "script" || tag == "style" { return "" }
        if tag.isEmpty { return raw.trimmed }
        return children.map(\.text).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Preserve text-node boundaries as rendered inside a single label or value.
    /// Whitespace inside an identifier must never be silently removed.
    var inlineText: String {
        switch tag {
        case "": raw.trimmed.isEmpty ? "" : raw
        case "script", "style", "template", "noscript": ""
        case "br": " "
        default: children.map(\.inlineText).joined()
        }
    }

    /// A table value as it appears on the page. Inline markup never splits a code or a decimal,
    /// while a line break, a block or a typed space still separates two words.
    var rendered: String {
        func collect(_ node: PortalHTML) -> String {
            switch node.tag {
            case "": return node.raw
            case "script", "style", "template", "noscript": return ""
            case "br": return " "
            case "div", "p", "li", "ul", "ol", "table", "tr", "td", "th":
                return " " + node.children.map(collect).joined() + " "
            default: return node.children.map(collect).joined()
            }
        }
        return children.map(collect).joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private var inactive: Bool {
        if ["template", "noscript", "textarea", "style"].contains(tag)
            || self["hidden"] != nil || self["inert"] != nil || self["disabled"] != nil
            || self["aria-hidden"]?.lowercased() == "true" { return true }
        guard let style = self["style"] else { return false }
        let compact = style.lowercased().filter { !$0.isWhitespace }
        return compact.contains("display:none") || compact.contains("visibility:hidden")
    }

    private func activeElements(_ matches: (PortalHTML) -> Bool) -> Bool {
        guard !inactive else { return false }
        return matches(self) || children.contains { !$0.tag.isEmpty && $0.activeElements(matches) }
    }

    private var loginHeading: Bool {
        let value = inlineText
        guard value.utf8.count <= 512 else { return false }
        let words = value.lowercased().filter { !$0.isWhitespace }
        return words.split(whereSeparator: { "-—_|·".contains($0) }).contains { part in
            part.wholeMatch(of: /(?:武汉科技大学)?统一身份认证(?:系统|平台)?/) != nil
                || part.wholeMatch(of: /(?:武汉科技大学)?(?:本科生?)?(?:教务(?:管理)?系统|统一身份认证(?:系统|平台)?|学生|用户|账号|帐号|请)?登[录陆]/) != nil
                || ["login", "signin", "caslogin"].contains(part)
        }
    }

    // Recognize only a complete, immediate navigation statement. Never execute
    // JavaScript or interpret references inside a function or a script template.
    private var redirectsToLogin: Bool {
        // WUST also emits a misspelled "languge" attribute. As in HTML, an
        // unknown attribute leaves the default inline script type unchanged.
        guard self["src"] == nil, self["nomodule"] == nil,
              ["", "text/javascript", "application/javascript", "module"].contains(self["type"]?.trimmed.lowercased() ?? "")
        else { return false }
        let statement = raw.trimmed
        guard statement.utf8.count <= 4096 else { return false }
        let assignment = #/(?:(?:window|top|parent|self|window\.top)\s*\.\s*)?location(?:\s*\.\s*href)?\s*=\s*("([^"]+)"|'([^']+)')\s*;?/#
        let call = #/(?:(?:window|top|parent|self|window\.top)\s*\.\s*)?location\s*\.\s*(?:replace|assign)\s*\(\s*("([^"]+)"|'([^']+)')\s*\)\s*;?/#
        guard let match = statement.wholeMatch(of: assignment) ?? statement.wholeMatch(of: call),
              let destination = match.2 ?? match.3,
              let url = SchoolEndpoints.redirect(String(destination), from: SchoolEndpoints.service)
        else { return false }
        return SchoolEndpoints.isLoginPage(url)
    }

    var hasLoginRedirect: Bool {
        activeElements { $0.tag == "script" && $0.redirectsToLogin }
    }

    var requiresLogin: Bool {
        func password(_ node: PortalHTML) -> Bool {
            node.tag == "input" && node["type"]?.lowercased() == "password"
        }
        // Some expired endpoints return only a fragment with a single control.
        let visible = children.filter { !$0.tag.isEmpty || !$0.raw.trimmed.isEmpty }
        if visible.count == 1, let only = visible.first, !only.inactive,
           password(only) || (only.tag == "html" && only.children.allSatisfy({ $0.tag.isEmpty }) && only.loginHeading) {
            return true
        }
        return activeElements { element in
            switch element.tag {
            case "title": return element.loginHeading
            case "script": return element.redirectsToLogin
            case "form":
                guard element.activeElements(password) else { return false }
                let id = element["id"]?.lowercased() ?? ""
                let action = element["action"]?.trimmed ?? ""
                return id == "pwdfromid" || id.contains("login") || (id.isEmpty && action.isEmpty)
                    || element.activeElements { $0.tag == "input" && $0["name"]?.lowercased() == "username" }
                    || URL(string: action, relativeTo: SchoolEndpoints.service).map(SchoolEndpoints.isLoginPage) == true
            default: return false
            }
        }
    }

    var isMaintenancePage: Bool {
        func notice(_ value: String) -> Bool {
            ["系统维护", "维护中", "系统暂时禁用", "服务暂不可用", "暂停服务", "under maintenance"]
                .contains { value.localizedCaseInsensitiveContains($0) }
        }
        if activeElements({ $0.tag == "title" && notice($0.inlineText) }) { return true }
        guard !activeElements({ $0.tag == "table" || $0.tag == "form" }) else { return false }
        let message = text
        return message.count <= 300 && notice(message)
    }

    var loginErrorText: String {
        var messages: [String] = []
        _ = activeElements { element in
            if ["msg", "showErrorTip", "formErrorTip"].contains(element["id"] ?? "") || element.hasClass("errors") {
                messages.append(element.text)
            }
            return false
        }
        if messages.isEmpty && !activeElements({ $0.tag == "form" }) { return text }
        return messages.joined(separator: " ")
    }

    func descendants(_ name: String? = nil) -> [PortalHTML] {
        var result: [PortalHTML] = []
        func collect(_ node: PortalHTML) {
            for child in node.children where !child.tag.isEmpty {
                if name == nil || child.tag == name { result.append(child) }
                collect(child)
            }
        }
        collect(self)
        return result
    }

    /// Rows of this table only. A table nested in one of its cells keeps its own rows.
    var tableRows: [PortalHTML] {
        children.flatMap { child -> [PortalHTML] in
            switch child.tag {
            case "tr": [child] + child.tableRows
            case "thead", "tbody", "tfoot", "form": child.tableRows
            default: []
            }
        }
    }

    func one(_ name: String, id: String) throws -> PortalHTML {
        let matches = descendants(name).filter { $0["id"] == id }
        guard matches.count == 1, let element = matches.first, element.closed else { throw SchoolSyncError.parseFailure }
        return element
    }

    static func parse(_ source: String) throws -> PortalHTML {
        guard source.utf8.count <= 12_000_000 else { throw SchoolSyncError.parseFailure }
        let root = PortalHTML("document")
        var stack = [root]
        var input = source[...]
        var count = 0
        let void = Set(["area", "base", "br", "col", "embed", "hr", "img", "input", "link",
                        "meta", "param", "source", "track", "wbr"])
        while !input.isEmpty {
            count += 1
            guard count <= 200_000, stack.count <= 80 else { throw SchoolSyncError.parseFailure }
            if input.hasPrefix("<!--") {
                guard let end = input.range(of: "-->") else { throw SchoolSyncError.parseFailure }
                input = input[end.upperBound...]
                continue
            }
            if input.first != "<" {
                let end = input.firstIndex(of: "<") ?? input.endIndex
                let text = String(input[..<end])
                if !text.isEmpty {
                    stack.last?.children.append(PortalHTML("", raw: text.trimmed.isEmpty ? " " : text.decodedHTML))
                }
                input = input[end...]
                continue
            }
            input.removeFirst()
            if input.first == "!" || input.first == "?" {
                guard let end = input.firstIndex(of: ">") else { throw SchoolSyncError.parseFailure }
                input = input[input.index(after: end)...]
                continue
            }
            let closing = input.first == "/"
            if closing { input.removeFirst() }
            let token = input.prefix { $0.isLetter || $0.isNumber || "-_:".contains($0) }
            guard !token.isEmpty else { continue }
            let name = token.lowercased()
            input = input[token.endIndex...]
            if closing {
                guard let end = input.firstIndex(of: ">") else { throw SchoolSyncError.parseFailure }
                input = input[input.index(after: end)...]
                if let position = stack.lastIndex(where: { $0.tag == name }), position > 0 {
                    stack[position].closed = true
                    stack.removeSubrange(position...)
                }
                continue
            }
            let (fields, selfClosing) = try readAttributes(&input)
            if name == "script" || name == "style" {
                guard let end = input.range(of: "</" + name + ">", options: .caseInsensitive) else {
                    throw SchoolSyncError.parseFailure
                }
                stack.last?.children.append(PortalHTML(name, attributes: fields, raw: String(input[..<end.lowerBound])))
                input = input[end.upperBound...]
                continue
            }
            // Permit the optional end tags commonly omitted by JSP templates.
            if name == "option", stack.last?.tag == "option" { stack.removeLast() }
            if ["td", "th", "tr"].contains(name), ["td", "th"].contains(stack.last?.tag ?? "") {
                stack.removeLast()
            }
            if name == "tr", stack.last?.tag == "tr" { stack.removeLast() }
            let node = PortalHTML(name, attributes: fields)
            stack.last?.children.append(node)
            if void.contains(name) || selfClosing { node.closed = true } else { stack.append(node) }
        }
        return root
    }

    private static func readAttributes(_ input: inout Substring) throws -> ([String: String], Bool) {
        var fields: [String: String] = [:]
        while true {
            input = input.drop(while: \.isWhitespace)
            guard !input.isEmpty, fields.count <= 100 else { throw SchoolSyncError.parseFailure }
            if input.hasPrefix("/>") { input.removeFirst(2); return (fields, true) }
            if input.first == ">" { input.removeFirst(); return (fields, false) }
            let raw = input.prefix { !$0.isWhitespace && !"=/>".contains($0) }
            guard !raw.isEmpty else { throw SchoolSyncError.parseFailure }
            let key = raw.lowercased()
            input = input[raw.endIndex...].drop(while: \.isWhitespace)
            var value = ""
            if input.first == "=" {
                input = input.dropFirst().drop(while: \.isWhitespace)
                if let quote = input.first, quote == "\"" || quote == "'" {
                    input.removeFirst()
                    guard let end = input.firstIndex(of: quote) else { throw SchoolSyncError.parseFailure }
                    value = String(input[..<end])
                    input = input[input.index(after: end)...]
                } else {
                    let part = input.prefix { !$0.isWhitespace && $0 != ">" }
                    value = String(part)
                    input = input[part.endIndex...]
                }
            }
            if fields[key] != nil, ["name", "action", "value", "method", "id"].contains(key) {
                throw SchoolSyncError.parseFailure
            }
            fields[key] = value.decodedHTML
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    fileprivate var decodedHTML: String {
        guard contains("&") else { return self }
        var result = ""
        var remainder = self[...]
        while let start = remainder.firstIndex(of: "&") {
            result += remainder[..<start]
            remainder = remainder[remainder.index(after: start)...]
            guard let end = remainder.prefix(12).firstIndex(of: ";") else { result += "&"; continue }
            let name = remainder[..<end]
            let decoded: String?
            switch name {
            case "amp": decoded = "&"
            case "lt": decoded = "<"
            case "gt": decoded = ">"
            case "quot": decoded = "\""
            case "apos": decoded = "'"
            case "nbsp", "#160": decoded = " "
            default:
                let hex = name.hasPrefix("#x") || name.hasPrefix("#X")
                if name.hasPrefix("#"), let value = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                   let scalar = UnicodeScalar(value), value > 0 {
                    decoded = String(scalar)
                } else { decoded = nil }
            }
            if let decoded {
                result += decoded
                remainder = remainder[remainder.index(after: end)...]
            } else { result += "&" }
        }
        return result + remainder
    }
}

struct SchoolFormField: Equatable, Sendable {
    let name: String
    var value: String
}

struct PortalForm {
    /// `single` rejects every repeated name. `repeating` accepts the row metadata the timetable
    /// page keeps beside its controls, in document order, exactly as a browser would submit it.
    enum Policy { case single, repeating }

    // Two different values for one of these would change what is requested or how it is authorized.
    static let critical: Set<String> = ["xnxq01id", "kbjcmsid", "zc"]
    private static let antiForgery = ["csrf", "xsrf", "token", "nonce", "forgery", "authenticity", "viewstate", "eventvalidation"]

    let element: PortalHTML
    let pairs: [SchoolFormField]
    let options: [String: [String]]
    var fields: [String: String] { Dictionary(pairs.map { ($0.name, $0.value) }) { first, _ in first } }

    init(document: PortalHTML, id: String, page: URL, destination: URL, policy: Policy = .single) throws {
        guard let element = try? document.one("form", id: id) else {
            throw SchoolSyncError.at(.missingForm, .parseFailure)
        }
        let action = (element["action"] ?? "").trimmed
        let resolved: URL?
        if action.isEmpty && destination == SchoolEndpoints.gradeList {
            let hint = #/document\.forms\s*\[\s*["']kscjQueryForm["']\s*\]\s*\.action\s*=\s*["']/jsxsd/kscj/cjcx_list["']/#
            resolved = document.descendants("script").contains { $0.raw.firstMatch(of: hint) != nil } ? destination : nil
        } else {
            resolved = action.isEmpty ? page : URL(string: action, relativeTo: page)?.absoluteURL
        }
        guard element["method"]?.lowercased() == "post",
              let resolved, SchoolEndpoints.allowed(resolved),
              resolved.host == destination.host, resolved.path == destination.path,
              resolved.query == nil || URLComponents(url: resolved, resolvingAgainstBaseURL: true)?.queryItems ==
                URLComponents(url: destination, resolvingAgainstBaseURL: true)?.queryItems else {
            throw SchoolSyncError.at(.methodOrAction)
        }
        var pairs: [SchoolFormField] = []
        var names: [String: Int] = [:]
        var choices: [String: [String]] = [:]
        func append(_ name: String, _ values: [String], select: Bool) throws {
            let key = name.lowercased()
            let once = policy == .single || Self.critical.contains(key) || Self.antiForgery.contains(where: key.contains)
            names[key, default: 0] += 1
            if once, names[key] != 1 { throw SchoolSyncError.at(select ? .ambiguousSelect : .repeatedHidden) }
            pairs += values.map { SchoolFormField(name: name, value: $0) }
        }
        for control in element.descendants() where control["disabled"] == nil {
            guard let name = control["name"], !name.isEmpty else { continue }
            switch control.tag {
            case "input":
                let type = control["type"]?.trimmed.lowercased() ?? "text"
                if type == "hidden" {
                    try append(name, [control["value"] ?? ""], select: false)
                } else if policy == .repeating {
                    if ["", "text", "search", "tel", "number", "date"].contains(type) {
                        try append(name, [control["value"] ?? ""], select: false)
                    } else if ["checkbox", "radio"].contains(type), control["checked"] != nil {
                        try append(name, [control["value"] ?? "on"], select: false)
                    }
                }
            case "textarea" where policy == .repeating:
                try append(name, [control.inlineText], select: false)
            case "select":
                let items = control.descendants("option").filter { $0["disabled"] == nil }
                let selected = items.filter { $0["selected"] != nil }
                let strict = policy == .single || Self.critical.contains(name.lowercased())
                if !strict, items.isEmpty { continue }
                guard selected.count <= 1 || (!strict && control["multiple"] != nil) else {
                    throw SchoolSyncError.at(.ambiguousSelect)
                }
                guard let first = items.first else { throw SchoolSyncError.at(.absentChoice) }
                choices[name] = items.map(\.optionValue)
                try append(name, (selected.isEmpty ? [first] : selected).map(\.optionValue), select: true)
            default: break
            }
        }
        self.element = element
        self.pairs = pairs
        self.options = choices
    }

    /// Change one control in place, or add it when the page submits none.
    func submitting(_ changes: [SchoolFormField]) -> [SchoolFormField] {
        var result = pairs
        for change in changes {
            if let index = result.firstIndex(where: { $0.name == change.name }) {
                result[index].value = change.value
            } else {
                result.append(change)
            }
        }
        return result
    }
}

extension PortalHTML {
    var optionValue: String { self["value"] ?? text }

    /// Every enabled control with this name, whatever its type. Reading never submits.
    func controls(_ name: String) -> [PortalHTML] {
        descendants().filter {
            ["input", "select", "textarea"].contains($0.tag) && $0["disabled"] == nil
                && $0["name"]?.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    /// The one value a control currently holds, or nil if it is missing or ambiguous.
    func reflected(_ name: String) -> String? {
        let matches = controls(name)
        guard matches.count == 1, let control = matches.first else { return nil }
        guard control.tag == "select" else {
            return control.tag == "input" ? control["value"] ?? "" : control.inlineText
        }
        let items = control.descendants("option").filter { $0["disabled"] == nil }
        let selected = items.filter { $0["selected"] != nil }
        guard selected.count <= 1 else { return nil }
        return (selected.first ?? items.first)?.optionValue
    }
}
