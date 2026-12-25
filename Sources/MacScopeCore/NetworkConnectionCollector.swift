import Darwin
import Foundation
import Security

/// Inspects live TCP and UDP sockets across accessible processes using libproc.
/// Processes owned by other users or protected by SIP/sandbox return EPERM and are
/// skipped safely without escalating privileges.
public actor NetworkConnectionCollector: Collector {
    public let id = "network.connections"

    public init() {}

    public func capabilities() async -> [MetricDescriptor] {
        [
            MetricDescriptor(
                id: "network.connections.count",
                name: "Open Sockets",
                source: "libproc",
                scope: "system",
                unit: "count",
                provenance: "proc_pidfdinfo"
            )
        ]
    }

    public func sample() async throws -> [NetworkConnection] {
        let capacity = max(proc_listallpids(nil, 0), 1)
        var pids = [pid_t](repeating: 0, count: Int(capacity))
        let count = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard count >= 0 else {
            throw CollectorError.unavailable("proc_listallpids failed")
        }

        var nameBuffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        var seen = Set<String>()
        var results: [NetworkConnection] = []
        results.reserveCapacity(128)

        for pid in pids.prefix(Int(count)) where pid > 0 {
            let sockets = Self.sockets(for: pid, nameBuffer: &nameBuffer)
            for socket in sockets where seen.insert(socket.id).inserted {
                results.append(socket)
            }
        }

        return results.sorted(by: Self.connectionOrder)
    }

    public static func sockets(for pid: Int32) -> [NetworkConnection] {
        var nameBuffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        var seen = Set<String>()
        return sockets(for: pid, nameBuffer: &nameBuffer)
            .filter { seen.insert($0.id).inserted }
            .sorted(by: connectionOrder)
    }

    private static func sockets(for pid: Int32, nameBuffer: inout [UInt8]) -> [NetworkConnection] {
        let bufferBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bufferBytes > 0 else { return [] }

        let fdStride = MemoryLayout<proc_fdinfo>.stride
        let fdCount = Int(bufferBytes) / fdStride
        guard fdCount > 0 else { return [] }

        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: fdCount)
        let actualBytes = fds.withUnsafeMutableBytes { raw in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, raw.baseAddress, Int32(raw.count))
        }
        guard actualBytes > 0 else { return [] }
        let actualCount = min(Int(actualBytes) / fdStride, fds.count)

        var resolvedName: String?
        var results: [NetworkConnection] = []
        let socketInfoSize = Int32(MemoryLayout<socket_fdinfo>.stride)

        for index in 0..<actualCount {
            let fd = fds[index]
            guard fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { continue }

            var info = socket_fdinfo()
            let readSize = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, socketInfoSize)
            guard readSize == socketInfoSize else { continue }

            let family = info.psi.soi_family
            guard family == AF_INET || family == AF_INET6 else { continue }

            let kind = info.psi.soi_kind
            guard kind == SOCKINFO_TCP || kind == SOCKINFO_IN else { continue }

            if resolvedName == nil {
                let len = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
                resolvedName = len > 0 ? String(decoding: nameBuffer.prefix(Int(len)), as: UTF8.self) : "PID \(pid)"
            }

            if kind == SOCKINFO_TCP {
                let tcp = info.psi.soi_proto.pri_tcp
                let inInfo = tcp.tcpsi_ini
                let localPort = portFromNetworkOrder(inInfo.insi_lport)
                let remotePort = portFromNetworkOrder(inInfo.insi_fport)
                let localHost = formatHost(inInfo.insi_laddr, vflag: inInfo.insi_vflag, family: family)
                let remoteHost = formatHost(inInfo.insi_faddr, vflag: inInfo.insi_vflag, family: family)
                let state = tcpStateName(tcp.tcpsi_state)
                let proto = family == AF_INET6 ? "TCP6" : "TCP"
                let localDisplay = formatEndpoint(host: localHost, port: localPort, isIPv6: family == AF_INET6)
                let remoteDisplay = remotePort > 0
                    ? formatEndpoint(host: remoteHost, port: remotePort, isIPv6: family == AF_INET6)
                    : "*:*"
                let id = "\(pid)|\(proto)|\(localDisplay)|\(remoteDisplay)|\(state)"
                results.append(
                    NetworkConnection(
                        id: id,
                        pid: pid,
                        processName: resolvedName,
                        protocolName: proto,
                        localAddress: localDisplay,
                        localPort: localPort > 0 ? localPort : nil,
                        remoteAddress: remoteDisplay,
                        remotePort: remotePort > 0 ? remotePort : nil,
                        state: state,
                        availability: .available
                    )
                )
            } else {
                let inInfo = info.psi.soi_proto.pri_in
                let localPort = portFromNetworkOrder(inInfo.insi_lport)
                let remotePort = portFromNetworkOrder(inInfo.insi_fport)
                guard localPort > 0 || remotePort > 0 else { continue }
                let localHost = formatHost(inInfo.insi_laddr, vflag: inInfo.insi_vflag, family: family)
                let remoteHost = formatHost(inInfo.insi_faddr, vflag: inInfo.insi_fport > 0 ? inInfo.insi_vflag : inInfo.insi_vflag, family: family)
                let proto = family == AF_INET6 ? "UDP6" : "UDP"
                let localDisplay = formatEndpoint(host: localHost, port: localPort, isIPv6: family == AF_INET6)
                let remoteDisplay = remotePort > 0
                    ? formatEndpoint(host: remoteHost, port: remotePort, isIPv6: family == AF_INET6)
                    : "*:*"
                let state = remotePort == 0 ? "LISTEN" : "CONNECTED"
                let id = "\(pid)|\(proto)|\(localDisplay)|\(remoteDisplay)|\(state)"
                results.append(
                    NetworkConnection(
                        id: id,
                        pid: pid,
                        processName: resolvedName,
                        protocolName: proto,
                        localAddress: localDisplay,
                        localPort: localPort > 0 ? localPort : nil,
                        remoteAddress: remoteDisplay,
                        remotePort: remotePort > 0 ? remotePort : nil,
                        state: state,
                        availability: .available
                    )
                )
            }
        }

        return results
    }

    private static func portFromNetworkOrder(_ value: Int32) -> Int {
        Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: value)))
    }

    private static func formatHost(_ addr: in_sockinfo.__Unnamed_union_insi_laddr, vflag: UInt8, family: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if family == AF_INET6 || (vflag & UInt8(INI_IPV6)) != 0 {
            var v6 = addr.ina_6
            guard inet_ntop(AF_INET6, &v6, &buffer, socklen_t(buffer.count)) != nil else { return "::" }
            let rendered = decodeCString(buffer)
            return rendered == "::" ? "*" : rendered
        } else {
            var v4 = addr.ina_46.i46a_addr4
            guard inet_ntop(AF_INET, &v4, &buffer, socklen_t(buffer.count)) != nil else { return "0.0.0.0" }
            let rendered = decodeCString(buffer)
            return rendered == "0.0.0.0" ? "*" : rendered
        }
    }

    private static func formatHost(_ addr: in_sockinfo.__Unnamed_union_insi_faddr, vflag: UInt8, family: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if family == AF_INET6 || (vflag & UInt8(INI_IPV6)) != 0 {
            var v6 = addr.ina_6
            guard inet_ntop(AF_INET6, &v6, &buffer, socklen_t(buffer.count)) != nil else { return "::" }
            let rendered = decodeCString(buffer)
            return rendered == "::" ? "*" : rendered
        } else {
            var v4 = addr.ina_46.i46a_addr4
            guard inet_ntop(AF_INET, &v4, &buffer, socklen_t(buffer.count)) != nil else { return "0.0.0.0" }
            let rendered = decodeCString(buffer)
            return rendered == "0.0.0.0" ? "*" : rendered
        }
    }

    private static func decodeCString(_ buffer: [CChar]) -> String {
        let prefix = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: prefix, as: UTF8.self)
    }

    private static func formatEndpoint(host: String, port: Int, isIPv6: Bool) -> String {
        let portString = port > 0 ? String(port) : "*"
        if isIPv6 && host != "*" && host.contains(":") {
            return "[\(host)]:\(portString)"
        }
        return "\(host):\(portString)"
    }

    private static func tcpStateName(_ state: Int32) -> String {
        switch state {
        case TSI_S_CLOSED: "CLOSED"
        case TSI_S_LISTEN: "LISTEN"
        case TSI_S_SYN_SENT: "SYN_SENT"
        case TSI_S_SYN_RECEIVED: "SYN_RECV"
        case TSI_S_ESTABLISHED: "ESTABLISHED"
        case TSI_S__CLOSE_WAIT: "CLOSE_WAIT"
        case TSI_S_FIN_WAIT_1: "FIN_WAIT_1"
        case TSI_S_CLOSING: "CLOSING"
        case TSI_S_LAST_ACK: "LAST_ACK"
        case TSI_S_FIN_WAIT_2: "FIN_WAIT_2"
        case TSI_S_TIME_WAIT: "TIME_WAIT"
        default: "UNKNOWN"
        }
    }

    private static func connectionOrder(_ lhs: NetworkConnection, _ rhs: NetworkConnection) -> Bool {
        if lhs.isListening != rhs.isListening { return lhs.isListening }
        let lhsPort = lhs.localPort ?? Int.max
        let rhsPort = rhs.localPort ?? Int.max
        if lhsPort != rhsPort { return lhsPort < rhsPort }
        if lhs.pid != rhs.pid { return lhs.pid < rhs.pid }
        return lhs.id < rhs.id
    }
}

