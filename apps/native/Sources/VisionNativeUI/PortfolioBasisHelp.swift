import SwiftUI
import VisionNativeCore

struct PortfolioBasisHelp: View {
    let settings: NativeAppSettings
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme

    var body: some View {
        DisclosureGroup(strings.t(.settingsGeneralCostBasisMethod)) {
            Text(explanation)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .font(.visionCallout)
        .foregroundStyle(theme.secondaryLabel)
    }

    private var explanation: String {
        let name: String
        switch settings.costBasisMethod {
        case .weightedAvg: name = strings.t(.settingsGeneralCostBasisMethodWeightedAvg)
        case .fifo: name = strings.t(.settingsGeneralCostBasisMethodFifo)
        case .lifo: name = strings.t(.settingsGeneralCostBasisMethodLifo)
        case .unknown: return strings.t(.settingsGeneralCostBasisMethodHint)
        }
        return strings.t(.portfolioBasisHelp, ["method": name])
    }
}
