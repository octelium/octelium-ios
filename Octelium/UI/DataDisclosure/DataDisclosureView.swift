import OcteliumCore
import SwiftUI

private struct DataDisclosureItem: Identifiable {
    let title: String
    let icon: String
    let text: String

    var id: String {
        title
    }
}

private let dataDisclosureItems = [
    DataDisclosureItem(
        title: "Traffic and DNS",
        icon: "network",
        text: "The traffic and the DNS queries of the resources of your Cluster are sent to it through an encrypted tunnel. The rest of your traffic does not go through Octelium. Your other DNS queries are only sent to the Cluster if you choose Full DNS in the settings."
    ),
    DataDisclosureItem(
        title: "Sign in",
        icon: "person.badge.key",
        text: "The Cluster receives your credentials, your IP address, the name of this device, the type of its operating system and an identifier that this app generates for it. They are used to authenticate you and to enforce the access policies of the Cluster."
    ),
    DataDisclosureItem(
        title: "Stored on this device",
        icon: "internaldrive",
        text: "The domains of your Clusters, their settings and your Session tokens are stored encrypted. Signing out removes the Session tokens."
    ),
    DataDisclosureItem(
        title: "No telemetry",
        icon: "checkmark.shield",
        text: "The developer of Octelium does not collect, sell or share any data. This app has no telemetry, analytics or ads. Whoever hosts your Cluster decides what it logs and how long the logs are kept."
    ),
]

struct DataDisclosureView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.octColors) private var colors

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                LogoCircle(size: 96)
                    .padding(.top, 24)

                Text("How Octelium uses your data")
                    .font(.ubuntu(24, .bold, relativeTo: .title2))
                    .foregroundStyle(colors.strong)
                    .multilineTextAlignment(.center)
                    .padding(.top, 24)

                Text("Octelium uses a VPN to connect this device to an Octelium Cluster that is hosted by you or your organization. Your data is only sent to that Cluster.")
                    .font(.ubuntu(14, .medium))
                    .foregroundStyle(colors.muted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .padding(.top, 8)

                VStack(alignment: .leading, spacing: 20) {
                    ForEach(dataDisclosureItems) { itm in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: itm.icon)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(colors.muted)
                                .frame(width: 26)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(itm.title)
                                    .font(.ubuntu(15, .bold))
                                    .foregroundStyle(colors.strong)

                                Text(itm.text)
                                    .font(.ubuntu(13, .medium, relativeTo: .subheadline))
                                    .foregroundStyle(colors.body)
                                    .lineSpacing(3)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 28)

                OctButton(text: "Agree and continue", icon: "arrow.right", size: .lg, fullWidth: true) {
                    model.acceptDataDisclosure()
                }
                .padding(.top, 28)

                if let url = URL(string: privacyPolicyURL) {
                    Link("Privacy Policy", destination: url)
                        .font(.ubuntu(14, .bold))
                        .foregroundStyle(colors.strong)
                        .padding(.vertical, 20)
                }
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }
}
