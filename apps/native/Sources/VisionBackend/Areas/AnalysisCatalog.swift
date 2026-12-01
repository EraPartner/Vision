import Foundation
import VisionNativeCore

/// `getAnalysisCatalog` of `services/analysisCatalog.ts`: the approved datasets,
/// their fields, measures and joins, plus the financial service datasets of
/// `services/analysisFinancialDatasets.ts` (`FINANCIAL_ANALYSIS_DATASETS`).
///
/// The answer is static: no route input and no database read. The execute, drill
/// and pivot routes of P23 are not ported yet, so they keep going to Bun.
enum AnalysisCatalogArea {
    /// One base-dataset entry: `[label, value type, SQL expression, currency marker?]`.
    typealias Entry = (label: String, type: String, sql: String, currency: Bool)

    struct CatalogDataset {
        let relation: String
        let label: String
        let primaryKey: String
        var fields: [(id: String, entry: Entry)]
        let measures: [(id: String, entry: Entry)]
        let joins: [String]
    }

    /// `DATASETS` of `analysisCatalog.ts`, in declaration order (the field and measure
    /// order is the catalog's answer order).
    static let datasets: [(id: String, dataset: CatalogDataset)] = {
        let transactions = CatalogDataset(
            relation: "vision_analysis.transactions_v2",
            label: "Transactions",
            primaryKey: "transaction_id",
            fields: [
                ("transaction_id", ("Transaction ID", "integer", "transaction_id", false)),
                ("transaction_date", ("Date", "date", "transaction_date", false)),
                ("month", ("Month", "date", "date_trunc('month', transaction_date)", false)),
                ("amount", ("Amount", "decimal", "amount", false)),
                ("currency", ("Currency", "currency", "currency", false)),
                ("account_id", ("Account ID", "integer", "account_id", false)),
                ("account_name", ("Account", "string", "account_name", false)),
                ("recipient_name", ("Recipient", "string", "recipient_name", false)),
                ("category_general", ("Category", "string", "category_general", false)),
                ("category_detail", ("Category detail", "string", "category_detail", false)),
                ("category_path", ("Category path", "string", "category_path", false)),
                ("category_path_segments", ("Category path segments", "string[]", "category_path_segments", false)),
                ("category_path_ids", ("Category path IDs", "integer[]", "category_path_ids", false)),
                ("memo", ("Memo", "string", "memo", false)),
                ("comment", ("Comment", "string", "comment", false)),
                ("is_transfer", ("Transfer", "boolean", "is_transfer", false)),
                ("is_active", ("Active", "boolean", "is_active", false)),
                ("account.display_name", ("Account display name", "string", "analysis_account.display_name", false)),
                ("account.institution", ("Account institution", "string", "analysis_account.institution", false)),
            ],
            measures: [
                ("count", ("Transaction count", "integer", "count(*)", false)),
                ("sum_amount", ("Net amount", "decimal", "dec_sum(amount)", true)),
            ],
            joins: ["transactions.account"]
        )
        let accounts = CatalogDataset(
            relation: "vision_analysis.accounts_v1",
            label: "Accounts",
            primaryKey: "account_id",
            fields: [
                ("account_id", ("Account ID", "integer", "account_id", false)),
                ("account_name", ("Account", "string", "account_name", false)),
                ("display_name", ("Display name", "string", "display_name", false)),
                ("institution", ("Institution", "string", "institution", false)),
                ("currency", ("Currency", "currency", "currency", false)),
                ("account_type", ("Account type", "string", "account_type", false)),
                ("owner", ("Owner", "string", "owner", false)),
                ("is_active", ("Active", "boolean", "is_active", false)),
            ],
            measures: [("count", ("Account count", "integer", "count(*)", false))],
            joins: []
        )
        let holdings = CatalogDataset(
            relation: "vision_analysis.holding_events_v1",
            label: "Holding events",
            primaryKey: "event_id",
            fields: [
                ("event_id", ("Event ID", "integer", "event_id", false)),
                ("event_date", ("Date", "date", "event_date", false)),
                ("month", ("Month", "date", "date_trunc('month', event_date)", false)),
                ("investment_id", ("Investment ID", "integer", "investment_id", false)),
                ("investment_name", ("Investment", "string", "investment_name", false)),
                ("symbol", ("Symbol", "string", "symbol", false)),
                ("asset_class", ("Asset class", "string", "asset_class", false)),
                ("account_id", ("Account ID", "integer", "account_id", false)),
                ("account_name", ("Account", "string", "account_name", false)),
                ("event_type", ("Event type", "string", "event_type", false)),
                ("amount", ("Amount", "decimal", "amount", false)),
                ("units", ("Units", "decimal", "units", false)),
                ("currency", ("Currency", "currency", "currency", false)),
                ("account.display_name", ("Account display name", "string", "analysis_account.display_name", false)),
                ("account.institution", ("Account institution", "string", "analysis_account.institution", false)),
            ],
            measures: [
                ("count", ("Event count", "integer", "count(*)", false)),
                ("sum_amount", ("Raw event amount total", "decimal", "dec_sum(amount)", true)),
                ("sum_units", ("Raw event units total", "decimal", "dec_sum(units)", false)),
            ],
            joins: ["holdings.account"]
        )
        let cashFlows = CatalogDataset(
            relation: "vision_analysis.cash_flows_v2",
            label: "Cash flows",
            primaryKey: "cash_flow_id",
            fields: [
                ("cash_flow_id", ("Cash-flow ID", "integer", "cash_flow_id", false)),
                ("cash_flow_date", ("Date", "date", "cash_flow_date", false)),
                ("month", ("Month", "date", "date_trunc('month', cash_flow_date)", false)),
                ("account_id", ("Account ID", "integer", "account_id", false)),
                ("account_name", ("Account", "string", "account_name", false)),
                ("currency", ("Currency", "currency", "currency", false)),
                ("signed_amount", ("Signed amount", "decimal", "signed_amount", false)),
                ("spending_amount", ("Spending", "decimal", "spending_amount", false)),
                ("positive_flow_amount", ("Income and refunds", "decimal", "positive_flow_amount", false)),
                ("flow_type", ("Flow type", "string", "flow_type", false)),
                ("is_transfer", ("Transfer", "boolean", "is_transfer", false)),
                ("recipient_name", ("Recipient", "string", "recipient_name", false)),
                ("category_general", ("Category", "string", "category_general", false)),
                ("category_detail", ("Category detail", "string", "category_detail", false)),
                ("category_path", ("Category path", "string", "category_path", false)),
                ("category_path_segments", ("Category path segments", "string[]", "category_path_segments", false)),
                ("category_path_ids", ("Category path IDs", "integer[]", "category_path_ids", false)),
                ("is_active", ("Active", "boolean", "is_active", false)),
                ("account.display_name", ("Account display name", "string", "analysis_account.display_name", false)),
                ("account.institution", ("Account institution", "string", "analysis_account.institution", false)),
            ],
            measures: [
                ("count", ("Cash-flow count", "integer", "count(*)", false)),
                ("sum_spending", ("Spending", "decimal", "dec_sum(spending_amount)", true)),
                ("sum_positive_flow", ("Income and refunds", "decimal", "dec_sum(positive_flow_amount)", true)),
                ("sum_amount", ("Net cash flow", "decimal", "dec_sum(signed_amount)", true)),
            ],
            joins: ["cash-flows.account"]
        )
        var byId: [(String, CatalogDataset)] = [
            ("transactions", transactions), ("accounts", accounts),
            ("holdings", holdings), ("cash-flows", cashFlows),
        ]
        for index in byId.indices {
            var fields = byId[index].dataset.fields
            if let dateField = fields.first(where: { $0.id.hasSuffix("_date") })?.id {
                for bucket in ["day", "week", "quarter", "year"] {
                    let label = bucket.prefix(1).uppercased() + bucket.dropFirst()
                    fields.append(
                        (bucket, (String(label), "date", "date_trunc('\(bucket)', \(dateField))", false))
                    )
                }
            }
            byId[index].dataset.fields = fields
        }
        return byId
    }()

