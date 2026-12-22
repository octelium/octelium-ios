import OcteliumProto
import XCTest

@testable import OcteliumCore

final class SettingsTests: XCTestCase {

    func testGetDomainSettingsForm() {
        do {
            XCTAssertEqual(DomainSettingsForm(), getDomainSettingsForm(nil))
        }
        do {
            XCTAssertEqual(DomainSettingsForm(), getDomainSettingsForm(Daemonv1.DomainSettings()))
        }
        do {
            var settings = Daemonv1.DomainSettings()
            settings.domain = "example.com"
            settings.autoConnect = true
            settings.connectionOptions.tunnelMode = .quicv0
            settings.connectionOptions.l3Mode = .both
            settings.connectionOptions.dns.mode = .full
            settings.connectionOptions.mtu = 1400

            XCTAssertEqual(
                DomainSettingsForm(autoConnect: true, tunnelMode: .quicv0, dnsMode: .full, l3Mode: .both),
                getDomainSettingsForm(settings)
            )
        }
        do {
            var settings = Daemonv1.DomainSettings()
            settings.connectionOptions.dns.mode = .unspecified
            XCTAssertEqual(.default, getDomainSettingsForm(settings).dnsMode)
        }
        do {
            var settings = Daemonv1.DomainSettings()
            settings.connectionOptions.tunnelMode = .UNRECOGNIZED(9)
            settings.connectionOptions.l3Mode = .UNRECOGNIZED(9)
            XCTAssertEqual(.unspecified, getDomainSettingsForm(settings).tunnelMode)
            XCTAssertEqual(.unspecified, getDomainSettingsForm(settings).l3Mode)
        }
    }

    func testGetDNSModeOptionLabel() {
        XCTAssertEqual("Split DNS", getDNSModeOptionLabel(.default))
        XCTAssertEqual("Split DNS", getDNSModeOptionLabel(.unspecified))
        XCTAssertEqual("Full DNS", getDNSModeOptionLabel(.full))
        XCTAssertEqual("Disabled", getDNSModeOptionLabel(.disabled))
        XCTAssertEqual(3, Set(dnsModes.map { getDNSModeOptionLabel($0) }).count)
        XCTAssertEqual(3, tunnelModes.count)
        XCTAssertEqual(4, l3Modes.count)
    }

    func testToDomainSettings() {
        do {
            let ret = toDomainSettings("example.com", DomainSettingsForm())
            XCTAssertEqual("example.com", ret.domain)
            XCTAssertFalse(ret.autoConnect)
            XCTAssertEqual(.default, ret.connectionOptions.dns.mode)
            XCTAssertEqual(0, ret.connectionOptions.mtu)
            XCTAssertFalse(ret.connectionOptions.hasServiceOptions)
            XCTAssertEqual(.unspecified, ret.connectionOptions.implementationMode)
        }
        do {
            let form = DomainSettingsForm(
                autoConnect: true,
                tunnelMode: .wireguard,
                dnsMode: .disabled,
                l3Mode: .v4
            )
            let ret = toDomainSettings("example.com", form)
            XCTAssertEqual(form, getDomainSettingsForm(ret))
        }
        do {
            var settings = Daemonv1.DomainSettings()
            settings.connectionOptions.mtu = 576

            let ret = toDomainSettings("example.com", getDomainSettingsForm(settings))
            XCTAssertEqual(0, ret.connectionOptions.mtu)
        }
    }
}
