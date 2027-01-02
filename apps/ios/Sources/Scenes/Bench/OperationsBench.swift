import simd

/// What brings the code out and keeps it running.
extension Bench {
    /// A branch leaves the line, gets its commits, and comes back to it.
    mutating func proposing() {
        let (part, _) = turn(5), leaving = 1 - ease(part, from: 0.94, to: 1), grown = ease(part, from: 0.04, to: 0.72), steps = 30
        slab(SIMD3(0, 2, 18), SIMD3(262, 4, 20), round: 10, edge: 1.6, inks.page)
        rail(from: SIMD3(-120, 8, 18), to: SIMD3(120, 8, 18), 6, inks.line)
        for dot in [-96.0, -64, 92] { ball(SIMD3(dot, 9, 18), 8, dot > 0 ? inks.pale : inks.line) }
        let still = self
        func way(_ x: Double) -> SIMD3<Double> {
            let out = still.ease(x, from: 0, to: 0.26) * (1 - still.ease(x, from: 0.74, to: 1))
            return SIMD3(-64 + 124 * x, 8 + 34 * out, 18 - 40 * out)
        }
        group(clear: leaving) { branch in
            for step in 0..<steps where Double(step) / Double(steps) < grown {
                branch.rail(from: way(Double(step) / Double(steps)), to: way(min(Double(step + 1) / Double(steps), grown)), 6, branch.inks.tint)
            }
            for (index, at) in [0.34, 0.5, 0.66].enumerated() where grown > at {
                branch.ball(way(at), 9 * branch.land(grown, from: at, to: at + 0.09), index == 2 ? branch.inks.tint : branch.inks.soft)
            }
            let met = branch.land(part, from: 0.7, to: 0.82)
            if part > 0.7 {
                branch.group(at: SIMD3(60, 11, 18), scale: max(met, 0.01)) {
                    $0.slab(.zero, SIMD3(30, 9, 30), round: 15, edge: 3, $0.inks.good)
                    $0.tick(SIMD3(-0.5, 5, 0), 6.5, $0.inks.page, drawn: $0.ease(part, from: 0.78, to: 0.88))
                }
            } else {
                branch.ball(way(grown), 6, branch.inks.tint)
            }
        }
    }

    /// A line of stations, as many done as the workflow has steps behind it.
    mutating func checking() {
        let stops = 5, (round, _) = turn(7), done = (share ?? ease(round, from: 0.02, to: 0.9)) * Double(stops), leaving = share == nil ? 1 - ease(round, from: 0.95, to: 1) : 1
        func at(_ stop: Double) -> Double { (stop - 2) * 52 }
        rail(from: SIMD3(at(0), 4, 0), to: SIMD3(at(4), 4, 0), 7, inks.pale)
        let reach = min(max(done - 0.5, 0), 4)
        group(clear: leaving) { line in
            if reach > 0 { line.rail(from: SIMD3(at(0), 4.6, 0), to: SIMD3(at(reach), 4.6, 0), 7, line.inks.good) }
        }
        for stop in 0..<stops {
            let part = min(max(done - Double(stop), 0), 1), isDone = part >= 1, isNow = part > 0 && !isDone, turned = share == nil && !isDone ? 0 : 1.0
            let high = isNow ? 4 + 2 * sin(time * 4) : 0
            group(at: SIMD3(at(Double(stop)), 8 + high, 0)) { disc in
                disc.slab(.zero, SIMD3(34, 12, 34), round: 17, edge: 3, isDone && leaving > 0.5 ? disc.inks.good : isNow ? disc.inks.soft : disc.inks.page)
                if isDone {
                    disc.tick(SIMD3(-0.5, 7, 0), 7.5, disc.inks.page, drawn: turned, clear: leaving)
                } else if isNow {
                    // As much of a ring as is done of this one, going round.
                    for bead in 0..<10 {
                        let way = Double(bead) / 10 * 2 * .pi + disc.time * 2.4
                        disc.ball(SIMD3(cos(way) * 10, 7.5, sin(way) * 10), 1.2 + 1.6 * Double(bead) / 10, disc.inks.tint)
                    }
                } else {
                    disc.ball(SIMD3(0, 6.5, 0), 3, disc.inks.line)
                }
            }
        }
    }

