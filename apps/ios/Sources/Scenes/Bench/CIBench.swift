import simd

/// What a check on GitHub is at, told by the step that runs.
extension Bench {
    /// A box with a strap around it.
    mutating func parcel(_ at: SIMD3<Double>, _ size: Double, _ colour: SIMD3<Float>, strap: SIMD3<Float>, clear: Double = 1, turn: simd_quatd? = nil) {
        group(at: at, turn: turn, clear: clear) {
            $0.slab(.zero, SIMD3(size, size * 0.82, size), round: size * 0.12, edge: size * 0.07, colour)
            $0.slab(.zero, SIMD3(size * 0.2, size * 0.86, size * 1.04), round: 0.8, edge: 0.5, strap)
        }
    }

    /// Packages come down a belt and fill the shelf.
    mutating func installing() {
        let (part, count) = turn(1.15), filled = count % 11, slots = 8, leaving = filled < 8 ? 1 : filled == 10 ? 1 - ease(part, from: 0.3, to: 1) : 1
        func spot(_ index: Int) -> SIMD3<Double> { SIMD3(38 + Double(index % 4) * 25, index < 4 ? 17 : 51, -4) }
        // The belt: what lies on it moves on by one place while one leaves it.
        slab(SIMD3(-62, 7, 12), SIMD3(128, 8, 32), round: 4, edge: 3.6, inks.pale)
        for leg in [-112.0, -12] { slab(SIMD3(leg, 2, 12), SIMD3(8, 6, 26), round: 2, inks.line) }
        let isRunning = filled < slots, along = isRunning ? ease(part, from: 0.1, to: 0.9) : 0
        for rib in 0..<9 { slab(SIMD3(-120 + (Double(rib) + along) * 14, 11.2, 12), SIMD3(1.6, 0.8, 29), round: 0.7, edge: 0.3, inks.line, clear: rib == 8 ? 1 - along : rib == 0 ? along : 1) }
        for place in 0..<4 where filled + place < slots + 3 {
            let x = -14 - (Double(place) - along + 1) * 32, clear = ease(x, from: -126, to: -112)
            if x < -14 { parcel(SIMD3(x, 20, 12), 18, place % 2 == 0 ? inks.tint : inks.soft, strap: inks.page, clear: clear) }
        }
        for board in 0..<3 { slab(SIMD3(75.5, 4 + Double(board) * 34, -4), SIMD3(108, 4, 30), round: 3, edge: 1, inks.page) }
        for side in [22.5, 128.5] { slab(SIMD3(side, 38, -4), SIMD3(4, 74, 30), round: 1.8, edge: 1, inks.page) }
        for index in 0..<min(filled, slots) { parcel(spot(index), 19, index % 2 == 0 ? inks.tint : inks.soft, strap: inks.page, clear: leaving) }
        if isRunning {
            let fly = ease(part, from: 0.05, to: 0.72), goal = spot(filled), from = SIMD3(-14.0, 20, 12)
            // Over the front of the shelf and then in.
            let at = from + (goal - from) * fly + SIMD3(0, sin(fly * .pi) * 22, sin(fly * .pi) * 34)
            parcel(at, 18 + fly, filled % 2 == 0 ? inks.tint : inks.soft, strap: inks.page, turn: .about(0, 1, 0, by: 90 * fly))
        }
    }

