// Hand-maintained Swift source (ADR-280). It was once generated from openapi.yaml;
// that generator is gone and this file is now the source of truth: edit it directly.

/// One identifier type per entity the OpenAPI spec has ids for (`API/Types/Identifier.swift`
/// holds the generic types). Ids of different entities never convert into one another.
/// The id of a Account (an integer on the wire).
public enum AccountIDTag: IdentifierTag, Sendable {}
public typealias AccountID = IntIdentifier<AccountIDTag>

/// The id of a AiConversation (a string on the wire).
public enum AiConversationIDTag: IdentifierTag, Sendable {}
public typealias AiConversationID = StringIdentifier<AiConversationIDTag>

/// The id of a AiInvestigation (a string on the wire).
public enum AiInvestigationIDTag: IdentifierTag, Sendable {}
public typealias AiInvestigationID = StringIdentifier<AiInvestigationIDTag>

/// The id of a AiMessage (a string on the wire).
public enum AiMessageIDTag: IdentifierTag, Sendable {}
public typealias AiMessageID = StringIdentifier<AiMessageIDTag>

/// The id of a AnalysisColumn (a string on the wire).
public enum AnalysisColumnIDTag: IdentifierTag, Sendable {}
public typealias AnalysisColumnID = StringIdentifier<AnalysisColumnIDTag>

/// The id of a AnalysisMonitor (a string on the wire).
public enum AnalysisMonitorIDTag: IdentifierTag, Sendable {}
public typealias AnalysisMonitorID = StringIdentifier<AnalysisMonitorIDTag>

/// The id of a AnalysisMonitorNotification (a string on the wire).
public enum AnalysisMonitorNotificationIDTag: IdentifierTag, Sendable {}
public typealias AnalysisMonitorNotificationID = StringIdentifier<AnalysisMonitorNotificationIDTag>

/// The id of a AnalysisMonitorObservation (a string on the wire).
public enum AnalysisMonitorObservationIDTag: IdentifierTag, Sendable {}
public typealias AnalysisMonitorObservationID = StringIdentifier<AnalysisMonitorObservationIDTag>

/// The id of a AnalysisRun (a string on the wire).
public enum AnalysisRunIDTag: IdentifierTag, Sendable {}
public typealias AnalysisRunID = StringIdentifier<AnalysisRunIDTag>

/// The id of a Attachment (a string on the wire).
public enum AttachmentIDTag: IdentifierTag, Sendable {}
public typealias AttachmentID = StringIdentifier<AttachmentIDTag>

/// The id of a Category (an integer on the wire).
public enum CategoryIDTag: IdentifierTag, Sendable {}
public typealias CategoryID = IntIdentifier<CategoryIDTag>

/// The id of a CustomParserConfig (an integer on the wire).
public enum CustomParserConfigIDTag: IdentifierTag, Sendable {}
public typealias CustomParserConfigID = IntIdentifier<CustomParserConfigIDTag>

/// The id of a ImportBatch (a string on the wire).
public enum ImportBatchIDTag: IdentifierTag, Sendable {}
public typealias ImportBatchID = StringIdentifier<ImportBatchIDTag>

/// The id of a ImportRow (an integer on the wire).
public enum ImportRowIDTag: IdentifierTag, Sendable {}
public typealias ImportRowID = IntIdentifier<ImportRowIDTag>

/// The id of a InstrumentProviderMapping (an integer on the wire).
public enum InstrumentProviderMappingIDTag: IdentifierTag, Sendable {}
public typealias InstrumentProviderMappingID = IntIdentifier<InstrumentProviderMappingIDTag>

/// The id of a Investment (an integer on the wire).
public enum InvestmentIDTag: IdentifierTag, Sendable {}
public typealias InvestmentID = IntIdentifier<InvestmentIDTag>

/// The id of a PlannedTransaction (an integer on the wire).
public enum PlannedTransactionIDTag: IdentifierTag, Sendable {}
public typealias PlannedTransactionID = IntIdentifier<PlannedTransactionIDTag>

/// The id of a PlannedTransactionExecution (an integer on the wire).
public enum PlannedTransactionExecutionIDTag: IdentifierTag, Sendable {}
public typealias PlannedTransactionExecutionID = IntIdentifier<PlannedTransactionExecutionIDTag>