    /// Packages leave the workshop and land in the rack, whose lamps go on.
    mutating func deploying() {
        let units = 4, (part, count) = turn(1.7), filled = count % 6, leaving = filled == 5 ? 1 - ease(part, from: 0.4, to: 1) : 1
        // The workshop.
        slab(SIMD3(-94, 4, 4), SIMD3(74, 8, 62), round: 8, edge: 2.4, inks.page)
        slab(SIMD3(-94, 9, 4), SIMD3(52, 3, 42), round: 6, edge: 1, inks.pale)
        func high(_ unit: Int) -> Double { 13 + Double(unit) * 20 }
        // The rack.
        for x in [32.0, 120] { for z in [-26.0, 26] { slab(SIMD3(x, 46, z), SIMD3(5, 92, 5), round: 1.8, edge: 1.2, inks.pale) } }
        slab(SIMD3(76, 2, 0), SIMD3(100, 4, 62), round: 5, edge: 1.5, inks.pale)
        slab(SIMD3(76, 93, 0), SIMD3(100, 4, 62), round: 5, edge: 1.5, inks.page)
        for unit in 0..<units {
            let isThere = unit < filled, lit = isThere ? leaving : 0
            slab(SIMD3(76, high(unit), 0), SIMD3(80, 15, 52), round: 3, edge: 1.5, isThere && leaving > 0.5 ? inks.soft : inks.page)
            for lamp in 0..<3 {
                let blink = isThere && lit > 0.5 && sin(time * (3 + Double(lamp) * 1.7) + Double(unit * 3)) > (lamp == 0 ? -2 : -0.2)
                ball(SIMD3(46 + Double(lamp) * 8, high(unit), 26.5), 2.5, blink ? inks.good : inks.line)
            }
            for slot in 0..<6 { slab(SIMD3(78 + Double(slot) * 6, high(unit), 26.4), SIMD3(2, 8, 1.4), round: 0.6, edge: 0.4, isThere && lit > 0.5 ? inks.tint : inks.line) }
        }
        if filled < units {
            let made = land(part, from: 0, to: 0.22), fly = ease(part, from: 0.28, to: 0.86), from = SIMD3(-94.0, 21, 4), goal = SIMD3(76, high(filled), 44.0)
            let inside = ease(part, from: 0.84, to: 1)
            let at = from + (goal - from) * fly + SIMD3(0, sin(fly * .pi) * 34, -40 * inside)
            group(at: at, turn: .about(0, 1, 0, by: 180 * fly), scale: max(made * (1 - 0.3 * inside), 0.01), clear: 1 - inside) { $0.parcel(.zero, 25, $0.inks.tint, strap: $0.inks.page) }
        } else {
            group(at: SIMD3(-94, 21, 4), clear: leaving) { $0.tick(.zero, 11, $0.inks.good, drawn: filled == 4 ? $0.ease(part, from: 0.1, to: 0.5) : 1) }
        }
    }

    /// In a wall of packages, an old one goes out and a newer one comes into its place.
    mutating func upgrading() {
        let columns = 7, rows = 3, all = columns * rows, (part, count) = turn(1.9)
        func place(_ turn: Int) -> Int { ((turn * 8) % all + all) % all }
        func spot(_ index: Int) -> SIMD3<Double> { SIMD3((Double(index % columns) - 3) * 27, 15 + Double(index / columns) * 26, -6) }
        let now = place(count), round = count / all % 2 == 0, fresh = Set((0..<(count % all)).map { place(count - count % all + $0) })
        slab(SIMD3(0, 1, -2), SIMD3(214, 3, 56), round: 8, edge: 1, inks.pale)
        for index in 0..<all where index != now {
            let isFresh = fresh.contains(index) == round
            parcel(spot(index), 25, isFresh ? inks.tint : inks.soft, strap: inks.page)
        }
        let out = ease(part, from: 0.02, to: 0.4), down = ease(part, from: 0.24, to: 0.5), home = spot(now)
        parcel(home + SIMD3(0, -down * (home.y - 12), 44 * out), 25, round ? inks.soft : inks.tint, strap: inks.page, clear: 1 - ease(part, from: 0.36, to: 0.54), turn: .about(1, by: 50 * down))
        if part > 0.42 {
            let over = ease(part, from: 0.42, to: 0.72), back = land(part, from: 0.72, to: 0.92)
            parcel(SIMD3(home.x, home.y + 56 * (1 - over), home.z + 34 * (1 - back)), 25, round ? inks.tint : inks.soft, strap: inks.page, clear: ease(part, from: 0.42, to: 0.5))
        }
    }