    // MARK: - The financial service datasets

    /// One field of a financial service dataset, with the column metadata
    /// `financialColumnMetadata` of `analysisFinancialDatasets.ts` gives it: the unit,
    /// whether it is a `stock` column (`temporalKind`/`aggregation: last`), and whether
    /// its `sum` measure exists (`nonAdditive`).
    struct FinancialField {
        let name: String
        let type: String
        let unit: FinancialUnit?
        let stock: Bool
        let additive: Bool

        init(_ name: String, _ type: String, _ unit: FinancialUnit? = nil, stock: Bool = false, additive: Bool = true) {
            self.name = name
            self.type = type
            self.unit = unit
            self.stock = stock
            self.additive = additive
        }
    }

    /// The `AnalysisUnit` of a financial column, by the rule that gives it.
    enum FinancialUnit {
        /// `total_units`: quantity of the row's investment.
        case quantity
        /// `return_pct`: a percentage of 100.
        case percent
        /// `rate_to_eur`: a percentage as a ratio.
        case ratio
        /// A money amount in the plan's `currency` parameter.
        case moneyParameter
        /// `benchmark-history`'s money amount, in the row's own currency column.
        case moneyColumn

        var json: JSONValue {
            switch self {
            case .quantity:
                return .object(["kind": .string("quantity"), "instrumentColumn": .string("investment_id")])
            case .percent:
                return .object(["kind": .string("percentage"), "percentageBasis": .string("percent")])
            case .ratio:
                return .object(["kind": .string("percentage"), "percentageBasis": .string("ratio")])
            case .moneyParameter:
                return .object(["kind": .string("money"), "currencyParameterId": .string("currency")])
            case .moneyColumn:
                return .object(["kind": .string("money"), "currencyColumn": .string("currency")])
            }
        }
    }

