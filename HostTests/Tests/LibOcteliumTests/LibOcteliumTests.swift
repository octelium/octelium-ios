import COctelium
import Foundation
import OcteliumCore
import OcteliumProto
import Synchronization
import XCTest

@testable import LibOctelium

private final class Handler: TunnelHandler {
    private struct State {
        var statuses: [TunnelStatus] = []
        var logs: [LogEntry] = []
        var requests: [(UInt64, TunnelRequest)] = []
        var readCount = 0
    }

    private let state = Mutex(State())

    var logs: [LogEntry] {
        state.withLock { $0.logs }
    }

    var readCount: Int {
        state.withLock { $0.readCount }
    }

    func readPackets() {
        state.withLock { $0.readCount += 1 }
    }

    func writePackets(_ packets: [Data]) {}

    func onStatus(_ status: TunnelStatus) {
        state.withLock { $0.statuses.append(status) }
    }

    func onLog(_ log: LogEntry) {
        state.withLock { $0.logs.append(log) }
    }

    func onRequest(_ requestID: UInt64, _ request: TunnelRequest) {
        state.withLock { $0.requests.append((requestID, request)) }
    }

    func awaitStatus(_ fn: (TunnelStatus) -> Bool) async throws -> TunnelStatus {
        try await wait("the status") {
            state.withLock { st in
                guard let idx = st.statuses.firstIndex(where: fn) else {
                    return nil
                }

                let ret = st.statuses[idx]
                st.statuses.removeFirst(idx + 1)
                return ret
            }
        }
    }

    func awaitRequest() async throws -> (UInt64, TunnelRequest) {
        try await wait("the request") {
            state.withLock { st in
                st.requests.isEmpty ? nil : st.requests.removeFirst()
            }
        }
    }

    func awaitReadCount(_ arg: Int) async throws {
        _ = try await wait("the packets to be read") {
            state.withLock { $0.readCount >= arg ? true : nil }
        }
    }

    private func wait<T>(_ name: String, _ fn: () -> T?) async throws -> T {
        let deadline = Date().addingTimeInterval(10)

        while Date() < deadline {
            if let ret = fn() {
                return ret
            }

            try await Task.sleep(for: .milliseconds(50))
        }

        throw StatusError(.deadlineExceeded, "Timed out waiting for \(name)")
    }
}

final class LibOcteliumTests: XCTestCase {

    private func getGateway(_ id: String, _ tunnelMode: TunnelMode) -> Userv1.Gateway {
        var ret = Userv1.Gateway()
        ret.id = id
        ret.addresses = ["127.0.0.1"]
        ret.cidrs = ["10.100.0.0/16", "fdee:100::/64"]

        if tunnelMode == .quicv0 {
            ret.quicv0.port = 1
        } else {
            ret.wireguard.port = 51820
            ret.wireguard.publicKey = "AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI="
            ret.wireguard.usePresharedKey = true
        }

        return ret
    }

    private func getConfig(
        tunnelMode: TunnelMode = .wireguard,
        key: Data? = Data(repeating: 1, count: 32),
        presharedKeyRoot: Data = Data()
    ) -> TunnelConfig {
        var state = Userv1.ConnectionState()
        state.mtu = 1400
        state.l3Mode = .both

        var address = Metav1.DualStackNetwork()
        address.v4 = "10.200.0.2/32"
        address.v6 = "fdee:200::2/128"
        state.addresses = [address]

        state.gateways = [getGateway("gw-1", tunnelMode)]
        state.dns.servers = ["fdee:100::53"]
        state.cidr.v4 = "10.100.0.0/16"
        state.cidr.v6 = "fdee:100::/64"

        if let key {
            state.x25519Key = key
        }
        state.wireguardPresharedKeyRoot = presharedKeyRoot

        return TunnelConfig(
            domain: "example.com",
            state: state,
            preferences: TunnelPreferences(tunnelMode: tunnelMode, dnsMode: .default, keepAliveSeconds: -1)
        )
    }

    private func getPacket() -> Data {
        var ret = Data([0x45, 0, 0, 28, 0, 0, 0, 0, 64, 17, 0, 0, 10, 200, 0, 2, 10, 100, 0, 1])
        ret.append(contentsOf: [0x30, 0x39, 0, 53, 0, 8, 0, 0])
        return ret
    }

    func testABI() {
        XCTAssertEqual(abiVersionMajor, octelium_abi_version() >> 16)
        XCTAssertEqual(LibOctelium.hostABIVersion, LibOctelium.getABIVersion())
        XCTAssertFalse(LibOctelium.getVersion().isEmpty)
        XCTAssertEqual("6.0", formatABIVersion(LibOctelium.getABIVersion()))
        XCTAssertNoThrow(try LibOctelium.checkABI())
    }