    /// A ruler goes down a page, and crooked lines behind it stand straight.
    mutating func linting() {
        let (part, count) = turn(4.4), down = ease(part, from: 0.08, to: 0.8), leaving = 1 - ease(part, from: 0.94, to: 1), coming = ease(part, from: 0, to: 0.06)
        group(at: SIMD3(0, 41, 0), turn: .upright(leaning: 26)) { page in
            page.slab(.zero, SIMD3(170, 4, 88), round: 8, edge: 1.4, page.inks.page)
            let ruler = -46 + down * 92
            for line in 0..<7 {
                let z = -33 + Double(line) * 11, straight = page.ease(ruler - z, from: 0, to: 16), inset = [0.0, 10, 20, 20, 10, 10, 0][line]
                let long = 46 + page.chance(count * 13 + line) * 66, off = (page.chance(line * 3 + count) - 0.5)
                let bend = simd_quatd.about(0, 1, 0, by: off * 22 * (1 - page.land(straight, from: 0, to: 1)))
                page.group(at: SIMD3(-66 + inset * (0.3 + 0.7 * straight) + long / 2, 3.4, z), turn: bend, clear: leaving * coming) {
                    $0.rail(from: SIMD3(-long / 2, 0, 0), to: SIMD3(long / 2, 0, 0), 4.6, straight > 0.5 ? $0.inks.tint : $0.inks.line)
                }
                if straight > 0.6 { page.group(at: SIMD3(72, 3.4, z), clear: leaving) { $0.tick(.zero, 3.4, $0.inks.good, drawn: $0.ease(straight, from: 0.6, to: 1)) } }
            }
            if part > 0.04, part < 0.86 {
                let clear = page.ease(part, from: 0.04, to: 0.1) * (1 - page.ease(part, from: 0.78, to: 0.86))
                page.slab(SIMD3(0, 8, ruler), SIMD3(190, 3, 11), round: 2.5, edge: 1, page.inks.soft, clear: clear)
                for mark in 0..<23 { page.slab(SIMD3(-88 + Double(mark) * 8, 9.7, ruler - (mark % 5 == 0 ? 1.5 : 3)), SIMD3(1, 0.6, mark % 5 == 0 ? 7 : 4), round: 0.4, edge: 0.2, page.inks.tint, clear: clear) }
            }
        }
    }

    /// A beam goes round over the files. What it finds lights up, is looked at, and turns out well.
    mutating func scanning() {
        let (part, count) = turn(4.2), beam = part * 360, cards = 14, odd = (count * 5 + 3) % cards
        slab(SIMD3(0, 2, 0), SIMD3(176, 4, 118), round: 59, edge: 1.6, inks.page)
        slab(SIMD3(0, 4.2, 0), SIMD3(96, 1, 60), round: 30, edge: 0.4, inks.pale)
        for card in 0..<cards {
            let angle = Double(card) / Double(cards) * 360, way = angle * .pi / 180
            let since = (beam - angle + 360).truncatingRemainder(dividingBy: 360), lit = 1 - ease(since, from: 0, to: 110), isOdd = card == odd
            let held = isOdd ? 1 - ease(since, from: 150, to: 210) : 0, colour = isOdd && since < 180 && part * 360 > angle ? inks.bad : lit > 0.5 ? inks.tint : inks.soft
            group(at: SIMD3(cos(way) * 70, 16 + max(lit, held) * 8, sin(way) * 44), turn: .about(0, 1, 0, by: 6)) {
                $0.slab(.zero, SIMD3(15, 20, 3.4), round: 1.7, edge: 1.2, colour)
                for line in 0..<3 { $0.slab(SIMD3(-1 - Double(line % 2) * 1.5, 5 - Double(line) * 5, 1.8), SIMD3(line == 2 ? 5 : 9, 1.6, 0.8), round: 0.3, edge: 0.2, $0.inks.page) }
            }
        }
        let way = beam * .pi / 180
        for trail in 0..<7 {
            let back = way - Double(trail) * 0.07
            rail(from: SIMD3(0, 6, 0), to: SIMD3(cos(back) * 56, 6, sin(back) * 35), 3.4, inks.tint, clear: trail == 0 ? 1 : 0.4 * (1 - Double(trail) / 7))
        }
        ball(SIMD3(0, 9, 0), 8, inks.tint)
    }