    /// One financial field or measure, with its metadata keys when it has them.
    private static func financialField(_ field: FinancialField, name: String? = nil, label: String? = nil) -> JSONValue {
        var json: [String: JSONValue] = [
            "id": .string(name ?? field.name),
            "label": .string(label ?? field.name.replacingOccurrences(of: "_", with: " ")),
            "type": .string(field.type),
        ]
        guard let unit = field.unit else { return .object(json) }
        json["unit"] = unit.json
        if field.stock {
            json["temporalKind"] = .string("stock")
            json["aggregation"] = .string("last")
        }
        return .object(json)
    }

    /// `FINANCIAL_ANALYSIS_DATASETS`: the six service datasets with a `count` measure
    /// and an avg/min/max(/sum) measure per decimal field, in declaration order.
    /// `isFinancialAnalysisDataset`: the six service dataset ids.
    static let financialDatasetIds: Set<String> = [
        "positions", "cost-basis", "portfolio-history", "broker-history", "fx-history", "benchmark-history",
    ]

    /// One service dataset's fields and measures with the column metadata the
    /// compiler and the definition contract read (`financialColumnMetadata`).
    struct FinancialColumn {
        let id: String
        let label: String
        let type: String
        let unit: JSONValue?
        /// The metadata keys beside `unit`: `temporalKind`, `aggregation`, `requiredTimeGroups`.
        var metadata: [(String, JSONValue)] {
            var entries: [(String, JSONValue)] = []
            if stock {
                entries.append(("temporalKind", .string("stock")))
                entries.append(("aggregation", .string("last")))
            }
            if requiresAccountKey, stock {
                entries.append(("requiredTimeGroups", .array([.string("account_key")])))
            }
            return entries
        }
        let stock: Bool
        let requiresAccountKey: Bool
    }

    /// `FINANCIAL_ANALYSIS_DATASETS`' field tables, as columns the compiler reads.
    static func financialColumns(_ fields: [FinancialField], requiresAccountKey: Bool) -> [FinancialColumn] {
        fields.map { field in
            FinancialColumn(
                id: field.name, label: field.name.replacingOccurrences(of: "_", with: " "),
                type: field.type, unit: field.unit?.json, stock: field.stock,
                requiresAccountKey: requiresAccountKey)
        }
    }

