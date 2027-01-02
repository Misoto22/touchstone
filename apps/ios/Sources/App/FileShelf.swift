import SwiftUI

/// A file, by the folder that it was asked for in and the name that was used there.
struct FileKey: Hashable, Sendable {
    var of: FilesOf
    var path: String
    var name: String { path.split(separator: "/").last.map(String.init) ?? path }
}

/// The folders and files that were looked at, so that each is there at once when it is opened again.
@MainActor @Observable
final class FileShelf {
    /// What is to go into the next message of a session.
    var mentions: [TalkKey: String] = [:]
    @ObservationIgnored private var folders: [FilesOf: FileFolder] = [:]
    @ObservationIgnored private var files: [FileKey: OpenFile] = [:]
    /// The whole names of files that were asked for by another one.
    private var whole: [FileKey: FileKey] = [:]
    /// The one that was looked at last at the end.
    @ObservationIgnored private var order: [FileKey] = []
    /// Nil keeps none.
    @ObservationIgnored private let drafts: FileDrafts?
    private static let most = 30, heaviest = 80_000_000

    init(drafts: FileDrafts?) { self.drafts = drafts }

    func folder(_ of: FilesOf) -> FileFolder {
        if let known = folders[of] { return known }
        let folder = FileFolder(of: of)
        folders[of] = folder
        return folder
    }

    func file(_ asked: FileKey) -> OpenFile {
        let key = whole[asked] ?? asked
        let file = files[key] ?? OpenFile(key: key, drafts: drafts)
        files[key] = file
        order.removeAll { $0 == key }
        order.append(key)
        return file
    }

    /// Now that its whole name is known, it is the same file as the one that was opened by that.
    func settle(_ file: OpenFile, askedAs key: FileKey) {
        guard file.key != key, whole[key] == nil else { return }
        drop(key)
        if files[file.key] == nil { files[file.key] = file }
        whole[key] = file.key
    }

    /// What is no longer in sight may go, the oldest first. What its owner had to be asked for goes at once, and what is not saved stays.
    func leave(_ asked: FileKey) {
        let key = whole[asked] ?? asked
        if let file = files[key], file.isMeant, !file.isEdited { drop(key) }
        var weight = order.reduce(0) { $0 + (files[$1]?.weight ?? 0) }
        for old in order where old != key && files[old]?.isEdited != true {
            guard order.count > Self.most || weight > Self.heaviest else { break }
            weight -= files[old]?.weight ?? 0
            drop(old)
        }
    }

    private func drop(_ key: FileKey) {
        files[key] = nil
        order.removeAll { $0 == key }
    }

    func forget() {
        (folders, files, order, whole, mentions) = ([:], [:], [], [:], [:])
        drafts?.forget()
    }
}

extension AppModel {
    /// Beside what is open, where there is room, and in the place of the file that stood there before.
    func open(_ file: FileKey, line: Int? = nil, from way: Way) {
        let place = Place.file(file.of, file.path, line: line)
        if let beside = filesPane(of: way) {
            if case .files = self[beside].first { self[beside] = [self[beside][0], place] } else { self[beside] = [place] }
        } else if way != .part && self[way].first?.isOfFiles == true || !attach([place], to: way) {
            if case .file = self[way].last, way == .part || self[way].count > 1 { self[way].removeLast() }
            self[way].append(place)
        }
    }

    /// The files of a folder, beside what is open, and gone again with the same button.
    func showFiles(of files: FilesOf, from way: Way) {
        let place = Place.files(files)
        if let there = pane(beginningWith: place) { close(there) } else if self[way].last == place { leave(place, of: way) } else if !attach([place], to: way) { self[way].append(place) }
    }

    /// The name of the machine, where the files are on another one than the service.
    func place(of files: FilesOf) -> TalksPlace? { talks.value?.environments.first { $0.machine == files.machine } }
}

extension FilesOf {
    var machine: String { switch self { case .session(let talk): talk.machine; case .checkout(let machine, _): machine } }
    var talk: TalkKey? { if case .session(let talk) = self { talk } else { nil } }
}

extension Place {
    /// A folder or a file in one.
    var isOfFiles: Bool { switch self { case .files, .file: true; default: false } }
}