    /// A machine that comes up.
    mutating func starting() {
        let (part, _) = turn(5), on = ease(part, from: 0.06, to: 0.16), filled = ease(part, from: 0.16, to: 0.58), ready = ease(part, from: 0.6, to: 0.68), leaving = 1 - ease(part, from: 0.94, to: 1)
        slab(SIMD3(0, 2.5, 6), SIMD3(66, 4, 40), round: 8, edge: 1.5, inks.pale)
        slab(SIMD3(0, 16, -2), SIMD3(22, 28, 5), round: 2.4, edge: 1.6, inks.pale)
        group(at: SIMD3(0, 58, 3), turn: .upright(leaning: 8)) { screen in
            screen.slab(.zero, SIMD3(142, 6, 82), round: 8, edge: 2, screen.inks.pale)
            screen.slab(SIMD3(0, 2.4, 0), SIMD3(134, 2.4, 74), round: 5, edge: 0.6, screen.inks.dark)
            screen.slab(SIMD3(0, 2.8, 0), SIMD3(134, 2.4, 74), round: 5, edge: 0.6, screen.inks.page, clear: on * leaving)
            let start = on * (1 - ready)
            screen.ball(SIMD3(0, 6, -8), 10 * screen.land(on, from: 0, to: 1), screen.inks.tint, clear: start)
            screen.rail(from: SIMD3(-32, 5, 18), to: SIMD3(32, 5, 18), 4.6, screen.inks.pale, clear: start)
            if filled > 0 { screen.rail(from: SIMD3(-32, 5.4, 18), to: SIMD3(-32 + 64 * filled, 5.4, 18), 4.8, screen.inks.tint, clear: start) }
            for window in 0..<3 {
                let begins = 0.62 + Double(window) * 0.07, up = screen.land(part, from: begins, to: begins + 0.13)
                guard part > begins else { continue }
                let at = [SIMD3(-32.0, 9, -6), SIMD3(28, 13, -12), SIMD3(16, 17, 16)][window], size = [SIMD3(54.0, 4, 50), SIMD3(56, 4, 34), SIMD3(58, 4, 28)][window]
                screen.group(at: at, scale: max(up, 0.01), clear: leaving) {
                    $0.slab(.zero, size, round: 4, edge: 1.3, [$0.inks.soft, $0.inks.pale, $0.inks.tint][window])
                    for line in 0..<2 { $0.rail(from: SIMD3(-size.x / 2 + 8, 2.6, -size.z / 2 + 9 + Double(line) * 8), to: SIMD3(size.x / 2 - 12 - Double(line) * 12, 2.6, -size.z / 2 + 9 + Double(line) * 8), 3, window == 1 ? $0.inks.line : $0.inks.page) }
                }
            }
        }
    }

