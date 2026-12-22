import SwiftUI
import VisionNativeCore

struct AIInvestigationPrivacyView: View {
    let researchMode: AIResearchMode
    let depth: AIInvestigationDepth
    let shell: NativeShellModel
    let localEndpoint: Bool
    @State private var isExpanded = false
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var researchCopy: [String] {
        switch researchMode {
        case .publicProviders:
            return [
                "aiResearch.publicProviders", "aiResearch.summary.researchProviders",
                "aiResearch.researchProvidersProfile",
            ]
        case .publicWeb:
            return ["aiResearch.publicWeb", "aiResearch.summary.researchWeb", "aiResearch.researchWebProfile"]
        case .localOnly:
            return ["aiResearch.localOnly", "aiResearch.summary.researchLocal", "aiResearch.researchLocalProfile"]
        case .unknown:
            return [
                NativeTextKey.aiResearchResearchProfilesTitle.rawValue,
                NativeTextKey.researchMappingStatusUnavailable.rawValue,
                NativeTextKey.researchMappingStatusUnavailable.rawValue,
            ]
        }
    }
    var body: some View {
        ResearchCard {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) { summaries }
                VStack(alignment: .leading, spacing: 16) { summaries }
            }
            Divider()
            DisclosureGroup(strings.t(.aiResearchModeGuideTitle), isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 14) {
                    if localEndpoint { profile("aiResearch.route", body: "aiResearch.modeLocalProfile") }
                    profile("aiResearch.researchProfilesTitle", body: researchCopy[2])
                    profile(
                        "aiResearch.depthProfilesTitle",
                        body: depth == .quick ? "aiResearch.quickProfile" : "aiResearch.detailedProfile")
                }.padding(.top, 10)
            }.font(.visionCallout)
        }.accessibilityElement(children: .contain)
            .accessibilityLabel(strings.t(.aiResearchSummaryTitle))
    }
    @ViewBuilder private var summaries: some View {
        if localEndpoint {
            summary(icon: "checkmark.shield", title: "aiResearch.summary.localTitle", body: "aiResearch.summary.localBody")
        }
        summary(icon: "magnifyingglass", title: researchCopy[0], body: researchCopy[1])
        summary(icon: "externaldrive", title: "aiResearch.summary.savedTitle", body: "aiResearch.summary.savedLocal")
    }
    private func summary(icon: String, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(theme.primary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(strings.t(title)).font(.visionCallout.weight(.semibold))
                Text(strings.t(body)).font(.visionCaption).foregroundStyle(theme.secondaryLabel).fixedSize(
                    horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func profile(_ title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(strings.t(title)).font(.visionCallout.weight(.medium))
            Text(strings.t(body)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
        }
    }
}