    func testWireGuard() async throws {
        let handler = Handler()
        let lib = try LibOctelium.create(handler, logLevel: .debug)

        XCTAssertThrowsError(try lib.setConfig(getConfig(key: nil))) { err in
            XCTAssertEqual(.invalidArgument, (err as? TunnelError)?.code)
            XCTAssertFalse((err as? TunnelError)?.message.isEmpty ?? true)
        }

        let revision = try lib.setConfig(getConfig())
        XCTAssertGreaterThan(revision, 0)

        let (id, req) = try await handler.awaitRequest()
        guard case .applyNetworkConfig(let cfg) = req else {
            return XCTFail()
        }

        XCTAssertEqual(["10.200.0.2/32", "fdee:200::2/128"], cfg.addresses)
        XCTAssertEqual(["10.100.0.0/16", "fdee:100::/64"], cfg.routes)
        XCTAssertEqual(1400, cfg.mtu)
        XCTAssertEqual(["fdee:100::53"], cfg.dns?.servers)
        XCTAssertEqual(true, cfg.dns?.searchDomains.contains("local.example.com"))
        XCTAssertGreaterThan(cfg.generation, 0)

        let spec = try getTunnelSpec(cfg)
        XCTAssertEqual(["10.100.0.0/16", "fdee:100::/64"], spec.routes.map(\.description))

        XCTAssertEqual(TunnelError.Code.notFound.rawValue, lib.complete(id + 1000, .applyNetworkConfig))

        XCTAssertEqual(0, handler.readCount)
        XCTAssertEqual(0, lib.complete(id, .applyNetworkConfig))

        let st = try await handler.awaitStatus { $0.state == .connected }
        XCTAssertEqual(revision, st.revision)

        try await handler.awaitReadCount(1)
        XCTAssertEqual(0, lib.sendPackets([getPacket(), getPacket()]))
        try await handler.awaitReadCount(2)
        XCTAssertEqual(0, lib.sendPackets([]))
        try await handler.awaitReadCount(3)

        lib.setNetworkState(NetworkState(isAvailable: false, id: ""))
        _ = try await handler.awaitStatus { $0.state == .reconnecting }

        lib.setNetworkState(NetworkState(isAvailable: true, id: "100"))
        _ = try await handler.awaitStatus { $0.state == .connected }

        XCTAssertTrue(handler.logs.contains { $0.level == .debug })

        lib.close()
        lib.close()

        XCTAssertEqual(TunnelError.Code.notFound.rawValue, lib.complete(id, .applyNetworkConfig))
        XCTAssertEqual(TunnelError.Code.notFound.rawValue, lib.sendPackets([getPacket()]))
        XCTAssertThrowsError(try lib.setConfig(getConfig())) { err in
            XCTAssertEqual(.invalidState, (err as? TunnelError)?.code)
        }
    }

    func testWireGuardPresharedKey() async throws {
        let handler = Handler()
        let lib = try LibOctelium.create(handler, logLevel: .debug)

        XCTAssertThrowsError(try lib.setConfig(getConfig(presharedKeyRoot: Data(repeating: 3, count: 16)))) { err in
            XCTAssertEqual(.invalidArgument, (err as? TunnelError)?.code)
        }

        _ = try lib.setConfig(getConfig(presharedKeyRoot: Data(repeating: 3, count: 32)))
        _ = try await handler.awaitRequest()

        lib.close()
    }

    func testQUICV0() async throws {
        let handler = Handler()
        let lib = try LibOctelium.create(handler, logLevel: .debug)

        _ = try lib.setConfig(getConfig(tunnelMode: .quicv0, key: nil))

        let (applyID, _) = try await handler.awaitRequest()

        XCTAssertEqual(0, lib.complete(applyID, .applyNetworkConfig))

        let (tokenID, token) = try await handler.awaitRequest()
        XCTAssertEqual(.getAccessToken, token)

        XCTAssertEqual(0, lib.complete(tokenID, .error(.unauthenticated, "Authentication is required")))

        let st = try await handler.awaitStatus { $0.error == .unauthenticated }
        XCTAssertEqual(.connecting, st.state)

        lib.close()
    }

    func testPlatformError() async throws {
        let handler = Handler()
        let lib = try LibOctelium.create(handler)

        _ = try lib.setConfig(getConfig())

        let (id, _) = try await handler.awaitRequest()
        XCTAssertEqual(0, lib.complete(id, .error(.platform, "The VPN configuration could not be applied")))

        let st = try await handler.awaitStatus { $0.state == .failed }
        XCTAssertEqual(.platform, st.error)
        XCTAssertTrue(st.message.contains("The VPN configuration could not be applied"))

        lib.close()
    }
}