    /// An app that is being built: each file that is compiled becomes a piece of a phone, which is put together layer by layer. How much of it
    /// stands is how far the build is.
    mutating func building() {
        let layers = 5, across = 3, down = 5, cells = across * down, (round, _) = turn(12)
        // Without a known end it is put together over and over.
        let done = min(max(share ?? ease(round, from: 0, to: 0.9), 0), 1), leaving = share == nil ? 1 - ease(round, from: 0.95, to: 1) : 1, standing = done * Double(layers)
        let width = 54.0, long = 94.0, middle = SIMD3(62.0, 0, 0), lie = simd_quatd.about(0, 1, 0, by: 58)
        let still = self
        func high(_ layer: Int) -> Double {
            let part = min(max(standing - Double(layer), 0), 1)
            return 6 + Double(layer) * 7 + (1 - still.land(part, from: 0.88, to: 1)) * (20 + 1.5 * sin(still.time * 2))
        }
        func cell(_ index: Int) -> SIMD3<Double> { SIMD3((Double(index % across) - 1) * 16, 3.6, (Double(index / across) - 2) * 17.4) }

        // The belt with the files. Each waits its turn and leaves from the end.
        let (part, count) = turn(0.95), isOver = standing >= Double(layers) - 0.001, along = isOver ? 0 : ease(part, from: 0.1, to: 0.7)
        slab(SIMD3(-84, 5, 6), SIMD3(112, 7, 46), round: 5, edge: 3.2, inks.page)
        for place in 0..<4 {
            let x = -44 - (Double(place) - along + 1) * 27 + 27, clear = ease(x, from: -138, to: -118) * (isOver ? 0.999 : 1)
            guard x < -43 || isOver else { continue }
            group(at: SIMD3(x, 11, 6), clear: clear) { file in
                file.slab(.zero, SIMD3(21, 3.4, 30), round: 3.5, edge: 1.2, place == 0 ? file.inks.tint : file.inks.soft)
                for line in 0..<3 {
                    file.rail(from: SIMD3(-6.5, 2, -8 + Double(line) * 7), to: SIMD3(-2 + file.chance((count + place) * 5 + line) * 8, 2, -8 + Double(line) * 7), 2, file.inks.page)
                }
            }
        }

        group(at: middle, turn: lie, clear: leaving) { phone in
            for layer in 0..<layers {
                let part = standing - Double(layer)
                guard part > 0 else { continue }
                phone.group(at: SIMD3(0, high(layer), 0)) { sheet in
                    sheet.slab(.zero, SIMD3(width, 5, long), round: 10, edge: 1.5, layer == 0 ? sheet.inks.dark : layer % 2 == 1 ? sheet.inks.soft : sheet.inks.page)
                    if part < 1 {
                        for index in 0..<cells where Double(index + 1) <= part * Double(cells) { sheet.slab(cell(index), SIMD3(14, 3, 15.4), round: 2.6, edge: 0.9, sheet.inks.tint) }
                    } else if layer == layers - 1 {
                        // The glass, with the app on it.
                        sheet.slab(SIMD3(0, 2.6, 0), SIMD3(width - 6, 1.6, long - 6), round: 7.5, edge: 0.5, sheet.inks.page)
                        sheet.slab(SIMD3(0, 4, -24), SIMD3(38, 2.4, 28), round: 5, edge: 0.9, sheet.inks.tint)
                        for side in [-10.25, 10.25] { sheet.slab(SIMD3(side, 4, 3), SIMD3(17.5, 2.4, 18), round: 4, edge: 0.9, sheet.inks.soft) }
                        for line in 0..<2 { sheet.rail(from: SIMD3(-17, 4, 20 + Double(line) * 9), to: SIMD3(line == 0 ? 17 : 4, 4, 20 + Double(line) * 9), 3.4, sheet.inks.line) }
                    }
                }
            }
        }
        if isOver {
            group(at: middle + SIMD3(44, 46, 20), turn: .upright(leaning: 20)) {
                $0.slab(.zero, SIMD3(26, 7, 26), round: 13, edge: 2.4, $0.inks.good)
                $0.tick(SIMD3(-0.5, 4.4, 0), 6, $0.inks.page)
            }
        } else {
            // From the belt to where the next piece goes.
            let layer = Int(standing), next = min(Int((standing - Double(layer)) * Double(cells)), cells - 1), goal = middle + lie.act(cell(next)) + SIMD3(0, high(layer), 0)
            for back in 0..<2 {
                let (gone, _) = turn(0.95, after: 0.12 + Double(back) * 0.3), fly = ease(gone), from = SIMD3(-44.0, 14, 6)
                let size = simd_mix(SIMD3(21, 3.4, 30.0), SIMD3(14, 3, 15.4), SIMD3(repeating: fly))
                slab(from + (goal - from) * fly + SIMD3(0, sin(fly * .pi) * 40, 0), size, round: 3, edge: 1, inks.tint, clear: leaving * ease(gone, from: 0, to: 0.08), turn: simd_slerp(simd_quatd(ix: 0, iy: 0, iz: 0, r: 1), lie, fly) * .about(1, by: 360 * fly))
            }
        }
    }
}
