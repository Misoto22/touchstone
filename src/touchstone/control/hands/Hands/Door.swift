import Foundation
import Network

/// Takes one line of JSON from a connection of this machine, and sends back bytes.
final class Door: Sendable {
    struct Request: Sendable {
        var wish: Wish
        fileprivate var connection: NWConnection

        func answer(_ data: Data) {
            connection.send(content: data, isComplete: true, completion: .contentProcessed { [connection] _ in connection.cancel() })
        }
    }

    let requests: AsyncStream<Request>
    private let listener: NWListener
    private static let longest = 20_000

    /// - Parameter key: Whoever does not send it is not listened to.
    init(port: UInt16, key: String) throws {
        let settings = NWParameters.tcp
        settings.requiredInterfaceType = .loopback
        settings.allowLocalEndpointReuse = true
        listener = try NWListener(using: settings, on: NWEndpoint.Port(rawValue: port)!)
        let (requests, taken) = AsyncStream.makeStream(of: Request.self)
        self.requests = requests
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            Self.read(connection, Data()) { line in
                guard let wish = try? JSONDecoder().decode(Wish.self, from: line), wish.key == key else { return connection.cancel() }
                taken.yield(Request(wish: wish, connection: connection))
            }
        }
        listener.start(queue: .global())
    }

    private static func read(_ connection: NWConnection, _ before: Data, _ done: @escaping @Sendable (Data) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: longest) { data, _, isOver, error in
            let all = before + (data ?? Data())
            if let end = all.firstIndex(of: 10) { return done(all[..<end]) }
            guard !isOver, error == nil, all.count < longest else { return connection.cancel() }
            read(connection, all, done)
        }
    }
}
