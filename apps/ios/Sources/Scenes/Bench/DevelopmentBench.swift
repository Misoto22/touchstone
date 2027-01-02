import simd

/// Work on the code. A page is laid out as it lies there, with its foot towards whoever looks, and is then stood up.
extension Bench {
    /// A sheet of paper with lines on it.
    mutating func page(_ width: Double, _ height: Double, lines: Int, seed: Int = 0, line: SIMD3<Float>? = nil) {
        slab(.zero, SIMD3(width, 3, height), round: 5, edge: 1, inks.page)
        for row in 0..<lines {
            let inset = [0.0, 0, 6, 12, 12, 6][(row + seed * 5) % 6], long = (0.35 + 0.6 * chance(seed * 31 + row)) * (width - 18 - inset)
            rail(from: SIMD3(-width / 2 + 9 + inset, 2, -height / 2 + 11 + Double(row) * 8.5), to: SIMD3(-width / 2 + 9 + inset + long, 2, -height / 2 + 11 + Double(row) * 8.5), 3, line ?? inks.line)
        }
    }

    /// Pages come in from the right, a glass goes over each, and they pile up on the left.
    mutating func reading() {
        let (part, count) = turn(3.4), step = ease(part, from: 0, to: 0.26)
        for place in 0..<5 {
            // Nought stands in the middle. Those before it lie on the pile, those behind it wait.
            let at = Double(place) - 1 - step
            let laid = ease(-at, from: 0.05, to: 1), coming = max(at, 0), leaving = at < -1 ? 1 - ease(-at, from: 1.4, to: 2) : 1
            group(at: SIMD3(at < 0 ? -92 * laid : coming * 62, 40 - 37 * laid + Double(max(0, -at)) + 26 * sin(laid * .pi), coming * -34 + 4 * laid), turn: .about(0, 1, 0, by: 10 * laid) * .about(1, by: 74 * (1 - laid)), clear: min(leaving, 1 - ease(coming, from: 2.2, to: 3))) {
                $0.page(56, 72, lines: 7, seed: count + place)
            }
        }
        for under in 0..<3 { slab(SIMD3(-92 + chance(under) * 4, 1 + Double(under) * 0.2, 4 + chance(under + 7) * 4), SIMD3(56, 2, 72), round: 5, inks.pale, turn: .about(0, 1, 0, by: 6 + Double(under) * 3)) }
        let look = ease(part, from: 0.24, to: 0.34) * (1 - ease(part, from: 0.9, to: 1)), down = ease(part, from: 0.3, to: 0.9)
        group(at: SIMD3(8 + sin(down * .pi * 4) * 13, 62 - 42 * down + 4 * (1 - look), 26 + 10 * (1 - look)), turn: .upright(leaning: 20)) { $0.glass(15) }
    }

    /// A glass to look through, seen from the front.
    private mutating func glass(_ radius: Double) {
        slab(.zero, SIMD3(radius * 2, 1.4, radius * 2), round: radius, edge: 0.7, inks.soft, clear: 0.35)
        let steps = 28
        for step in 0..<steps {
            let a = Double(step) / Double(steps) * 2 * .pi, b = Double(step + 1) / Double(steps) * 2 * .pi
            rail(from: SIMD3(cos(a) * radius, 0, sin(a) * radius), to: SIMD3(cos(b) * radius, 0, sin(b) * radius), 4, inks.tint)
        }
        rail(from: SIMD3(radius * 0.76, 0, radius * 0.76), to: SIMD3(radius * 1.55, 0, radius * 1.55), 6, inks.tint)
    }

