import Foundation

/// Minimum-cost matching between rows (tracks) and columns (detections),
/// the step ByteTrack does with `lap.lapjv(cost, extend_cost=True,
/// cost_limit=thresh)`.
///
/// The cost limit is handled the same way lapjv does it: the matrix is
/// padded so that leaving a row or column unmatched costs limit / 2 each,
/// which means a pair is only matched when its cost is below the limit.
/// The square problem is then solved exactly with the Hungarian method
/// (O(n^3); n is about 22 players plus a few officials, so this is tiny).
public enum Assignment {
    public struct Result: Equatable, Sendable {
        public var matches: [(row: Int, column: Int)]
        public var unmatchedRows: [Int]
        public var unmatchedColumns: [Int]

        public static func == (a: Result, b: Result) -> Bool {
            a.matches.map { [$0.row, $0.column] } == b.matches.map { [$0.row, $0.column] }
                && a.unmatchedRows == b.unmatchedRows && a.unmatchedColumns == b.unmatchedColumns
        }
    }

    /// `columns` is the number of detections. Pass it always: with no
    /// tracks the matrix has no rows, so its width can't say how many
    /// detections there are, and they must all come back unmatched.
    public static func solve(cost: [[Double]], columns: Int? = nil, limit: Double) -> Result {
        let rows = cost.count
        let cols = cost.first?.count ?? columns ?? 0
        if rows == 0 || cols == 0 {
            return Result(matches: [], unmatchedRows: Array(0..<rows), unmatchedColumns: Array(0..<cols))
        }
        let n = rows + cols
        // Anything at or over the limit can never be chosen over leaving
        // both sides unmatched (limit/2 + limit/2), so a large finite cost
        // is enough and keeps the arithmetic simple.
        let blocked = limit * 4 + 1_000
        var m = Array(repeating: Array(repeating: 0.0, count: n), count: n)
        for i in 0..<n {
            for j in 0..<n {
                if i < rows && j < cols {
                    let c = cost[i][j]
                    m[i][j] = (c.isFinite && c < limit) ? c : blocked
                } else if i < rows {
                    m[i][j] = (j - cols == i) ? limit / 2 : blocked
                } else if j < cols {
                    m[i][j] = (i - rows == j) ? limit / 2 : blocked
                } else {
                    m[i][j] = 0
                }
            }
        }
        let assignment = hungarian(m)
        var matches: [(row: Int, column: Int)] = []
        var matchedRows = Set<Int>(), matchedCols = Set<Int>()
        for i in 0..<rows {
            let j = assignment[i]
            if j < cols, cost[i][j].isFinite, cost[i][j] < limit {
                matches.append((row: i, column: j))
                matchedRows.insert(i)
                matchedCols.insert(j)
            }
        }
        return Result(matches: matches,
                      unmatchedRows: (0..<rows).filter { !matchedRows.contains($0) },
                      unmatchedColumns: (0..<cols).filter { !matchedCols.contains($0) })
    }

    /// Square Hungarian algorithm (potentials version, after e-maxx).
    /// Returns the column chosen for each row.
    static func hungarian(_ a: [[Double]]) -> [Int] {
        let n = a.count
        guard n > 0 else { return [] }
        let inf = Double.greatestFiniteMagnitude
        var u = Array(repeating: 0.0, count: n + 1)
        var v = Array(repeating: 0.0, count: n + 1)
        var p = Array(repeating: 0, count: n + 1)    // p[j] = row matched to column j (1-based)
        var way = Array(repeating: 0, count: n + 1)
        for i in 1...n {
            p[0] = i
            var j0 = 0
            var minv = Array(repeating: inf, count: n + 1)
            var used = Array(repeating: false, count: n + 1)
            repeat {
                used[j0] = true
                let i0 = p[j0]
                var delta = inf
                var j1 = 0
                for j in 1...n where !used[j] {
                    let cur = a[i0 - 1][j - 1] - u[i0] - v[j]
                    if cur < minv[j] { minv[j] = cur; way[j] = j0 }
                    if minv[j] < delta { delta = minv[j]; j1 = j }
                }
                for j in 0...n {
                    if used[j] { u[p[j]] += delta; v[j] -= delta } else { minv[j] -= delta }
                }
                j0 = j1
            } while p[j0] != 0
            repeat {
                let j1 = way[j0]
                p[j0] = p[j1]
                j0 = j1
            } while j0 != 0
        }
        var result = Array(repeating: 0, count: n)
        for j in 1...n where p[j] > 0 { result[p[j] - 1] = j - 1 }
        return result
    }
}
