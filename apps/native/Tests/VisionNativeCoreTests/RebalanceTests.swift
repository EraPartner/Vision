import Foundation
import Testing

@testable import VisionNativeCore

@Suite("Rebalance shareable draft")
struct RebalanceURLTests {
    @Test func repeatedTargetsBlankCapAndUnfinishedFieldsSurviveRoundTrip() throws {
        let route = try #require(
            DestinationURL.Link(raw: "/portfolio/rebalance?source=custom&target=stocks%3A&target=%3A7%2C5&name=My+mix&cap=&keep=yes")
        )
        let draft = RebalanceDrafts.parse(route)
        #expect(draft.rows == [.init(sleeve: "stocks", pct: ""), .init(sleeve: "", pct: "7,5")])
        #expect(draft.capEnabled && draft.cap.isEmpty)
        #expect(draft.name == "My mix")
        let written = DestinationURL.Link(.rebalance(draft))
        // Unknown parameters are dropped from the canonical link (ADR-278).
        #expect(written.value("keep") == nil)
        #expect(RebalanceDrafts.parse(written) == draft)
    }
    @Test func switchingToDefaultPresetRemovesTheDraftParameters() throws {
        let route = try #require(
            DestinationURL.Link(raw: "/portfolio/rebalance?source=custom&target=stocks%3A30&name=Draft&cap=200&keep=x&keep=y"))
        #expect(RebalanceDrafts.parse(route) != .defaults)
        let written = DestinationURL.Link(.rebalance(.defaults))
        #expect(written.string == "/portfolio/rebalance")
        #expect(RebalanceDrafts.parse(written) == .defaults)
    }
    @Test func invalidSourcesUnknownSleevesAndBoundedStringsMatchTheWebCodec() {
        let values = [
            URLQueryItem(name: "source", value: "model:unknown"), .init(name: "target", value: "other:20"),
            .init(name: "target", value: "stocks:" + String(repeating: "1", count: 100)),
            .init(name: "name", value: String(repeating: "😀", count: 80)),
            .init(name: "cap", value: String(repeating: "1", count: 100)),
        ]
        let draft = RebalanceDrafts.parse(DestinationURL.Link(path: "/portfolio/rebalance", query: values))
        #expect(draft.source == "model:sixty_forty")
        #expect(draft.rows.count == 1 && draft.rows[0].pct.count == 32)
        #expect(draft.name.utf16.count == 80)
        #expect(draft.cap.count == 32)
        let tooLong = DestinationURL.Link(
            path: "/portfolio/rebalance",
            query: [.init(name: "source", value: "plan:" + String(repeating: "a", count: 129))])
        #expect(RebalanceDrafts.parse(tooLong).source == "model:sixty_forty")
    }
    @Test func onlyTheFirstEightTargetParametersAreConsidered() {
        let targets = (0..<10).map { URLQueryItem(name: "target", value: "stocks:\($0)") }
        let draft = RebalanceDrafts.parse(DestinationURL.Link(path: "/portfolio/rebalance", query: targets))
        #expect(draft.rows.count == 8 && draft.rows.last?.pct == "7")
    }
}