    /// A computer on which a line goes out and new ones are written, with the keys that are pressed for it.
    mutating func writing() {
        let (part, count) = turn(1.5), up = ease(part, from: 0, to: 0.2), width = 150.0
        slab(SIMD3(0, 3, 26), SIMD3(width, 5, 62), round: 9, edge: 2, inks.pale)
        for row in 0..<4 {
            for column in 0..<12 {
                let key = row * 12 + column, press = turn(0.19, after: Double(row) * 0.05), isDown = Int(chance(press.count * 7 + row) * 30) == column && part > 0.2 && part < 0.94
                let sunk = isDown ? sin(press.part * .pi) * 1.6 : 0
                slab(SIMD3(-60.5 + Double(column) * 11, 6.4 - sunk, 8 + Double(row) * 8), SIMD3(9, 2.6, 6.2), round: 1.8, edge: 0.7, isDown ? inks.tint : key % 17 == 0 ? inks.soft : inks.page)
            }
        }
        slab(SIMD3(0, 5.8, 47), SIMD3(44, 1, 13), round: 3, edge: 0.4, inks.page)
        group(at: SIMD3(0, 47, -12), turn: .upright(leaning: 16)) { screen in
            screen.slab(.zero, SIMD3(width, 4, 92), round: 7, edge: 1.5, screen.inks.pale)
            screen.slab(SIMD3(0, 1.6, 0), SIMD3(width - 7, 2.6, 85), round: 4.5, edge: 0.6, screen.inks.page)
            for row in 0..<6 {
                let line = count + row, kind = line % 5, z = -33 + (Double(row) - up) * 12.5 + 12.5
                // Above the top they have gone, below the last there is none yet.
                let clear = screen.ease(z, from: -42, to: -32), isNew = kind < 2
                var x = -62.0 + [0, 9, 9, 18, 9][kind], left = row == 5 ? screen.ease(part, from: 0.22, to: 0.92) * 120 : 999
                if z > 42 { continue }
                if isNew { screen.slab(SIMD3(0, 2.9, z), SIMD3(width - 14, 0.8, 11), round: 3, edge: 0.3, screen.inks.goodSoft, clear: clear) }
                for piece in 0..<3 {
                    let long = 12 + screen.chance(line * 7 + piece) * 24, shown = min(long, left)
                    if shown > 0 { screen.rail(from: SIMD3(x, 4, z), to: SIMD3(x + shown, 4, z), 4.4, isNew ? screen.inks.good : piece == 0 ? screen.inks.tint : screen.inks.line, clear: clear) }
                    if row == 5, left <= long || piece == 2 {
                        if sin(screen.time * 9) > -0.3 { screen.slab(SIMD3(x + shown + 6, 4.4, z), SIMD3(2.2, 3, 10), round: 1, edge: 0.6, screen.inks.tint) }
                        break
                    }
                    left -= long + 8
                    x += long + 8
                }
            }
        }
    }

    /// Every test is a tile that turns over when it has passed.
    mutating func testing() {
        let columns = 11, rows = 4, all = columns * rows, (part, _) = turn(5.6)
        let done = ease(part, from: 0.02, to: 0.8) * Double(all + 4), leaving = 1 - ease(part, from: 0.93, to: 1)
        for index in 0..<all {
            let x = (Double(index % columns) - 5) * 22, z = (Double(index / columns) - 1.5) * 22
            // Several run at once, and do not end in the order they began in.
            let began = Double(index) + (chance(index) - 0.5) * 7, passed = min(max((done - began) / 2.4, 0), 1) * leaving
            let isNext = passed <= 0 && began > done && began - done < 3 && part < 0.82, lift = isNext ? 2.5 + 1.5 * sin(time * 9 + Double(index)) : 0
            group(at: SIMD3(x, 5 + sin(passed * .pi) * 24 + lift, z), turn: .about(1, by: 180 * ease(passed))) { tile in
                tile.slab(SIMD3(0, 2, 0), SIMD3(18, 4, 18), round: 4.5, edge: 1.3, isNext ? tile.inks.soft : tile.inks.page)
                tile.slab(SIMD3(0, -2, 0), SIMD3(18, 4, 18), round: 4.5, edge: 1.3, passed > 0.02 ? tile.inks.good : tile.inks.pale)
                if passed > 0.3 { tile.group(at: SIMD3(0, -4.4, 0), turn: .about(1, by: 180)) { $0.tick(.zero, 4.2, $0.inks.page, drawn: $0.ease(passed, from: 0.5, to: 1)) } }
            }
        }
    }

