#if DEBUG
    import AppKit

    /// `-types 200` writes so many letters into the field of the page that is open, by the same way as the keyboard, and says on the
    /// error stream how long the main thread computed for each: from the key until all that follows from it is drawn.
    @MainActor
    enum TypingMeter {
        private static let letters = Array("The cart is empty after every visit, so look at how it is kept and read. ")
        /// What this thread itself computed. Other programs that are at work on the same Mac do not count.
        private static var began: UInt64 = 0
        private static var spent: [Double] = []
        private static var isOn = false

        static func begin(_ count: Int) {
            // From when the loop wakes until it goes to sleep again.
            let watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.afterWaiting, .beforeWaiting]).rawValue, true, 10_000_000) { _, activity in
                MainActor.assumeIsolated {
                    // Always, or the first turn of each letter would count from the letter before.
                    if activity == .afterWaiting { began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) } else if isOn {
                        spent[spent.count - 1] = max(spent[spent.count - 1], Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began) / 1e6)
                    }
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
            // `-breaks`: a new line and its end by turns, so that each key changes the height of the field.
            let breaks = CommandLine.arguments.contains("-breaks")
            Task {
                try? await Task.sleep(for: .seconds(10))
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width > 600 }), let field = field(in: window.contentView) else { return say("no field") }
                window.makeFirstResponder(field)
                try? await Task.sleep(for: .seconds(1))
                // What the page does by itself meanwhile, without any key.
                for _ in 0..<count {
                    spent.append(0)
                    isOn = true
                    try? await Task.sleep(for: .milliseconds(90))
                    isOn = false
                }
                let alone = spent.sorted(), busy = worst(of: spent)
                spent = []
                for at in 0..<count {
                    let key = breaks ? (at % 2 == 0 ? key("\r", 36, .shift, window) : key("\u{7F}", 51, [], window)) : key(String(letters[at % letters.count]), 0, [], window)
                    guard let key else { continue }
                    spent.append(0)
                    isOn = true
                    NSApp.postEvent(key, atStart: false)
                    try? await Task.sleep(for: .milliseconds(90))
                    isOn = false
                }
                let all = spent.sorted()
                say("\(all.count) letters, \(field.string.count) in the field; middle \(shown(all[all.count / 2])) ms, 95 of 100 within \(shown(all[all.count * 95 / 100])) ms, longest \(shown(all.last ?? 0)) ms; without a key middle \(shown(alone[alone.count / 2])) ms, 95 of 100 within \(shown(alone[alone.count * 95 / 100])) ms, longest \(shown(alone.last ?? 0)) ms; longest with keys \(worst(of: spent)); without \(busy)")
            }
        }

        /// Which of them took longest: what comes again at the same place has a reason.
        private static func worst(of times: [Double]) -> String { times.enumerated().sorted { $0.element > $1.element }.prefix(8).map { "\($0.offset): \(shown($0.element))" }.joined(separator: ", ") }
        private static func shown(_ time: Double) -> String { String(format: "%.1f", time) }
        private static func say(_ text: String) { FileHandle.standardError.write(Data("typing: \(text)\n".utf8)) }

        private static func key(_ letter: String, _ code: UInt16, _ with: NSEvent.ModifierFlags, _ window: NSWindow) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: with, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)
        }

        private static func field(in view: NSView?) -> NSTextView? {
            guard let view else { return nil }
            if let field = view as? NSTextView, field.isEditable { return field }
            return view.subviews.lazy.compactMap { field(in: $0) }.first
        }
    }
#endif
