import Foundation
import WikiContract

extension SchoolParsers {
    private struct GradeList: Decodable {
        let courses: [Grade]
        let provider: String?
    }

    private struct Grade: Decodable {
        let term, code, name, score, credit, point, makeupTerm, attempt, mark: String

        init(columns: [String: String]) {
            term = columns["开课学期"] ?? ""
            code = columns["课程编号"] ?? ""
            name = columns["课程名称"] ?? ""
            score = columns["成绩"] ?? ""
            credit = columns["学分"] ?? ""
            point = columns["绩点"] ?? ""
            makeupTerm = columns["补重学期"] ?? ""
            attempt = columns["考试性质"] ?? ""
            mark = columns["成绩标识"] ?? ""
        }

        private enum CodingKeys: String, CodingKey {
            case term, code, name, score, credit, point, makeupTerm, attempt, mark
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            func text(_ key: CodingKeys) throws -> String {
                if let value = try? fields.decode(Decimal.self, forKey: key) { return String(describing: value) }
                return try fields.decodeIfPresent(String.self, forKey: key)?.trimmed ?? ""
            }
            term = try text(.term)
            code = try text(.code)
            name = try text(.name)
            guard fields.contains(.score) else { throw SchoolSyncError.parseFailure }
            score = try text(.score)
            credit = try text(.credit)
            point = try text(.point)
            makeupTerm = try text(.makeupTerm)
            attempt = try text(.attempt)
            mark = try text(.mark)
        }

        func entry(index: Int, expected: String?) throws -> LocalGradeEntry {
            guard validTerm(term), expected == nil || expected == term, !code.isEmpty, !name.isEmpty else {
                throw SchoolSyncError.parseFailure
            }
            let kind: GradeAttemptType
            let label = attempt + mark
            if label.contains("重修") || label.contains("重考") || label.lowercased().contains("retake") {
                kind = .retake
            } else if label.contains("补考") || label.lowercased().contains("makeup") {
                kind = .makeup
            } else { kind = .regular }
            // Keep the school's wording. It explains a row that carries no grade point.
            let ordinary = ["", "正常考试", "正常"].contains(attempt)
            let status = [ordinary ? "" : attempt, mark].filter { !$0.isEmpty }
            return LocalGradeEntry(id: rowID(term: term, index: index, grade: true), term: term, code: code, name: name,
                                   credit: credit, point: point, attemptType: kind, scoreText: score,
                                   note: status.joined(separator: " · "),
                                   replacementTerm: makeupTerm.isEmpty ? nil : makeupTerm)
        }
    }

    public static func grades(_ source: String, termId: String? = nil, online: Bool = false) throws -> SchoolSyncedGrades {
        let grades: [Grade]
        if source.trimmed.hasPrefix("{") {
            let list = try payload(GradeList.self, source: source)
            grades = list.courses
            // The page states “未查询到数据”. An anonymous empty list says nothing about the account.
            guard !online || !grades.isEmpty || ["wust", "wust-local"].contains(list.provider ?? "") else {
                throw SchoolSyncError.at(.unverifiedSource, .parseFailure)
            }
        } else {
            let document = try PortalHTML.parse(source)
            SchoolSyncTrace.current?.flag(.gradeTable, document.descendants("table").contains { $0["id"] == "dataList" })
            do { grades = try gradeTable(document) } catch { throw SchoolSyncError.at(.gridShape, .parseFailure) }
        }
        guard grades.count <= 4_096 else { throw SchoolSyncError.parseFailure }
        return try SchoolSyncedGrades(entries: grades.enumerated().map { try $1.entry(index: $0, expected: termId) })
    }

    private static func gradeTable(_ document: PortalHTML) throws -> [Grade] {
        let table = try document.one("table", id: "dataList")
        let rows = table.tableRows
        guard let header = rows.first, header.cells.allSatisfy({ $0.tag == "th" }) else {
            throw SchoolSyncError.parseFailure
        }
        let keys = header.cells.map { $0.text.filter { !$0.isWhitespace } }
        guard Set(keys).count == keys.count, !keys.contains(""),
              ["开课学期", "课程编号", "课程名称", "成绩"].allSatisfy(keys.contains) else {
            throw SchoolSyncError.parseFailure
        }
        let morePages = document.descendants().contains { node in
            guard ["a", "button", "input"].contains(node.tag), node["disabled"] == nil,
                  node["aria-disabled"] != "true" else { return false }
            let label = node.text.isEmpty ? node["value"] ?? node["title"] ?? node["aria-label"] ?? "" : node.text
            return node["rel"] == "next" || ["下页", "下一页", "末页", "尾页"].contains(label)
        }
        let text = document.text
        guard !morePages,
              !text.matches(of: #/(?:共|第\s*[0-9]+\s*/)\s*([0-9]+)\s*页/#).contains(where: { Int($0.1) != 1 }) else {
            throw SchoolSyncError.parseFailure
        }
        var values: [Grade] = []
        var explicitEmpty = false
        for row in rows.dropFirst() {
            let cells = row.cells
            if cells.isEmpty && row.text.isEmpty { continue }
            guard !explicitEmpty else { throw SchoolSyncError.parseFailure }
            if cells.count == 1, cells[0].text == "未查询到数据", cells[0]["colspan"] == String(keys.count), values.isEmpty {
                explicitEmpty = true
                continue
            }
            guard cells.count == keys.count, cells.allSatisfy({
                ($0["rowspan"] ?? "1") == "1" && ($0["colspan"] ?? "1") == "1"
            }) else { throw SchoolSyncError.parseFailure }
            let columns = Dictionary(uniqueKeysWithValues: zip(keys, cells.map(\.rendered)))
            values.append(Grade(columns: columns))
        }
        guard !values.isEmpty || explicitEmpty,
              text.matches(of: /共\s*([0-9]+)\s*条/).allSatisfy({ Int($0.1) == values.count }) else {
            throw SchoolSyncError.parseFailure
        }
        return values
    }
}