    /// What was and what is to be, side by side, with a light that goes over both and then a seal.
    mutating func reviewing() {
        let (part, _) = turn(5), sweep = ease(part, from: 0.05, to: 0.52)
        for side in 0..<2 {
            group(at: SIMD3(side == 0 ? -46 : 46, 42, 0), turn: .about(0, 1, 0, by: side == 0 ? 8 : -8) * .upright(leaning: 18)) { page in
                page.slab(.zero, SIMD3(82, 4, 82), round: 7, edge: 1.3, page.inks.page)
                for line in 0..<7 {
                    let z = -30 + Double(line) * 10, changed = line == 2 || line == 3 || line == 5, raised = changed ? max(0, 1 - abs((sweep * 78 - 37) - z) / 14) * 4 : 0
                    if changed { page.slab(SIMD3(0, 2.4 + raised, z), SIMD3(74, 1.6, 9), round: 3, edge: 0.6, side == 0 ? page.inks.pale : page.inks.goodSoft) }
                    let long = 18 + page.chance(line * 5 + (changed ? side * 3 : 0)) * 42
                    page.rail(from: SIMD3(-31, 3.2 + raised, z), to: SIMD3(-31 + long, 3.2 + raised, z), 3.6, changed && side == 1 ? page.inks.good : page.inks.line)
                }
            }
        }
        if part < 0.56 {
            let y = 78 - sweep * 74, clear = ease(part, from: 0, to: 0.06) * (1 - ease(part, from: 0.5, to: 0.56))
            rail(from: SIMD3(-96, y, 8 + (78 - y) * 0.3), to: SIMD3(96, y, 8 + (78 - y) * 0.3), 4.5, inks.tint, clear: clear)
        }
        if part > 0.58 {
            let down = ease(part, from: 0.58, to: 0.68), leaving = 1 - ease(part, from: 0.95, to: 1), bounce = land(part, from: 0.6, to: 0.74)
            group(at: SIMD3(74, 24, 24 + 50 * (1 - down)), turn: .upright(leaning: 18), scale: max(0.6 + 0.4 * bounce, 0.01), clear: min(down * 2, 1) * leaving) {
                $0.slab(.zero, SIMD3(34, 7, 34), round: 17, edge: 2.4, $0.inks.good)
                $0.tick(SIMD3(-0.5, 4.4, 0), 7.5, $0.inks.page, drawn: $0.ease(part, from: 0.68, to: 0.8))
            }
        }
    }

    /// A question and an answer, by turns.
    mutating func talking() {
        let (part, _) = turn(4.6), leaving = 1 - ease(part, from: 0.94, to: 1)
        for side in 0..<2 {
            let start = side == 0 ? 0.0 : 0.42, pop = land(part, from: start, to: start + 0.12), isMine = side == 1
            guard part > start else { continue }
            let written = ease(part, from: start + 0.17, to: start + 0.36), words = isMine ? inks.tint : inks.line
            group(at: SIMD3(isMine ? 34 : -34, isMine ? 25 : 64, isMine ? 20 : -14), turn: .about(0, 1, 0, by: isMine ? -7 : 9) * .upright(leaning: 12), scale: max(pop, 0.01), clear: leaving) { bubble in
                bubble.slab(.zero, SIMD3(124, 9, 36), round: 16, edge: 3.5, isMine ? bubble.inks.soft : bubble.inks.page)
                bubble.slab(SIMD3(isMine ? 48 : -48, 0, 15), SIMD3(15, 7.5, 15), round: 3.5, edge: 2.5, isMine ? bubble.inks.soft : bubble.inks.page, turn: .about(0, 1, 0, by: 45))
                if written == 0 {
                    for dot in 0..<3 { bubble.ball(SIMD3(Double(dot - 1) * 13, 7 + max(0, sin(bubble.time * 8 - Double(dot) * 0.9)) * 6, 0), 3.8, words) }
                } else {
                    bubble.rail(from: SIMD3(-47, 5, -6), to: SIMD3(-47 + 94 * min(written * 2, 1), 5, -6), 4.6, words)
                    if written > 0.5 { bubble.rail(from: SIMD3(-47, 5, 6), to: SIMD3(-47 + 60 * (written * 2 - 1), 5, 6), 4.6, words) }
                }
            }
        }
    }
}
