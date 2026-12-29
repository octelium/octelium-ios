import Foundation
import NetworkExtension
import OcteliumCore

let vpnMessageTimeout: TimeInterval = 5
let tunnelOwnerKey = "owner"
let tunnelOwner = "app"

func getVPNState(_ arg: NEVPNStatus?) -> VPNState {
    switch arg {
    case .invalid:
        return .invalid
    case .connecting:
        return .connecting
    case .connected:
        return .connected
    case .reasserting:
        return .reasserting
    case .disconnecting:
        return .disconnecting
    default:
        return .disconnected
    }
}

func getTunnelProtocol(_ arg: NETunnelProviderManager) -> NETunnelProviderProtocol? {
    arg.protocolConfiguration as? NETunnelProviderProtocol
}

func getTunnelDomain(_ arg: NETunnelProviderProtocol?) -> String? {
    arg?.providerConfiguration?[tunnelDomainKey] as? String
}

func isTunnelOwned(_ arg: NETunnelProviderProtocol?) -> Bool {
    arg?.providerConfiguration?[tunnelOwnerKey] as? String == tunnelOwner
}

func setTunnelProtocol(_ arg: NETunnelProviderProtocol, bundleIdentifier: String, domain: String) {
    var cfg = arg.providerConfiguration ?? [:]
    cfg[tunnelDomainKey] = domain
    cfg[tunnelOwnerKey] = tunnelOwner

    arg.providerBundleIdentifier = bundleIdentifier
    arg.serverAddress = domain
    arg.providerConfiguration = cfg
    arg.includeAllNetworks = false
    arg.enforceRoutes = true
    arg.disconnectOnSleep = false
}

private final class ResponseOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<Data?, Never>?

    init(_ cont: CheckedContinuation<Data?, Never>) {
        self.cont = cont
    }

    func resume(_ arg: Data?) {
        lock.lock()
        let ret = cont
        cont = nil
        lock.unlock()

        ret?.resume(returning: arg)
    }
}

@MainActor
final class VPNController {
    private var managers: [NETunnelProviderManager] = []
    private var observer: NSObjectProtocol?
    private var revision = 0
    private var savingCount = 0
    private var needsLoad = false

    var onChange: (() -> Void)?

    let providerBundleIdentifier: String = getInfoString("OcteliumTunnelBundleID")
        ?? "\(Bundle.main.bundleIdentifier ?? "com.octelium.client").tunnel"

    var manager: NETunnelProviderManager? {
        managers.first
    }

    var state: VPNState {
        getVPNState(manager?.connection.status)
    }

    var domain: String? {
        manager.flatMap { getTunnelDomain(getTunnelProtocol($0)) }
    }

    var isOnDemandEnabled: Bool {
        manager?.isOnDemandEnabled ?? false
    }

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    func load() async {
        if savingCount > 0 {
            needsLoad = true
            return
        }

        revision += 1
        let current = revision

        do {
            let ret = try await NETunnelProviderManager.loadAllFromPreferences().filter {
                getTunnelProtocol($0)?.providerBundleIdentifier == providerBundleIdentifier
            }

            if current == revision {
                setManagers(ret)
            }
        } catch {
            Log.app.error("Could not load the VPN configuration: \(error.localizedDescription, privacy: .public)")
        }
    }

    func connect(_ domain: String, onDemand: Bool) async throws {
        let ret = try await configure(domain, onDemand: onDemand)

        guard let session = ret.connection as? NETunnelProviderSession else {
            throw StatusError(.internal, "The VPN session is not available")
        }

        do {
            try session.startTunnel(options: [tunnelDomainKey: domain as NSString])
        } catch {
            throw StatusError(.unavailable, "Could not start the VPN: \(error.localizedDescription)")
        }
    }

    func disconnect() async throws {
        guard let manager else {
            return
        }

        var saveErr: Error?
        if isOwned(manager) && manager.isOnDemandEnabled {
            manager.isOnDemandEnabled = false

            do {
                try await save(manager)
            } catch {
                saveErr = error
            }
        }

        manager.connection.stopVPNTunnel()

        if let saveErr {
            throw saveErr
        }
    }

