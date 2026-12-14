import Foundation

/// "Free rules" mode (two players only): chess rules are switched off. Any piece can jump
/// to any square that does not hold a piece of its own side, kings can be captured, a
/// piece that reaches the far rank may become any piece (even a pawn), and nothing ends
/// the game by itself: the players resign or agree a draw.
extension Position {
    /// Squares the piece on `sq` may go to.
    func freeTargets(from sq: Int) -> Set<Int> {
        guard let piece = board[sq] else { return [] }
        var out = Set<Int>()
        for to in 0..<64 where to != sq {
            if let other = board[to], other.side == piece.side { continue }
            out.insert(to)
        }
        return out
    }

    /// True when `piece` landing on `to` may promote (any piece except a king).
    func freeCanPromote(_ piece: Piece, to: Int) -> Bool {
        guard piece.type != .king else { return false }
        return piece.side == .white ? to >= 56 : to < 8
    }

    /// If `m` is a castling move (king e1/e8 to g/c with the right still held and a clear path),
    /// the rook's move; nil otherwise.
    func castleRookMove(_ m: Move) -> (from: Int, to: Int)? {
        guard let k = board[m.from], k.type == .king, m.promotion == nil else { return nil }
        let base = k.side == .white ? 0 : 56
        guard m.from == base + 4 else { return nil }
        if m.to == base + 6, k.side == .white ? castleWK : castleBK,
           board[base + 7] == Piece(.rook, k.side), board[base + 5] == nil {
            return (base + 7, base + 5)
        }
        if m.to == base + 2, k.side == .white ? castleWQ : castleBQ,
           board[base] == Piece(.rook, k.side), board[base + 1] == nil, board[base + 3] == nil {
            return (base, base + 3)
        }
        return nil
    }

    func makeFree(_ m: Move) -> Position {
        var p = self
        guard let piece = board[m.from] else { return p }
        let captured = board[m.to]
        p.board[m.from] = nil
        if let promo = m.promotion {
            p.board[m.to] = Piece(promo, piece.side)
        } else {
            p.board[m.to] = piece
        }
        if let rook = castleRookMove(m) {
            p.board[rook.to] = p.board[rook.from]
            p.board[rook.from] = nil
        }
        // Castling rights are lost when a king or rook leaves, or a rook is taken, on its home square.
        for sq in [m.from, m.to] {
            switch sq {
            case 4: p.castleWK = false; p.castleWQ = false
            case 60: p.castleBK = false; p.castleBQ = false
            case 7: p.castleWK = false
            case 0: p.castleWQ = false
            case 63: p.castleBK = false
            case 56: p.castleBQ = false
            default: break
            }
        }
        p.epSquare = nil
        p.halfmove = (piece.type == .pawn || captured != nil) ? 0 : halfmove + 1
        if turn == .black { p.fullmove += 1 }
        p.turn = turn.opposite
        return p
    }

    /// Long algebraic notation, e.g. "Qd1-h5", "Nb1xe5", "e7-e8=Q".
    func sanFree(_ m: Move) -> String {
        guard let piece = board[m.from] else { return m.uci }
        if let rook = castleRookMove(m) { return rook.from > m.from ? "O-O" : "O-O-O" }
        var s = piece.type.sanLetter + squareName(m.from)
        s += board[m.to] != nil ? "x" : "-"
        s += squareName(m.to)
        if let promo = m.promotion {
            s += "=" + (promo == .pawn ? "P" : promo.sanLetter)
        }
        return s
    }

    /// Reads a UCI move in free mode (promotion letters q r b n p).
    func freeMove(fromUCI uci: String) -> Move? {
        let chars = Array(uci.lowercased())
        guard chars.count >= 4,
              let from = squareIndex(String(chars[0...1])),
              let to = squareIndex(String(chars[2...3])),
              let piece = board[from], from != to else { return nil }
        if let other = board[to], other.side == piece.side { return nil }
        var promo: PieceType? = nil
        if chars.count >= 5 {
            switch chars[4] {
            case "q": promo = .queen
            case "r": promo = .rook
            case "b": promo = .bishop
            case "n": promo = .knight
            case "p": promo = .pawn
            default: return nil
            }
        }
        return Move(from: from, to: to, promotion: promo)
    }

    /// Material (pawns) of `side` minus the other side; kings count 0.
    func freeMaterialBalance() -> Int {
        var total = 0
        for sq in 0..<64 {
            guard let p = board[sq] else { continue }
            total += p.side == .white ? p.type.value : -p.type.value
        }
        return total
    }
}

/// Free-rules games cannot be judged by the engine, so the player labels each move by hand.
/// A new review starts with every move set to "Tốt"; accuracy and counts follow the labels.
enum FreeRulesReview {
    private static func accuracy(_ cls: MoveClass) -> Double {
        switch cls {
        case .brilliant, .great, .best: return 100
        case .excellent: return 95
        case .good, .book, .forced: return 85
        case .inaccuracy: return 60
        case .mistake, .miss: return 35
        case .blunder: return 10
        }
    }

    static func analyze(record: GameRecord) throws -> GameReview {
        let replay = record.replay()
        guard !replay.moves.isEmpty else {
            throw AnalysisError(message: "Ván cờ này chưa có nước đi nào để phân tích.")
        }
        return build(record: record, classes: Array(repeating: .good, count: replay.moves.count))
    }

    /// Rebuilds the review from one label per move.
    static func build(record: GameRecord, classes: [MoveClass]) -> GameReview {
        let replay = record.replay()
        var reviews: [MoveReview] = []
        var whiteAcc: [Double] = []
        var blackAcc: [Double] = []
        var whiteCounts: [String: Int] = [:]
        var blackCounts: [String: Int] = [:]
        for (i, move) in replay.moves.enumerated() {
            let cls = i < classes.count ? classes[i] : .good
            let acc = accuracy(cls)
            reviews.append(MoveReview(ply: i, san: replay.sans[i], uci: move.uci, classification: cls,
                                      lossPercent: 100 - acc, accuracy: acc, bestUCI: nil, bestSAN: nil))
            if replay.positions[i].turn == .white {
                whiteAcc.append(acc)
                whiteCounts[cls.rawValue, default: 0] += 1
            } else {
                blackAcc.append(acc)
                blackCounts[cls.rawValue, default: 0] += 1
            }
        }
        func mean(_ v: [Double]) -> Double { v.isEmpty ? 100 : v.reduce(0, +) / Double(v.count) }
        let evals = replay.positions.map { Eval(cp: max(-3000, min(3000, $0.freeMaterialBalance() * 100)), mate: nil) }
        return GameReview(moves: reviews, evals: evals,
                          whiteAccuracy: mean(whiteAcc), blackAccuracy: mean(blackAcc),
                          whiteCounts: whiteCounts, blackCounts: blackCounts,
                          opening: nil, engine: "Gán nhãn thủ công (luật tự do)",
                          depth: 0, generatedAt: Date())
    }
}