    /// Layers slide in one over the other and are closed into a container.
    mutating func packing() {
        let (part, _) = turn(5), leaving = 1 - ease(part, from: 0.94, to: 1), layers = 4
        group(clear: leaving) { box in
            box.slab(SIMD3(0, 3, 0), SIMD3(128, 5, 74), round: 5, edge: 1.4, box.inks.pale)
            for layer in 0..<layers {
                let start = 0.04 + Double(layer) * 0.14, slide = box.ease(part, from: start, to: start + 0.16), side = layer % 2 == 0 ? -1.0 : 1
                guard part > start else { continue }
                box.slab(
                    SIMD3(side * 120 * (1 - slide), 11 + Double(layer) * 11 + 10 * (1 - slide), 0), SIMD3(112, 9, 60), round: 4, edge: 1.4, [box.inks.tint, box.inks.soft, box.inks.tint, box.inks.soft][layer],
                    clear: min(slide * 4, 1))
            }
            // The walls come up from the floor, and the lid goes down on them.
            let shut = box.ease(part, from: 0.62, to: 0.74), lid = box.land(part, from: 0.7, to: 0.84)
            if shut > 0 {
                let high = 50 * shut
                for z in [-35.0, 35] { box.slab(SIMD3(0, 5 + high / 2, z), SIMD3(128, high, 4), round: 1.8, edge: 1, box.inks.page) }
                for x in [-62.0, 62] { box.slab(SIMD3(x, 5 + high / 2, 0), SIMD3(4, high, 74), round: 1.8, edge: 1, box.inks.page) }
                for rib in 0..<9 { box.slab(SIMD3(-52 + Double(rib) * 13, 5 + high / 2, 37.4), SIMD3(4, high * 0.84, 2), round: 0.9, edge: 0.6, box.inks.pale) }
            }
            if part > 0.7 {
                box.slab(SIMD3(0, 57 + 44 * (1 - lid), 0), SIMD3(130, 6, 78), round: 5, edge: 1.6, box.inks.page, clear: box.ease(part, from: 0.7, to: 0.73))
                box.group(at: SIMD3(0, 61 + 44 * (1 - lid), 0)) { $0.tick(.zero, 12, $0.inks.good, drawn: $0.ease(part, from: 0.82, to: 0.9)) }
            }
        }
    }

    /// Nobody's hand goes through a page: it types, presses, and the next page is there.
    mutating func browsing() {
        let (part, _) = turn(5.2), typed = ease(part, from: 0.16, to: 0.42), press = ease(part, from: 0.54, to: 0.58) * (1 - ease(part, from: 0.6, to: 0.65))
        let next = ease(part, from: 0.64, to: 0.78), leaving = 1 - ease(part, from: 0.94, to: 1)
        group(at: SIMD3(0, 45, 0), turn: .upright(leaning: 18)) { page in
            page.slab(.zero, SIMD3(168, 5, 94), round: 8, edge: 1.6, page.inks.page)
            page.slab(SIMD3(0, 2.6, -38), SIMD3(160, 1.6, 12), round: 5, edge: 0.6, page.inks.pale)
            for dot in 0..<3 { page.ball(SIMD3(-72 + Double(dot) * 8, 3.4, -38), 2.2, page.inks.line) }
            page.rail(from: SIMD3(-38, 3.6, -38), to: SIMD3(38, 3.6, -38), 5, page.inks.page)
            // The form sinks back into the page, and what it leads to comes up out of it.
            let form = 1 - next, clear = form
            if form > 0.01 {
                page.rail(from: SIMD3(-46, 3, -20), to: SIMD3(-8, 3, -20), 5, page.inks.line, clear: clear)
                page.slab(SIMD3(0, 3, -4), SIMD3(100, 3, 15), round: 5, edge: 1, page.inks.pale, clear: clear)
                for letter in 0..<9 where Double(letter) < typed * 9 { page.ball(SIMD3(-41 + Double(letter) * 8.4, 5, -4), 2.3, page.inks.tint, clear: clear) }
                page.slab(SIMD3(0, 5 - press * 2.6, 20), SIMD3(100, 6, 17), round: 6, edge: 2, page.inks.tint, clear: clear)
                page.rail(from: SIMD3(-14, 8.4 - press * 2.6, 20), to: SIMD3(14, 8.4 - press * 2.6, 20), 3.4, page.inks.page, clear: clear)
            }
            if next > 0.01 {
                for card in 0..<3 {
                    let up = page.land(part, from: 0.68 + Double(card) * 0.05, to: 0.82 + Double(card) * 0.05)
                    guard part > 0.68 + Double(card) * 0.05 else { continue }
                    page.group(at: SIMD3(Double(card - 1) * 50, 2 + 5 * up, 4), scale: max(up, 0.01), clear: leaving) {
                        $0.slab(.zero, SIMD3(44, 5, 56), round: 6, edge: 1.5, $0.inks.pale)
                        $0.slab(SIMD3(0, 3, -12), SIMD3(36, 2, 24), round: 4, edge: 0.7, card == 1 ? $0.inks.good : $0.inks.soft)
                        $0.rail(from: SIMD3(-15, 3.2, 9), to: SIMD3(12, 3.2, 9), 3.4, $0.inks.line)
                        $0.rail(from: SIMD3(-15, 3.2, 17), to: SIMD3(2, 3.2, 17), 3.4, $0.inks.line)
                    }
                }
            }
            let over = page.ease(part, from: 0.02, to: 0.14), to = page.ease(part, from: 0.44, to: 0.53), away = page.ease(part, from: 0.7, to: 0.84)
            let x = 90 - 74 * over + 12 * to + 50 * away, z = 50 - 48 * over + 20 * to + 22 * away
            page.group(at: SIMD3(x, 13 - press * 5, z), turn: .about(0, 1, 0, by: 32), clear: leaving * (1 - away) * page.ease(part, from: 0, to: 0.05)) {
                $0.rail(from: SIMD3(0, 0, 0), to: SIMD3(0, 2, 17), 4.4, $0.inks.dark)
                $0.rail(from: SIMD3(0, 0, 0), to: SIMD3(-6, 1, 9), 4.4, $0.inks.dark)
                $0.rail(from: SIMD3(0, 0, 0), to: SIMD3(6, 1, 9), 4.4, $0.inks.dark)
            }
        }
    }

