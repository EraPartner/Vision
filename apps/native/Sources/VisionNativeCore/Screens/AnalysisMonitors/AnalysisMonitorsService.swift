import Foundation

public protocol AnalysisMonitorsService: Sendable {
    func monitorRules(offset: Int) async throws -> AnalysisMonitorPage<AnalysisMonitorRule>
    func monitorAnalyses() async throws -> [AnalysisSaved]
    func monitorDossiers(offset: Int) async throws -> AnalysisMonitorPage<AnalysisMonitorDossier>
    func monitorObservations(id: AnalysisMonitorID, offset: Int) async throws -> AnalysisMonitorPage<AnalysisMonitorObservation>
    func monitorNotifications(offset: Int) async throws -> AnalysisMonitorPage<AnalysisMonitorNotification>
    func monitorCreate(_ input: TaxValue) async throws -> AnalysisMonitorRule
    func monitorUpdate(id: AnalysisMonitorID, patch: TaxValue) async throws -> AnalysisMonitorRule
    func monitorDelete(id: AnalysisMonitorID) async throws
    func monitorCheck(id: AnalysisMonitorID) async throws -> AnalysisMonitorObservation
    func monitorReadNotification(id: AnalysisMonitorNotificationID) async throws -> AnalysisMonitorNotification
}
