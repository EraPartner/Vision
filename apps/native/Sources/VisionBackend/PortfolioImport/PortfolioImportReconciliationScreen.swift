import Foundation
import VisionNativeCore

/// The plan as the review screen holds it (ADR-292), equal to what decoding its JSON form gives.
extension ReconciliationPlan {
    var screenValue: PortfolioImportReconciliationPlan {
        PortfolioImportReconciliationPlan(
            batchIds: batchIDs, adoptPolicy: adoptPolicy?.reviewerChoice,
            batchPolicies: batchPolicies.compactMap { policy in
                policy.adoptPolicy.reviewerChoice.map { .init(batchId: policy.batchID, adoptPolicy: $0) }
            },
            rowChoices: rowChoices.map {
                .init(batchId: $0.batchID, rowId: $0.rowID, choice: $0.choice.screenValue)
            },
            ready: ready, actions: actions.map(\.screenValue), blockers: blockers.map(\.screenValue),
            summary: Dictionary(uniqueKeysWithValues: summary.map { ($0.key.rawValue, $0.value) }))
    }
}

extension AdoptionPolicy {
    /// The policy as a reviewer picks it; `exact` is no choice, and no scope carries it.
    fileprivate var reviewerChoice: PortfolioImportReconciliationPolicy? {
        switch self {
        case .exact: nil
        case .preserveExisting: .preserveExisting
        case .preferSource: .preferSource
        }
    }
}

extension RowChoiceAnswer {
    fileprivate var screenValue: PortfolioImportRowChoice.Choice {
        switch self {
        case .keepBoth: .keepBoth
        case .sameTransaction: .sameTransaction
        }
    }
}

extension PlanIssue {
    fileprivate var screenValue: PortfolioImportReconciliationBlocker {
        PortfolioImportReconciliationBlocker(
            batchId: batchID, rowId: rowID, rowOrdinal: rowOrdinal, reason: reason.rawValue,
            candidateTransactionIds: candidateTransactionIDs.map { Decimal($0.rawValue) })
    }
}

extension PlanAction {
    fileprivate var screenValue: PortfolioImportReconciliationAction {
        PortfolioImportReconciliationAction(
            batchId: batchID, rowId: rowID, rowOrdinal: rowOrdinal, action: action.rawValue,
            investmentId: investmentID ?? nil, policy: policy?.rawValue,
            existingTransactionId: existingTransactionID.map { PortfolioTransactionID($0.rawValue) },
            source: source?.screenValue, existing: existing?.screenValue,
            corrections: corrections?.map(\.rawValue), adjustment: adjustment?.screenValue,
            transfer: transfer?.screenValue, economicsProven: economicsProven,
            crossFormat: crossFormat ? true : nil, cash: cash ? true : nil, duplicateOfRowId: duplicateOfRowID)
    }
}

extension PlanValues {
    fileprivate var screenValue: TaxValue {
        switch self {
        case .transaction(let values, let includedInUnits):
            var fields = Dictionary(
                uniqueKeysWithValues: PlanValueField.allCases.map { field in
                    (field.rawValue, values[field].map(TaxValue.string) ?? .null)
                })
            if includedInUnits { fields["income_recognition_role"] = .string("included_in_units") }
            return .object(fields)
        case .cash(let day, let amount, let currency):
            return .object([
                "date": day.map(TaxValue.string) ?? .null, "amount": .string(amount),
                "currency": .string(currency.rawValue),
            ])
        }
    }
}

extension PlanAction.Transfer {
    fileprivate var screenValue: TaxValue {
        .object([
            "date": .string(day), "units": .string(units), "feeUnits": .string(feeUnits),
            "receivedUnits": .string(receivedUnits),
            "sourceAccountId": .number(Decimal(sourceAccountID.rawValue)),
            "destinationAccountId": .number(Decimal(destinationAccountID.rawValue)),
        ])
    }
}

extension PlanAction.Adjustment {
    fileprivate var screenValue: TaxValue {
        .object([
            "date": .string(day), "units": .string(units), "kind": .string(kind.rawValue),
            "basisPolicy": .string(basisPolicy.rawValue), "accountId": .number(Decimal(accountID.rawValue)),
        ])
    }
}