    /// `FINANCIAL_ANALYSIS_DATASETS` as the compiler and the catalog answer it: the
    /// fields, and the `count` plus avg/min/max(/sum) measures, per dataset id.
    static let financialDatasetColumns: [String: (fields: [FinancialColumn], measures: [FinancialColumn])] = {
        let positionFields = [
            FinancialField("investment_id", "integer"),
            FinancialField("investment_name", "string"),
            FinancialField("symbol", "string"),
            FinancialField("asset_class", "string"),
            FinancialField("currency", "currency"),
            FinancialField("original_currency", "currency"),
            FinancialField("total_units", "decimal", .quantity),
            FinancialField("current_value", "decimal", .moneyParameter),
            FinancialField("total_invested", "decimal", .moneyParameter),
            FinancialField("avg_cost_basis", "decimal", .moneyParameter, additive: false),
            FinancialField("realized_gain", "decimal", .moneyParameter),
            FinancialField("unrealized_gain", "decimal", .moneyParameter),
            FinancialField("gain_loss", "decimal", .moneyParameter),
            FinancialField("return_pct", "decimal", .percent, stock: true, additive: false),
            FinancialField("coverage", "string"),
        ]
        let historyFields = [
            FinancialField("date", "date"),
            FinancialField("currency", "currency"),
            FinancialField("value", "decimal", .moneyParameter, stock: true),
            FinancialField("invested", "decimal", .moneyParameter, stock: true),
            FinancialField("gain_loss", "decimal", .moneyParameter, stock: true),
            FinancialField("return_pct", "decimal", .percent, stock: true, additive: false),
        ]
        let brokerHistoryFields = historyFields + [
            FinancialField("account_key", "string"),
            FinancialField("account_id", "integer"),
            FinancialField("account_name", "string"),
        ]
        let fxHistoryFields = [
            FinancialField("date", "date"),
            FinancialField("currency", "currency"),
            FinancialField("rate_to_eur", "decimal", .ratio, stock: true, additive: false),
        ]
        let benchmarkHistoryFields = [
            FinancialField("date", "date"),
            FinancialField("symbol", "string"),
            FinancialField("currency", "currency"),
            FinancialField("close", "decimal", .moneyColumn, stock: true, additive: false),
            FinancialField("return_pct", "decimal", .percent, stock: true, additive: false),
        ]
        func measures(_ fields: [FinancialField], requiresAccountKey: Bool) -> [FinancialColumn] {
            var columns = financialColumns(
                [FinancialField("count", "integer")], requiresAccountKey: requiresAccountKey)
            for field in fields where field.unit != nil {
                let ops = ["avg", "min", "max"] + (field.additive ? ["sum"] : [])
                for op in ops {
                    columns.append(
                        FinancialColumn(
                            id: "\(op)_\(field.name)", label: "\(op) \(field.name.replacingOccurrences(of: "_", with: " "))",
                            type: field.type, unit: field.unit?.json, stock: field.stock,
                            requiresAccountKey: requiresAccountKey))
                }
            }
            return columns
        }
        var columns: [String: (fields: [FinancialColumn], measures: [FinancialColumn])] = [:]
        for (id, fields, requiresAccountKey) in [
            ("positions", positionFields, false), ("cost-basis", positionFields, false),
            ("portfolio-history", historyFields, false), ("broker-history", brokerHistoryFields, true),
            ("fx-history", fxHistoryFields, false), ("benchmark-history", benchmarkHistoryFields, false),
        ] {
            columns[id] = (
                financialColumns(fields, requiresAccountKey: requiresAccountKey),
                measures(fields, requiresAccountKey: requiresAccountKey))
        }
        return columns
    }()

