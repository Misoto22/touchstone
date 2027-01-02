import Darwin

/// Whether this device is on a Tailscale network now.
enum Tailnet {
    /// It gives every device an address in 100.64.0.0/10, which nothing else at home or on the way uses.
    static var isOn: Bool {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return false }
        defer { freeifaddrs(first) }
        return sequence(first: first) { $0?.pointee.ifa_next }.contains { each in
            guard let each = each?.pointee, let address = each.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), String(cString: each.ifa_name).hasPrefix("utun") else { return false }
            let number = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            return number & 0xFFC0_0000 == 0x6440_0000
        }
    }
}