/// On-demand detail inspection for a single process (open files, sockets, signing info).
public struct ProcessInspectionDetails: Sendable, Hashable {
    public let pid: Int32
    public let openFiles: [String]
    public let openConnections: [NetworkConnection]
    public let signingIdentifier: String?
    public let teamIdentifier: String?
    public let isSigned: Bool

    public init(
        pid: Int32,
        openFiles: [String],
        openConnections: [NetworkConnection],
        signingIdentifier: String?,
        teamIdentifier: String?,
        isSigned: Bool
    ) {
        self.pid = pid
        self.openFiles = openFiles
        self.openConnections = openConnections
        self.signingIdentifier = signingIdentifier
        self.teamIdentifier = teamIdentifier
        self.isSigned = isSigned
    }
}

public enum ProcessDetailInspector {
    public static func inspect(pid: Int32, executablePath: String?, maxFiles: Int = 120) -> ProcessInspectionDetails {
        let files = openFiles(for: pid, limit: maxFiles)
        let connections = NetworkConnectionCollector.sockets(for: pid)
        let signing = signingInfo(for: executablePath)
        return ProcessInspectionDetails(
            pid: pid,
            openFiles: files,
            openConnections: connections,
            signingIdentifier: signing.identifier,
            teamIdentifier: signing.teamID,
            isSigned: signing.isSigned
        )
    }