/// The id of a PortfolioImportBatch (a string on the wire).
public enum PortfolioImportBatchIDTag: IdentifierTag, Sendable {}
public typealias PortfolioImportBatchID = StringIdentifier<PortfolioImportBatchIDTag>

/// The id of a PortfolioImportBatchNumeric (an integer on the wire).
public enum PortfolioImportBatchNumericIDTag: IdentifierTag, Sendable {}
public typealias PortfolioImportBatchNumericID = IntIdentifier<PortfolioImportBatchNumericIDTag>

/// The id of a PortfolioImportRow (an integer on the wire).
public enum PortfolioImportRowIDTag: IdentifierTag, Sendable {}
public typealias PortfolioImportRowID = IntIdentifier<PortfolioImportRowIDTag>

/// The id of a PortfolioParserConfig (an integer on the wire).
public enum PortfolioParserConfigIDTag: IdentifierTag, Sendable {}
public typealias PortfolioParserConfigID = IntIdentifier<PortfolioParserConfigIDTag>

/// The id of a PortfolioTransaction (an integer on the wire).
public enum PortfolioTransactionIDTag: IdentifierTag, Sendable {}
public typealias PortfolioTransactionID = IntIdentifier<PortfolioTransactionIDTag>

/// The id of a Recipient (an integer on the wire).
public enum RecipientIDTag: IdentifierTag, Sendable {}
public typealias RecipientID = IntIdentifier<RecipientIDTag>

/// The id of a RecipientGroup (an integer on the wire).
public enum RecipientGroupIDTag: IdentifierTag, Sendable {}
public typealias RecipientGroupID = IntIdentifier<RecipientGroupIDTag>

/// The id of a RecipientPattern (an integer on the wire).
public enum RecipientPatternIDTag: IdentifierTag, Sendable {}
public typealias RecipientPatternID = IntIdentifier<RecipientPatternIDTag>

/// The id of a ResearchDocument (a string on the wire).
public enum ResearchDocumentIDTag: IdentifierTag, Sendable {}
public typealias ResearchDocumentID = StringIdentifier<ResearchDocumentIDTag>

/// The id of a ResearchDossier (a string on the wire).
public enum ResearchDossierIDTag: IdentifierTag, Sendable {}
public typealias ResearchDossierID = StringIdentifier<ResearchDossierIDTag>

/// The id of a ResearchDossierEvidence (a string on the wire).
public enum ResearchDossierEvidenceIDTag: IdentifierTag, Sendable {}
public typealias ResearchDossierEvidenceID = StringIdentifier<ResearchDossierEvidenceIDTag>

/// The id of a SavedAnalysis (a string on the wire).
public enum SavedAnalysisIDTag: IdentifierTag, Sendable {}
public typealias SavedAnalysisID = StringIdentifier<SavedAnalysisIDTag>

/// The id of a SavedChart (an integer on the wire).
public enum SavedChartIDTag: IdentifierTag, Sendable {}
public typealias SavedChartID = IntIdentifier<SavedChartIDTag>

/// The id of a Split (an integer on the wire).
public enum SplitIDTag: IdentifierTag, Sendable {}
public typealias SplitID = IntIdentifier<SplitIDTag>

/// The id of a SplitPayment (an integer on the wire).
public enum SplitPaymentIDTag: IdentifierTag, Sendable {}
public typealias SplitPaymentID = IntIdentifier<SplitPaymentIDTag>

/// The id of a Tag (an integer on the wire).
public enum TagIDTag: IdentifierTag, Sendable {}
public typealias TagID = IntIdentifier<TagIDTag>

/// The id of a TaxPartnerActivity (a string on the wire).
public enum TaxPartnerActivityIDTag: IdentifierTag, Sendable {}
public typealias TaxPartnerActivityID = StringIdentifier<TaxPartnerActivityIDTag>

/// The id of a TaxRelationshipEvent (a string on the wire).
public enum TaxRelationshipEventIDTag: IdentifierTag, Sendable {}
public typealias TaxRelationshipEventID = StringIdentifier<TaxRelationshipEventIDTag>

/// The id of a Transaction (an integer on the wire).
public enum TransactionIDTag: IdentifierTag, Sendable {}
public typealias TransactionID = IntIdentifier<TransactionIDTag>

/// The id of a WatchlistItem (an integer on the wire).
public enum WatchlistItemIDTag: IdentifierTag, Sendable {}
public typealias WatchlistItemID = IntIdentifier<WatchlistItemIDTag>