@Suite("Rebalance typed wire and form inputs")
struct RebalanceDataTests {
    @Test func positiveRatiosAggregateDuplicateSleevesWithoutClientNormalization() {
        let rows: [RebalanceDraftRow] = [
            .init(sleeve: "stocks", pct: "20"), .init(sleeve: "stocks", pct: "30"),
            .init(sleeve: "gold", pct: "7,5"), .init(sleeve: "bonds", pct: "invalid"),
            .init(sleeve: "crypto", pct: "-20"), .init(sleeve: "", pct: "90"),
        ]
        #expect(
            RebalanceForm.weights(rows, format: .eu) == [
                "stocks": Decimal(string: "0.5")!, "gold": Decimal(string: "0.075")!,
            ])
        #expect(RebalanceForm.cap("bad", available: 1000, format: .eu) == nil)
        #expect(RebalanceForm.cap("", available: 1000, format: .eu) == nil)
        #expect(RebalanceForm.cap("-10", available: 1000, format: .eu) == 0)
        #expect(RebalanceForm.cap("2.500", available: 1000, format: .eu) == 1000)
    }
    @Test func presetsAndCurrentMixRetainFractionalPercentages() {
        let allWeather = RebalanceForm.rows(RebalancePreset.allWeather.weights, format: .eu)
        #expect(allWeather.first { $0.sleeve == "gold" }?.pct == "7,5")
        #expect(RebalanceForm.currentMix([:], format: .us) == RebalanceDraft.defaults.rows)
        #expect(
            RebalanceForm.currentMix(["stocks": 250, "bonds": 750], format: .us).first { $0.sleeve == "stocks" }?.pct
                == "25")
    }
    @Test func resultAmountsDecodeDirectlyAsDecimalAndRowsIncludeUnlabelledSleeves() throws {
        let data = try JSONDecoder().decode(RebalanceResult.self, from: Data(rebalanceWireFixture.utf8))
        #expect(data.actualValues["stocks"] == Decimal(string: "123456789.123456789"))
        #expect(data.deployment["stocks"] == Decimal(string: "111.123456789012345"))
        #expect(data.sleeves == ["bonds", "other", "stocks"])
        #expect(data.cashAccounts.first?.balanceCurrency == "EUR")
        #expect(data.cashAccounts.first?.accountCurrency == "USD")
        // A cash partition without a stored rate is not deployable cash and is named (ADR-216).
        #expect(data.unconvertedCurrencies == ["CHF"])
    }
    @Test func cashWithoutAStoredRateIsFlaggedNotConverted() throws {
        let plain = try JSONDecoder().decode(RebalanceResult.self, from: Data(rebalanceWireFixture.utf8))
        #expect(plain.unconvertedCurrencies == ["CHF"])
        var raw = try JSONDecoder().decode(TaxValue.self, from: Data(rebalanceWireFixture.utf8))
        raw["unconvertedCurrencies"] = .array([.string("SEK")])
        let flagged = try JSONDecoder().decode(RebalanceResult.self, from: APIBody.encode(raw))
        #expect(flagged.unconvertedCurrencies == ["SEK"])
    }
    @Test func persistedNumericStringsAndUnknownMetadataSurviveAnUnrelatedSave() throws {
        let raw = Data(
            #"{"id":"legacy","name":"Legacy","targetWeights":{"stocks":"0.6","bonds":0.4},"cashCap":"12.5","future":{"revision":2}}"#
                .utf8)
        let plan = try JSONDecoder().decode(RebalancePlan.self, from: raw)
        #expect(plan.targetWeights["stocks"] == Decimal(string: "0.6"))
        #expect(plan.cashCap == Decimal(string: "12.5"))
        let encoded = try JSONDecoder().decode(TaxValue.self, from: APIBody.encode(plan))
        #expect(encoded["targetWeights"]?["stocks"] == .string("0.6"))
        #expect(encoded["future"]?["revision"] == .number(2))
    }
    @Test func APIRequestsUseGeneratedEndpointsExactCapsAndCompleteCASBaselines() async throws {
        let transport = RebalanceFixtureTransport()
        let client = APIClient(baseURL: { URL(string: "http://127.0.0.1:3002") }, transport: transport)
        let cap = Decimal(string: "501.123456789012345")!
        let result = try await client.rebalance(
            .init(currency: "EUR", targetWeights: ["stocks": Decimal(string: "0.2")!], availableCash: cap))
        #expect(result.deployment["stocks"] == Decimal(string: "111.123456789012345"))
        let cash = try await client.rebalanceCash(currency: "EUR", reserveFloor: Decimal(string: "77.001")!)
        #expect(cash.candidateCashCap == Decimal(string: "600.123456789012345"))
        let baseline: JSONValue = .object(["exists": .bool(false)])
        _ = try await client.saveRebalancePlans(
            [.init(id: "p", name: "Plan", targetWeights: ["stocks": Decimal(string: "0.123456789012345")!])],
            expected: baseline)
        let requests = await transport.requests
        #expect(
            requests.map(\.url.path) == [
                "/api/cross-workspace/rebalance", "/api/cross-workspace/commitment-aware-cash",
                "/api/settings/rebalance_plans",
            ])
        let body = try JSONDecoder().decode(TaxValue.self, from: #require(requests[0].body))
        #expect(body["availableCash"] == .number(cap))
        #expect(body["model"] == nil)
        let settingBody = try JSONDecoder().decode(TaxValue.self, from: #require(requests[2].body))
        #expect(settingBody["expected"] == .object(["exists": .bool(false)]))
        #expect(
            settingBody["value"]?.arrayValue?.first?["targetWeights"]?["stocks"]
                == .number(Decimal(string: "0.123456789012345")!))
    }
    @Test func incompleteResultIsAContractFailureRatherThanAnEmptyDeployment() async {
        let transport = RebalanceFixtureTransport(incomplete: true)
        let client = APIClient(baseURL: { URL(string: "http://127.0.0.1:3002") }, transport: transport)
        do {
            _ = try await client.rebalance(.init(currency: "EUR", model: .sixtyForty))
            Issue.record("Incomplete rebalance result must fail")
        } catch let error as APIError {
            guard case .contract = error else {
                Issue.record("Expected contract error")
                return
            }
        } catch { Issue.record("Expected APIError.contract") }
    }
}