    func remove() async throws {
        for itm in managers where isOwned(itm) {
            do {
                try await itm.removeFromPreferences()
            } catch {
                throw StatusError(.internal, "Could not remove the VPN configuration: \(error.localizedDescription)")
            }

            managers.removeAll { $0 === itm }
        }

        revision += 1
        onChange?()
    }

    func setOnDemand(_ domain: String?) async throws {
        guard let domain else {
            guard let manager, isOwned(manager), manager.isOnDemandEnabled else {
                return
            }

            manager.isOnDemandEnabled = false
            try await save(manager)
            onChange?()
            return
        }

        _ = try await configure(domain, onDemand: true)
    }

    func sendMessage(_ msg: TunnelMessage) async -> Data? {
        guard let session = manager?.connection as? NETunnelProviderSession, isVPNActive(state) else {
            return nil
        }

        return await withCheckedContinuation { cont in
            let once = ResponseOnce(cont)

            do {
                try session.sendProviderMessage(encodeTunnelMessage(msg)) { data in
                    once.resume(data)
                }
            } catch {
                once.resume(nil)
                return
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + vpnMessageTimeout) {
                once.resume(nil)
            }
        }
    }

    func fetchLastDisconnectError() async -> Error? {
        guard let connection = manager?.connection else {
            return nil
        }

        return await withCheckedContinuation { cont in
            connection.fetchLastDisconnectError { err in
                cont.resume(returning: err)
            }
        }
    }

    private func configure(_ domain: String, onDemand: Bool) async throws -> NETunnelProviderManager {
        let managed = managers.first {
            !isOwned($0) && getTunnelDomain(getTunnelProtocol($0)) == domain
        }

        if let managed {
            if !managed.isEnabled {
                managed.isEnabled = true
                try await save(managed)
            }

            setManager(managed)
            return managed
        }

        let ret = managers.first { isOwned($0) } ?? NETunnelProviderManager()

        let proto = getTunnelProtocol(ret) ?? NETunnelProviderProtocol()
        setTunnelProtocol(proto, bundleIdentifier: providerBundleIdentifier, domain: domain)

        ret.protocolConfiguration = proto
        ret.localizedDescription = "Octelium"
        ret.isEnabled = true
        ret.onDemandRules = [NEOnDemandRuleConnect()]
        ret.isOnDemandEnabled = onDemand

        try await save(ret)
        setManager(ret)

        return ret
    }

    private func save(_ arg: NETunnelProviderManager) async throws {
        savingCount += 1
        revision += 1

        var ret: Error?
        do {
            try await doSave(arg)
        } catch {
            ret = error
            needsLoad = true
        }

        savingCount -= 1
        if savingCount == 0 && needsLoad {
            needsLoad = false
            await load()
        }

        if let ret {
            throw ret
        }
    }

    private func doSave(_ arg: NETunnelProviderManager) async throws {
        do {
            try await arg.saveToPreferences()
            try await arg.loadFromPreferences()
        } catch {
            let err = error as NSError
            if err.domain == NEVPNErrorDomain && err.code == NEVPNError.configurationReadWriteFailed.rawValue {
                throw StatusError(
                    .permissionDenied,
                    "Octelium needs your permission to add a VPN configuration in order to route the Cluster traffic of this device."
                )
            }

            throw StatusError(.internal, "Could not save the VPN configuration: \(err.localizedDescription)")
        }
    }

    private func isOwned(_ arg: NETunnelProviderManager) -> Bool {
        isTunnelOwned(getTunnelProtocol(arg))
    }

    private func setManagers(_ arg: [NETunnelProviderManager]) {
        let domain = self.domain

        managers = arg
        selectManager { domain != nil && getTunnelDomain(getTunnelProtocol($0)) == domain }
        refresh()
    }

    private func setManager(_ arg: NETunnelProviderManager) {
        if !managers.contains(where: { $0 === arg }) {
            managers.append(arg)
        }

        selectManager { $0 === arg }
        onChange?()
    }

    private func refresh() {
        if !isVPNActive(state) {
            selectManager { isVPNActive(getVPNState($0.connection.status)) }
        }

        onChange?()
    }

    private func selectManager(_ fn: (NETunnelProviderManager) -> Bool) {
        if let idx = managers.firstIndex(where: fn) {
            managers.swapAt(0, idx)
        }
    }
}