    public static func openFiles(for pid: Int32, limit: Int = 120) -> [String] {
        let bufferBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bufferBytes > 0 else { return [] }

        let fdStride = MemoryLayout<proc_fdinfo>.stride
        let fdCount = Int(bufferBytes) / fdStride
        guard fdCount > 0 else { return [] }

        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: fdCount)
        let actualBytes = fds.withUnsafeMutableBytes { raw in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, raw.baseAddress, Int32(raw.count))
        }
        guard actualBytes > 0 else { return [] }

        let actualCount = min(Int(actualBytes) / fdStride, fds.count)
        let vnodeInfoSize = Int32(MemoryLayout<vnode_fdinfowithpath>.stride)
        var seen = Set<String>()
        var paths: [String] = []

        for index in 0..<actualCount {
            if paths.count >= limit { break }
            let fd = fds[index]
            guard fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { continue }
            var info = vnode_fdinfowithpath()
            let readSize = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, vnodeInfoSize)
            guard readSize == vnodeInfoSize else { continue }
            let path = withUnsafePointer(to: info.pvip.vip_path) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cstr in
                    String(cString: cstr)
                }
            }
            if !path.isEmpty, seen.insert(path).inserted {
                paths.append(path)
            }
        }
        return paths.sorted()
    }

    private static func signingInfo(for executablePath: String?) -> (identifier: String?, teamID: String?, isSigned: Bool) {
        guard let executablePath, !executablePath.isEmpty else {
            return (nil, nil, false)
        }
        let url = URL(fileURLWithPath: executablePath)
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode else {
            return (nil, nil, false)
        }
        var infoCF: CFDictionary?
        let status = SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF)
        guard status == errSecSuccess, let dict = infoCF as? [String: Any] else {
            return (nil, nil, false)
        }
        let identifier = dict[kSecCodeInfoIdentifier as String] as? String
        let teamID = dict[kSecCodeInfoTeamIdentifier as String] as? String
        return (identifier, teamID, identifier != nil)
    }
}