    /// What was changed is loaded into a rocket, and it goes up.
    mutating func releasing() {
        let (part, _) = turn(6), load = part / 0.5, up = ease(part, from: 0.6, to: 0.96), high = up * up * 150, shake = ease(part, from: 0.52, to: 0.6) * (1 - ease(part, from: 0.62, to: 0.7))
        slab(SIMD3(36, 3, 0), SIMD3(92, 6, 66), round: 12, edge: 2, inks.pale)
        slab(SIMD3(36, 7, 0), SIMD3(56, 3, 44), round: 20, edge: 1, inks.page)
        for box in 0..<5 {
            let start = Double(box) * 0.17, go = ease(load, from: start, to: start + 0.26)
            guard go < 1 else { continue }
            let from = SIMD3(-122 + Double(box % 3) * 24, 9 + Double(box / 3) * 17, 8.0), to = SIMD3(36, 44.0, 0)
            parcel(from + (to - from) * go + SIMD3(0, sin(go * .pi) * 30, 0), 17 * (1 - 0.5 * go), box % 2 == 0 ? inks.tint : inks.soft, strap: inks.page, turn: .about(0, 1, 0, by: 180 * go))
        }
        group(at: SIMD3(36 + sin(time * 60) * shake * 0.9, 12 + high, 0), clear: 1 - ease(part, from: 0.86, to: 0.94)) { rocket in
            rocket.rail(from: SIMD3(0, 20, 0), to: SIMD3(0, 46, 0), 26, rocket.inks.page)
            rocket.rail(from: SIMD3(0, 46, 0), to: SIMD3(0, 54, 0), 17, rocket.inks.tint)
            rocket.ball(SIMD3(0, 62, 0), 5, rocket.inks.tint)
            for fin in 0..<4 {
                let way = Double(fin) * .pi / 2 + .pi / 4
                rocket.slab(SIMD3(cos(way) * 15, 12, sin(way) * 15), SIMD3(15, 20, 4), round: 2, edge: 1.6, rocket.inks.tint, turn: .about(0, 1, 0, by: -way * 180 / .pi))
            }
            rocket.slab(SIMD3(0, 35, 12.2), SIMD3(11, 11, 3), round: 1.5, edge: 1.5, rocket.inks.soft)
            rocket.slab(SIMD3(0, 5, 0), SIMD3(14, 6, 14), round: 7, edge: 1, rocket.inks.dark)
        }
        // Smoke, which goes out along the ground and thins.
        for puff in 0..<18 {
            let (gone, which) = turn(1.3, after: Double(puff) * 1.3 / 18), born = part - gone * 1.3 / 6
            guard born > 0.54, born < 0.82 else { continue }
            let way = chance(which * 18 + puff) * 2 * .pi, far = 8 + gone * 44
            ball(SIMD3(36 + cos(way) * far, 10 + gone * 8, sin(way) * far * 0.7), (5 + 9 * sin(min(gone * 1.4, 1) * .pi / 2)) * (1 - gone * 0.3), inks.page, clear: 1 - ease(gone, from: 0.45, to: 1))
        }
    }
}
