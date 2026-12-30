struct EditOp: Equatable {
    enum Tag: String { case equal, delete, insert, replace }
    let tag: Tag
    let i: Int
    let k: Int
    let u: Int
    let v: Int
}

enum Alignment {
    static func align(_ raw: [String], _ edited: [String]) -> [EditOp] {
        var ids: [[UInt32]: Int] = [:]
        func id(_ word: String) -> Int {
            let scalars = word.unicodeScalars.map(\.value)
            if let known = ids[scalars] { return known }
            ids[scalars] = ids.count
            return ids.count - 1
        }
        let a = raw.map(id)
        let b = edited.map(id)
        return operations(matches(a, b), a.count, b.count)
    }

    private static func matches(_ a: [Int], _ b: [Int]) -> [(Int, Int)] {
        let m = a.count
        let n = b.count
        let width = n + 1
        var table = [Int](repeating: 0, count: (m + 1) * width)
        for i in stride(from: m - 1, through: 0, by: -1) {
            for j in stride(from: n - 1, through: 0, by: -1) {
                table[i * width + j] = a[i] == b[j]
                    ? 1 + table[(i + 1) * width + j + 1]
                    : max(table[(i + 1) * width + j], table[i * width + j + 1])
            }
        }
        var found: [(Int, Int)] = []
        var remaining = table[0]
        var i = 0
        var j = 0
        while remaining > 0, i < m {
            if let k = (j..<n).first(where: {
                a[i] == b[$0] && 1 + table[(i + 1) * width + $0 + 1] == remaining
            }) {
                found.append((i, k))
                j = k + 1
                remaining -= 1
            }
            i += 1
        }
        return found
    }

    private static func operations(_ matches: [(Int, Int)], _ m: Int, _ n: Int) -> [EditOp] {
        var ops: [EditOp] = []
        var i = 0
        var j = 0
        func gap(_ nextI: Int, _ nextJ: Int) {
            guard nextI > i || nextJ > j else { return }
            let tag: EditOp.Tag = nextI > i ? (nextJ > j ? .replace : .delete) : .insert
            ops.append(EditOp(tag: tag, i: i, k: nextI, u: j, v: nextJ))
        }
        var index = 0
        while index < matches.count {
            let (startI, startJ) = matches[index]
            gap(startI, startJ)
            var length = 1
            index += 1
            while index < matches.count, matches[index] == (startI + length, startJ + length) {
                length += 1
                index += 1
            }
            i = startI + length
            j = startJ + length
            ops.append(EditOp(tag: .equal, i: startI, k: i, u: startJ, v: j))
        }
        gap(m, n)
        return ops
    }
}