    private static let financialDatasets: [JSONValue] = {
        let positionFields = [
            FinancialField("investment_id", "integer"),
            FinancialField("investment_name", "string"),
            FinancialField("symbol", "string"),
            FinancialField("asset_class", "string"),
            FinancialField("currency", "currency"),
            FinancialField("original_currency", "currency"),
            FinancialField("total_units", "decimal", .quantity),
            FinancialField("current_value", "decimal", .moneyParameter),
            FinancialField("total_invested", "decimal", .moneyParameter),
            FinancialField("avg_cost_basis", "decimal", .moneyParameter, additive: false),
            FinancialField("realized_gain", "decimal", .moneyParameter),
            FinancialField("unrealized_gain", "decimal", .moneyParameter),
            FinancialField("gain_loss", "decimal", .moneyParameter),
            FinancialField("return_pct", "decimal", .percent, stock: true, additive: false),
            FinancialField("coverage", "string"),
        ]
        let historyFields = [
            FinancialField("date", "date"),
            FinancialField("currency", "currency"),
            FinancialField("value", "decimal", .moneyParameter, stock: true),
            FinancialField("invested", "decimal", .moneyParameter, stock: true),
            FinancialField("gain_loss", "decimal", .moneyParameter, stock: true),
            FinancialField("return_pct", "decimal", .percent, stock: true, additive: false),
        ]
        let brokerHistoryFields = historyFields + [
            FinancialField("account_key", "string"),
            FinancialField("account_id", "integer"),
            FinancialField("account_name", "string"),
        ]
        let fxHistoryFields = [
            FinancialField("date", "date"),
            FinancialField("currency", "currency"),
            FinancialField("rate_to_eur", "decimal", .ratio, stock: true, additive: false),
        ]
        let benchmarkHistoryFields = [
            FinancialField("date", "date"),
            FinancialField("symbol", "string"),
            FinancialField("currency", "currency"),
            FinancialField("close", "decimal", .moneyColumn, stock: true, additive: false),
            FinancialField("return_pct", "decimal", .percent, stock: true, additive: false),
        ]
        let definitions: [(String, String, [FinancialField], Bool)] = [
            ("positions", "Current positions", positionFields, false),
            ("cost-basis", "Current cost basis", positionFields, false),
            ("portfolio-history", "Portfolio valuation history", historyFields, false),
            ("broker-history", "Broker valuation history", brokerHistoryFields, true),
            ("fx-history", "Stored dated exchange rates", fxHistoryFields, false),
            ("benchmark-history", "Benchmark price history", benchmarkHistoryFields, false),
        ]
        return definitions.map { name, label, fields, requiresAccountKey in
            // The broker's stock columns additionally group by account_key.
            func field(_ field: FinancialField) -> JSONValue {
                let built = financialField(field)
                guard case .object(var keys) = built else { return built }
                if requiresAccountKey && field.stock {
                    keys["requiredTimeGroups"] = .array([.string("account_key")])
                }
                return .object(keys)
            }
            let measures = fields.flatMap { entry -> [JSONValue] in
                guard entry.unit != nil else { return [] }
                let ops = ["avg", "min", "max"] + (entry.additive ? ["sum"] : [])
                return ops.map { op in
                    field(
                        FinancialField(
                            "\(op)_\(entry.name)", entry.type, entry.unit,
                            stock: entry.stock, additive: entry.additive))
                }
            }
            return JSONValue.object([
                "id": .string(name),
                "label": .string(label),
                "relation": .string("service:\(name)@1"),
                "fields": .array(fields.map(field)),
                "measures": .array(
                    [financialField(FinancialField("count", "integer"), label: "Row count")] + measures),
                "joins": .array([]),
            ])
        }
    }()

    // MARK: - The route

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetAnalysisCatalog.self) { _ in
            HandlerResult(data: catalog)
        }
    }

    /// `GET /api/analysis/catalog`: the approved analysis datasets and the financial
    /// service datasets, in `getAnalysisCatalog`'s order.
    static var catalog: JSONValue {
        let base = datasets.map { id, dataset in
            JSONValue.object([
                "id": .string(id),
                "label": .string(dataset.label),
                "relation": .string(dataset.relation),
                "fields": .array(
                    dataset.fields.map { field, entry in
                        .object(["id": .string(field), "label": .string(entry.label), "type": .string(entry.type)])
                    }),
                "measures": .array(
                    dataset.measures.map { measure, entry in
                        .object([
                            "id": .string(measure), "label": .string(entry.label),
                            "type": .string(entry.type),
                        ])
                    }),
                "joins": .array(
                    dataset.joins.map { join in
                        .object([
                            "id": .string(join),
                            "datasetId": .string("accounts"),
                            "cardinality": .string("many-to-one"),
                            "duplicationSafe": .bool(true),
                        ])
                    }),
            ])
        }
        return .object(["version": .int(1), "datasets": .array(base + financialDatasets)])
    }
}