@MainActor
@Suite("Rebalance model persistence and request state")
struct RebalanceModelTests {
    @Test func savedPlanDeepLinkSeedsOnceAndExplicitDraftWins() async throws {
        let service = try RebalanceFixtureService()
        let model = RebalanceModel(service: service)
        await model.load(route: DestinationURL.Link(raw: "/portfolio/rebalance?source=plan%3Afirst&keep=yes")!, settings: .defaults)
        #expect(model.draft.name == "First plan")
        #expect(model.draft.capEnabled && model.draft.cap == "250")
        // Unknown parameters are not kept: the screen holds typed state only (ADR-278).
        let explicit = DestinationURL.Link(raw: "/portfolio/rebalance?source=plan%3Afirst&target=gold%3A7%2C5&name=Draft&cap=")!
        await model.load(route: explicit, settings: .defaults)
        #expect(model.draft.name == "Draft" && model.draft.rows == [.init(sleeve: "gold", pct: "7,5")])
        #expect(model.draft.capEnabled && model.draft.cap.isEmpty)
        await model.load(
            route: DestinationURL.Link(raw: "/portfolio/rebalance?source=plan%3Amissing&target=stocks%3A20")!, settings: .defaults)
        #expect(model.draft.source == "custom" && model.draft.rows[0].pct == "20")
    }
    @Test func computationCallsCashProjectionBeforeServerDeploymentAndKeepsUncappedBalance() async throws {
        let service = try RebalanceFixtureService()
        let model = RebalanceModel(service: service)
        await model.load(
            route: DestinationURL.Link(raw: "/portfolio/rebalance?source=custom&target=stocks%3A20&target=bonds%3A30&cap=400")!,
            settings: .defaults)
        model.setReserveFloor("77,001")
        await model.compute()
        let request = try #require(await service.requests.last)
        #expect(request.availableCash == 400)
        #expect(request.targetWeights == ["stocks": Decimal(string: "0.2")!, "bonds": Decimal(string: "0.3")!])
        #expect(await service.events.suffix(2) == ["cash", "compute"])
        #expect(model.availableCash == 1000 && model.result?.availableCash == 400)
        #expect(model.projection?.reserveFloor == Decimal(string: "77.001"))
    }
    @Test func invalidFloorCannotReachEitherFinancialOperationAndEditingClearsTheError() async throws {
        let service = try RebalanceFixtureService()
        let model = RebalanceModel(service: service)
        await model.load(route: DestinationURL.Link(path: "/portfolio/rebalance"), settings: .defaults)
        let count = await service.requests.count
        model.setReserveFloor("-1")
        await model.compute()
        #expect(model.errorKey == "rebalance.commitment.invalidFloor")
        #expect(await service.requests.count == count)
        model.setReserveFloor("0")
        #expect(model.errorKey == nil)
        await model.compute()
        #expect(model.result != nil)
        #expect(await service.requests.last?.availableCash == 500)
        #expect(await service.requests.last?.model == .sixtyForty)
        #expect(await service.requests.last?.targetWeights == nil)
    }
    /// Astra report 1, finding 35: an unreadable cap blocks instead of computing uncapped.
    @Test func anUnreadableCapBlocksTheComputation() async throws {
        let service = try RebalanceFixtureService()
        let model = RebalanceModel(service: service)
        await model.load(
            route: DestinationURL.Link(raw: "/portfolio/rebalance?source=custom&target=stocks%3A20&cap=100.50")!,
            settings: .defaults)
        let count = await service.requests.count
        #expect(model.capIsInvalid)
        await model.compute()
        #expect(model.errorKey == RebalanceModel.capInvalidKey)
        #expect(await service.requests.count == count)
        model.updateDraft { $0.cap = "100,50" }
        #expect(!model.capIsInvalid)
    }
    /// Astra report 1, finding 36: a saved cap keeps its currency and is converted, not relabelled.
    @Test func aSavedCapKeepsItsCurrencyUnderAnotherReportingCurrency() async throws {
        let service = try RebalanceFixtureService()
        let route = DestinationURL.Link(raw: "/portfolio/rebalance?source=plan%3Afirst")!
        let legacy = RebalanceModel(service: service)
        await legacy.load(route: route, settings: .init(defaultCurrency: "JPY"))
        #expect(legacy.draft.cap == "250")
        let euro = RebalanceModel(service: service)
        await euro.load(route: route, settings: .defaults)
        await euro.savePlan()
        let saved = try #require(await service.writes.last?.plans.first)
        #expect(saved.cashCapCurrency == "EUR" && saved.storedValue["cashCapCurrency"] == .string("EUR"))
        let yen = RebalanceModel(service: service)
        await yen.load(route: route, settings: .init(defaultCurrency: "JPY"))
        #expect(yen.draft.capEnabled && yen.draft.cap == "25000")
        let dollar = RebalanceModel(service: service)
        await dollar.load(route: route, settings: .init(defaultCurrency: "USD"))
        #expect(dollar.draft.capEnabled && dollar.draft.cap.isEmpty)
    }
    /// Astra report 11 #7: a cap that cannot be converted for want of a rate is held: compute
    /// waits for a cap and saving keeps the stored cap and its currency.
    @Test func anUnconvertibleCapIsKeptNotDropped() async throws {
        let service = try RebalanceFixtureService()
        let route = DestinationURL.Link(raw: "/portfolio/rebalance?source=plan%3Afirst")!
        let euro = RebalanceModel(service: service)
        await euro.load(route: route, settings: .defaults)
        await euro.savePlan()
        let dollar = RebalanceModel(service: service)
        await dollar.load(route: route, settings: .init(defaultCurrency: "USD"))
        let held = try #require(dollar.heldCap)
        #expect(held.amount == 250 && held.currency == "EUR")
        let count = await service.requests.count
        await dollar.compute()
        #expect(dollar.errorKey == "rebalance.editor.capHeld")
        #expect(await service.requests.count == count)
        dollar.updateDraft { $0.name = "Renamed" }
        await dollar.savePlan()
        let saved = try #require(await service.writes.last?.plans.first)
        #expect(saved.cashCap == 250 && saved.cashCapCurrency == "EUR")
    }
    /// A20-1: a saved cap is the typed one, not today's cash, and not 0 while the cash is unknown.
    @Test(arguments: [true, false]) func savingAPlanKeepsTheTypedCap(cashIsKnown: Bool) async throws {
        let service = try RebalanceFixtureService()
        if !cashIsKnown { await service.failInputs() }
        let model = RebalanceModel(service: service)
        await model.load(route: DestinationURL.Link(raw: "/portfolio/rebalance?source=plan%3Afirst")!, settings: .defaults)
        #expect(model.availableCash == (cashIsKnown ? 1000 : 0))
        model.updateDraft { $0.cap = "5000" }
        await model.savePlan()
        #expect(await service.writes.last?.plans.first?.cashCap == 5000)
    }
    /// A20-3: an unsaved cap and reserve floor are converted with the reporting currency, and
    /// emptied without a rate.
    @Test func anUnsavedCapAndFloorFollowTheCurrency() async throws {
        let model = RebalanceModel(service: try RebalanceFixtureService())
        await model.load(
            route: DestinationURL.Link(raw: "/portfolio/rebalance?source=custom&target=stocks%3A20&cap=100")!,
            settings: .defaults)
        model.setReserveFloor("50")
        await model.load(draft: model.draft, settings: .init(defaultCurrency: "JPY"))
        #expect(model.draft.cap == "10000" && model.reserveFloor == "5000")
        await model.load(draft: model.draft, settings: .init(defaultCurrency: "USD"))
        #expect(model.draft.capEnabled && model.draft.cap.isEmpty && model.reserveFloor.isEmpty)
    }
    @Test func editedWeightsInvalidateInFlightResultsButRenamingDoesNot() async throws {
        let service = try RebalanceFixtureService()
        let model = RebalanceModel(service: service)
        await model.load(
            route: DestinationURL.Link(raw: "/portfolio/rebalance?source=custom&target=stocks%3A60&name=Original")!,
            settings: .defaults)
        await model.compute()
        model.updateDraft { $0.name = "Renamed" }
        #expect(model.result != nil)
        await service.pauseCompute()
        let pending = Task { await model.compute() }
        await service.waitForPause()
        model.updateRow(0, pct: "25")
        #expect(model.result == nil && model.projection == nil && !model.isComputing)
        await service.release()
        await pending.value
        #expect(model.result == nil)
    }
    /// Astra report 12 #9: a percentage without an asset class is not sent, so the total does not
    /// count it and no longer reads 100% for a target of 60% stocks.
    @Test func theTotalCountsOnlyTheClassesThatAreSent() async throws {
        let model = RebalanceModel(service: try RebalanceFixtureService())
        model.updateDraft {
            $0.source = "custom"
            $0.rows = [.init(sleeve: "stocks", pct: "60"), .init(sleeve: "bonds", pct: "40")]
        }
        #expect(model.weightTotal == 100)
        model.updateRow(1, sleeve: "")
        #expect(model.weightTotal == 60)
        #expect(RebalanceForm.weights(model.draft.rows, format: model.numberFormat).count == 1)
    }
    @Test func saveKeepsOriginalCASAndUnknownFieldsAndFailureRetainsTheDraft() async throws {
        let service = try RebalanceFixtureService()
        let model = RebalanceModel(service: service)
        let center = NativeNoticeCenter(automaticExpiry: false)
        model.attachNotices(center)
        await model.load(route: DestinationURL.Link(raw: "/portfolio/rebalance?source=plan%3Afirst")!, settings: .defaults)
        let baseline = await service.record.expected.json
        model.updateDraft { $0.name = "Updated" }
        await service.setFailure(true)
        await model.savePlan()
        #expect(model.errorKey == "rebalance.plan.saveFailed")
        #expect(center.entries.last?.notice.key == "rebalance.plan.saveFailed")
        #expect(center.entries.last?.notice.kind == .error)
        #expect(model.draft.name == "Updated" && model.plans.first?.name == "First plan")
        await service.setFailure(false)
        await model.savePlan()
        let writes = await service.writes
        #expect(writes.count == 2 && writes.allSatisfy { $0.expected == baseline })
        #expect(writes.last?.plans.first?.storedValue["future"] == .string("keep"))
        #expect(writes.last?.plans.last?.id == "other")
        #expect(model.noticeKey == "rebalance.plan.updated")
        #expect(center.entries.map(\.notice.key) == ["rebalance.plan.saveFailed", "rebalance.plan.updated"])
        model.invalidate()
        #expect(center.entries.last?.notice == model.notice)
        center.dismiss(try #require(center.entries.last?.id))
        #expect(model.notice == nil)
    }
    @Test func deletingRequiresConfirmationAndResetsOnlyOwnedURLState() async throws {
        let service = try RebalanceFixtureService()
        let model = RebalanceModel(service: service)
        await model.load(route: DestinationURL.Link(raw: "/portfolio/rebalance?source=plan%3Afirst&keep=yes")!, settings: .defaults)
        model.requestDelete()
        model.deletingPlan = nil
        #expect(await service.writes.isEmpty)
        model.requestDelete()
        await model.deletePlan()
        #expect(model.plans.map(\.id) == ["other"])
        #expect(model.draft.source == "model:sixty_forty")
        // Unknown parameters are not kept: the screen holds typed state only (ADR-278).
        #expect(model.noticeKey == "rebalance.plan.deleted")
    }
    @Test func stalePlanReadCannotReplaceAnAcknowledgedWrite() async throws {
        let service = try RebalanceFixtureService()
        let model = RebalanceModel(service: service)
        await model.load(route: DestinationURL.Link(raw: "/portfolio/rebalance?source=plan%3Afirst")!, settings: .defaults)
        await service.pausePlans()
        let read = Task { await model.load(draft: model.draft, settings: .defaults, force: true) }
        await service.waitForPause()
        model.updateDraft { $0.name = "New name" }
        await model.savePlan()
        await service.release()
        await read.value
        #expect(model.plans.first?.name == "New name")
        #expect(model.draft.name == "New name")
    }
    @Test func lateInputResponseCannotRestoreThePreviousCurrency() async throws {
        let service = try RebalanceFixtureService()
        await service.pauseInputs()
        let model = RebalanceModel(service: service)
        let old = Task { await model.load(route: DestinationURL.Link(path: "/portfolio/rebalance"), settings: .defaults) }
        await service.waitForPause()
        await model.load(route: DestinationURL.Link(path: "/portfolio/rebalance"), settings: .init(defaultCurrency: "USD"))
        #expect(model.inputs?.currency == "USD")
        await service.release()
        await old.value
        #expect(model.inputs?.currency == "USD")
        #expect(!model.isLoadingInputs)
    }
}

private let rebalanceWireFixture =
    #"{"currency":"EUR","targetWeights":{"stocks":0.6,"bonds":0.4},"actualValues":{"stocks":123456789.123456789,"other":20},"availableCash":1000,"cashAccounts":[{"id":1,"name":"Synthetic USD account","accountCurrency":"USD","balance":123.45,"balanceCurrency":"EUR","unconvertedCurrencies":[]}],"unconvertedCurrencies":["CHF"],"deployment":{"stocks":111.123456789012345}}"#
private let rebalanceCashWireFixture =
    #"{"currency":"EUR","today":"2026-10-13","horizonEnd":"2027-01-11","horizonDays":90,"currentCash":1000,"reserveFloor":77.001,"minimumProjectedBalance":700,"minimumDate":"2026-11-01","candidateCashCap":600.123456789012345,"occurrenceCount":5,"assumptions":{"plannedOnly":true,"excludesStatisticalForecast":true,"excludesFutureIncome":true,"excludesUnplannedExpenses":true,"currencyConversionAtRecentRates":true}}"#

private actor RebalanceFixtureTransport: APITransport {
    var requests: [APIRequest] = []
    let incomplete: Bool
    init(incomplete: Bool = false) { self.incomplete = incomplete }
    func send(_ request: APIRequest) async throws -> APIResponse {
        requests.append(request)
        let data: String
        if request.url.path.contains("commitment-aware-cash") {
            data = rebalanceCashWireFixture
        } else if request.url.path.contains("settings") {
            let body = try JSONDecoder().decode(TaxValue.self, from: request.body!)
            let value = body["value"]!
            let setting: TaxValue = .object([
                "key": .string("rebalance_plans"), "value": value,
                "expected": .object(["exists": .bool(true), "value": value]),
            ])
            data = String(decoding: try APIBody.encode(setting), as: UTF8.self)
        } else {
            data = incomplete ? "{}" : rebalanceWireFixture
        }
        return APIResponse(status: 200, body: Data("{\"ok\":true,\"data\":\(data)}".utf8))
    }
}
private actor RebalanceFixtureService: RebalanceService {
    struct Write: Sendable {
        let plans: [RebalancePlan]
        let expected: JSONValue
    }
    var record: OpenAPI.Setting
    var requests: [RebalanceRequest] = []
    var events: [String] = []
    var writes: [Write] = []
    private var fails = false
    private var pause: String?
    private var held: CheckedContinuation<Void, Never>?
    private var entered: CheckedContinuation<Void, Never>?
    init() throws {
        let value: JSONValue = .array([
            .object([
                "id": .string("first"), "name": .string("First plan"),
                "targetWeights": .object(["stocks": .double(0.6), "bonds": .double(0.4)]), "cashCap": .int(250),
                "future": .string("keep"),
            ]),
            .object([
                "id": .string("other"), "name": .string("Other plan"), "targetWeights": .object(["gold": .int(1)]),
            ]),
        ])
        record = .init(
            key: "rebalance_plans", value: value, expected: .wire(.object(["exists": .bool(true), "value": value])))
    }
    func setFailure(_ value: Bool) { fails = value }
    private var inputsFail = false
    func failInputs() { inputsFail = true }
    func pauseCompute() { pause = "compute" }
    func pauseInputs() { pause = "inputs" }
    func pausePlans() { pause = "plans" }
    func waitForPause() async { if held == nil { await withCheckedContinuation { entered = $0 } } }
    func release() {
        held?.resume()
        held = nil
    }
    private func waitIfPaused(_ kind: String) async {
        if pause == kind {
            pause = nil
            await withCheckedContinuation {
                held = $0
                entered?.resume()
                entered = nil
            }
        }
    }
    func rebalance(_ request: RebalanceRequest) async throws -> RebalanceResult {
        requests.append(request)
        let kind = request.availableCash == nil ? "inputs" : "compute"
        events.append(kind)
        await waitIfPaused(kind)
        if inputsFail { throw APIError.network("Synthetic inputs failure") }
        return .init(
            currency: request.currency,
            targetWeights: ["stocks": Decimal(string: "0.6")!, "bonds": Decimal(string: "0.4")!],
            actualValues: ["stocks": 250, "bonds": 750], availableCash: request.availableCash ?? 1000, cashAccounts: [],
            deployment: ["stocks": 200])
    }
    func rebalanceCash(currency: CurrencyCode, reserveFloor: Decimal) async throws -> RebalanceCashProjection {
        events.append("cash")
        let value = try JSONDecoder().decode(RebalanceCashProjection.self, from: Data(rebalanceCashWireFixture.utf8))
        return .init(
            currency: currency, today: value.today, horizonEnd: value.horizonEnd, horizonDays: 90, currentCash: 1000,
            reserveFloor: reserveFloor, minimumProjectedBalance: 700, minimumDate: value.minimumDate,
            candidateCashCap: 500, occurrenceCount: 5, assumptions: value.assumptions)
    }
    func rebalancePlans() async throws -> OpenAPI.Setting {
        events.append("plans")
        let value = record
        await waitIfPaused("plans")
        return value
    }
    func ratesToEur() async throws -> [CurrencyCode: Decimal] { ["EUR": 1, "JPY": Decimal(string: "0.01")!] }
    func saveRebalancePlans(_ plans: [RebalancePlan], expected: JSONValue) async throws -> OpenAPI.Setting {
        writes.append(.init(plans: plans, expected: expected))
        if fails { throw APIError.network("Synthetic settings conflict") }
        let value = try JSONDecoder().decode(JSONValue.self, from: APIBody.encode(plans))
        record = .init(
            key: "rebalance_plans", value: value, expected: .wire(.object(["exists": .bool(true), "value": value])))
        return record
    }
}
