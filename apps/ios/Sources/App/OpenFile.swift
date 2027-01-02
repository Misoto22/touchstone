import SwiftUI

/// A file as it was read, and what its owner wrote into it since.
@MainActor @Observable
final class OpenFile {
    /// By its whole name, as soon as that is known.
    private(set) var key: FileKey
    private(set) var about: FileAbout?
    /// What it is made of, where it is no text.
    private(set) var data = Data()
    private(set) var text: FileText?
    /// Bytes that came until now.
    private var come = 0
    /// Goes up each time when other words than those on the page are to stand there.
    private(set) var edition = 0
    /// Files that are called so, where only the end of its name was known.
    private(set) var places: [String] = []
    private(set) var trouble: Trouble?
    /// Of a large one that is on its way.
    private(set) var share: Double?
    /// Something was written that is not saved.
    private(set) var isEdited = false
    /// What is written now, a moment after it was: for what is shown beside it.
    private(set) var written: String?
    private(set) var isSaving = false
    /// It often holds a secret, and its owner wants to see it. Nothing of it is ever kept.
    private(set) var isMeant = false
    /// The version that was written into.
    private(set) var base: String?
    /// Where it is written, as long as that is there.
    @ObservationIgnored weak var surface: (any TextSurface)?
    @ObservationIgnored private let drafts: FileDrafts?
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var most = 0
    @ObservationIgnored private var hasLookedForDraft = false
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var keeping: Task<Void, Never>?

    init(key: FileKey, drafts: FileDrafts?) { (self.key, self.drafts) = (key, drafts) }

    var weight: Int { data.count + (text?.text.utf8.count ?? 0) }
    var isWhole: Bool { about.map { come >= $0.size } ?? false }
    /// It is so large that it only comes when somebody wants it.
    var isHeldBack: Bool { about.map { !$0.isText && !isWhole && share == nil && !$0.isHeld } ?? false }
    var isWritable: Bool { about?.isWritable == true && text?.isWhole == true && isWhole }
    /// Somebody else changed it while it was written into.
    var isBehind: Bool { isEdited && base != about?.tag }
    /// The words as they are on this device.
    var words: String { written ?? text?.text ?? "" }

    // MARK: reading

    /// - Parameter isMore: Also the next part of a long one.
    func read(_ client: Client?, isMore: Bool = false) async {
        guard let client, !isReading, !isSaving else { return }
        isReading = true
        defer { (isReading, share) = (false, nil) }
        do {
            let known = isMore ? nil : about?.tag
            let answer = try await client.file(key.path, of: key.of, tag: known?.isEmpty == false ? known : nil, isMeant: isMeant)
            trouble = nil
            switch answer {
            case .same: break
            case .several(let paths): places = paths
            case .part(let about, let first): await take(about, first, client, isMore: isMore)
            }
        } catch let problem as Trouble { if about == nil { trouble = problem } } catch {}
    }

    /// Its owner was told what it is.
    func mean(_ client: Client?) async {
        isMeant = true
        await read(client)
    }

    private func take(_ new: FileAbout, _ first: Data, _ client: Client, isMore: Bool) async {
        key.path = new.path
        guard !new.isHeld else { return about = new }
        if isMore { most = new.isText ? most + Self.part(new) : new.size } else if most == 0 { most = Self.part(new) }
        let end = new.isText || new.size <= most ? min(new.size, most) : first.count
        var all = first
        while all.count < end {
            share = Double(all.count) / Double(end)
            guard case .part(let more, let part)? = try? await client.file(key.path, of: key.of, start: all.count, isMeant: isMeant), more.tag == new.tag, !part.isEmpty else { break }
            all += part
        }
        let read = new.isText ? await Self.read(all, isEnd: all.count >= new.size) : nil
        let draft = hasLookedForDraft || isMeant ? nil : await drafts?.found(key)
        hasLookedForDraft = true
        let isFirst = about == nil
        withAnimation(isFirst ? nil : Moves.news) { (about, data, come) = (new, new.isText ? Data() : all, all.count) }
        text = read
        if let draft, draft.text != read?.text {
            (written, base, isEdited, edition) = (draft.text, draft.tag, true, edition + 1)
        } else if !isEdited { (written, base, edition) = (nil, new.tag, edition + 1) }
    }

    /// As much as comes without being asked for.
    private static func part(_ about: FileAbout) -> Int { about.isText ? 4_000_000 : 40_000_000 }

    @concurrent private static func read(_ data: Data, isEnd: Bool) async -> FileText { fileText(data: data, isEnd: isEnd) }

    // MARK: writing

    /// A letter was written. What follows from it waits until the hand rests.
    func wrote() {
        if !isEdited { withAnimation(Moves.choice) { isEdited = true } }
        settling?.cancel()
        settling = Task {
            guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
            settle()
        }
    }

    /// Takes over what stands on the page, and keeps it until it is saved.
    func settle() {
        settling?.cancel()
        settling = nil
        guard isEdited, let now = surface?.words else { return }
        written = now
        // Written and taken back again, it is as it was.
        let isSame = now == text?.text && base == about?.tag
        if isSame { withAnimation(Moves.choice) { isEdited = false } }
        keep()
    }

    /// It is no longer written there. What was written in the last moment comes along.
    func leave(_ surface: any TextSurface) {
        guard self.surface === surface else { return }
        settle()
        self.surface = nil
    }

    private func keep() {
        guard !isMeant, let drafts else { return }
        let draft = isEdited ? FileDrafts.Draft(tag: base ?? "", text: words) : nil
        // One after the other, so that the last one stays.
        keeping = Task { [keeping] in
            await keeping?.value
            await drafts.put(draft, of: key)
        }
    }

    /// - Parameter isChosen: Also where somebody else changed it since. Its owner has seen both.
    func save(_ client: Client?, isChosen: Bool = false) async throws {
        settle()
        guard let client, isEdited, !isSaving, let about, let text else { return }
        let sent = words, tag = (isChosen ? about.tag : base) ?? about.tag
        isSaving = true
        let saved: FileSaved
        do {
            saved = try await client.save(await Self.bytes(sent, like: text), to: about.path, of: key.of, tag: tag, isMeant: isMeant)
            isSaving = false
        } catch {
            isSaving = false
            throw error
        }
        switch saved {
        case .done(let tag):
            self.about?.tag = tag
            come = Self.length(sent, like: text)
            self.about?.size = come
            self.about?.changed = .now
            self.text?.text = sent
            base = tag
            // What was written in the meantime is not saved yet.
            if words == sent { withAnimation(Moves.choice) { isEdited = false } }
            keep()
        // Both stand on the page, and its owner chooses.
        case .changed: await read(client)
        }
    }

    /// Goes back to what is on the machine.
    func discard() {
        settling?.cancel()
        withAnimation(Moves.choice) { (written, isEdited, base, edition) = (nil, false, about?.tag, edition + 1) }
        keep()
    }

    @concurrent private static func bytes(_ words: String, like text: FileText) async -> Data { fileBytes(text: words, ending: text.ending, hasMark: text.hasMark) }

    private static func length(_ words: String, like text: FileText) -> Int {
        words.utf8.count + (text.hasMark ? 3 : 0) + (text.ending == .windows ? words.utf8.count { $0 == 10 } : 0)
    }
}

extension FileDrafts {
    @concurrent fileprivate func found(_ key: FileKey) async -> Draft? { read(key) }
    @concurrent fileprivate func put(_ draft: Draft?, of key: FileKey) async { keep(draft, of: key) }
}
