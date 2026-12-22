import OcteliumProto

public let tunnelModes: [Daemonv1.ConnectionOptions.TunnelMode] = [
    .unspecified,
    .wireguard,
    .quicv0,
]

public let l3Modes: [Daemonv1.ConnectionOptions.L3Mode] = [
    .unspecified,
    .both,
    .v4,
    .v6,
]

public let dnsModes: [Daemonv1.ConnectionOptions.DNS.Mode] = [
    .default,
    .full,
    .disabled,
]

public func getDNSModeOptionLabel(_ arg: Daemonv1.ConnectionOptions.DNS.Mode) -> String {
    switch arg {
    case .full: "Full DNS"
    case .disabled: "Disabled"
    default: "Split DNS"
    }
}

public struct DomainSettingsForm: Equatable, Sendable {
    public var autoConnect: Bool
    public var tunnelMode: Daemonv1.ConnectionOptions.TunnelMode
    public var dnsMode: Daemonv1.ConnectionOptions.DNS.Mode
    public var l3Mode: Daemonv1.ConnectionOptions.L3Mode

    public init(
        autoConnect: Bool = false,
        tunnelMode: Daemonv1.ConnectionOptions.TunnelMode = .unspecified,
        dnsMode: Daemonv1.ConnectionOptions.DNS.Mode = .default,
        l3Mode: Daemonv1.ConnectionOptions.L3Mode = .unspecified
    ) {
        self.autoConnect = autoConnect
        self.tunnelMode = tunnelMode
        self.dnsMode = dnsMode
        self.l3Mode = l3Mode
    }
}

public func getDomainSettingsForm(_ settings: Daemonv1.DomainSettings?) -> DomainSettingsForm {
    guard let settings else {
        return DomainSettingsForm()
    }

    let options = settings.connectionOptions

    return DomainSettingsForm(
        autoConnect: settings.autoConnect,
        tunnelMode: tunnelModes.contains(options.tunnelMode) ? options.tunnelMode : .unspecified,
        dnsMode: dnsModes.contains(options.dns.mode) ? options.dns.mode : .default,
        l3Mode: l3Modes.contains(options.l3Mode) ? options.l3Mode : .unspecified
    )
}

public func toDomainSettings(_ domain: String, _ form: DomainSettingsForm) -> Daemonv1.DomainSettings {
    var ret = Daemonv1.DomainSettings()
    ret.domain = domain
    ret.autoConnect = form.autoConnect
    ret.connectionOptions.tunnelMode = form.tunnelMode
    ret.connectionOptions.l3Mode = form.l3Mode
    ret.connectionOptions.dns.mode = form.dnsMode

    return ret
}
