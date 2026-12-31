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
        case "": raw
        case "script", "style", "template", "noscript": ""
        case "br": " "
        default: children.map(\.inlineText).joined()
        }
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
        if children.count == 1, let only = children.first, !only.inactive,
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
                if !text.trimmed.isEmpty { stack.last?.children.append(PortalHTML("", raw: text.decodedHTML)) }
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

struct PortalForm {
    let element: PortalHTML
    let fields: [String: String]
    let options: [String: [String]]

    init(document: PortalHTML, id: String, page: URL, destination: URL) throws {
        let element = try document.one("form", id: id)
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
            throw SchoolSyncError.unsupportedPortalResponse
        }
        var fields: [String: String] = [:]
        var choices: [String: [String]] = [:]
        for input in element.descendants("input") where input["disabled"] == nil {
            guard let key = input["name"], !key.isEmpty, input["type"]?.lowercased() == "hidden" else { continue }
            guard fields[key] == nil else { throw SchoolSyncError.unsupportedPortalResponse }
            fields[key] = input["value"] ?? ""
        }
        for select in element.descendants("select") where select["disabled"] == nil {
            guard let key = select["name"], !key.isEmpty else { continue }
            let items = select.descendants("option").filter { $0["disabled"] == nil }
            let selected = items.filter { $0["selected"] != nil }
            guard fields[key] == nil, selected.count <= 1, let active = selected.first ?? items.first else {
                throw SchoolSyncError.unsupportedPortalResponse
            }
            choices[key] = items.map { $0["value"] ?? $0.text }
            fields[key] = active["value"] ?? active.text
        }
        self.element = element
        self.fields = fields
        self.options = choices
    }
}
