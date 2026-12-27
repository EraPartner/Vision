import VisionNativeCore

/// Which part of the screens' data each table holds (ADR-296).
extension DataArea {
    static func holding(table: String) -> DataArea? { tables[table] }

    static let tables: [String: DataArea] = [
        "transactions": .ledger, "transaction_tags": .ledger, "tags": .ledger, "attachments": .ledger,
        "transfer_dismissals": .ledger,
        "transaction_splits": .splits, "split_payments": .splits,
        "accounts": .accounts, "account_statement_balances": .accounts, "account_statement_history": .accounts,
        "account_import_labels": .accounts,
        "categories": .categories,
        "recipients": .recipients, "recipient_bank_accounts": .recipients, "recipient_match_patterns": .recipients,
        "recipient_pattern_reviews": .recipients,
        "planned_transactions": .planned, "planned_transaction_executions": .planned,
        "planned_transaction_loan_schedule": .planned, "planned_transaction_tags": .planned,
        "investments": .portfolio, "portfolio_transactions": .portfolio, "portfolio_asset_adjustments": .portfolio,
        "portfolio_asset_adjustment_sources": .portfolio, "portfolio_asset_transfers": .portfolio,
        "portfolio_exposure_classifications": .portfolio, "portfolio_fund_holdings_documents": .portfolio,
        "investment_ticker_prefs": .portfolio,
        "asset_price_history": .priceHistory, "portfolio_performance_snapshots": .priceHistory,
        "portfolio_broker_snapshots": .priceHistory, "portfolio_snapshot_accounts": .priceHistory,
        "exchange_rates": .exchangeRates,
        "belgian_inflation_rates": .inflation,
        "import_batches": .imports, "import_staging_rows": .imports, "custom_parser_configs": .imports,
        "portfolio_import_batches": .imports, "portfolio_import_staging_rows": .imports,
        "saved_charts": .savedCharts, "saved_chart_categories": .savedCharts, "saved_chart_recipients": .savedCharts,
        "saved_chart_tags": .savedCharts,
        "saved_analyses": .analysis, "saved_analysis_definition_versions": .analysis, "saved_analysis_runs": .analysis,
        "analysis_monitors": .analysis, "analysis_monitor_observations": .analysis,
        "analysis_monitor_notifications": .analysis,
    ]

    /// The tables whose writes no other screen has to hear of. A new table belongs here or in
    /// `tables`; a test holds the two against the schema.
    static let unobservedTables: Set<String> = KeptAnswers.tables.union([
        // Derived from the tables above.
        "agg_split_outstanding", "mv_category_totals", "mv_monthly_summary",
        // Bookkeeping of writes that touch an observed table as well.
        "adr109_legacy_cleanup_marker", "category_merge_aliases", "category_root_aliases",
        "manual_transaction_dedup_claims", "portfolio_import_duplicate_repair_journal",
        "portfolio_import_income_recognition_journal", "portfolio_import_reconciliation_journal",
        "transaction_source_links", "transaction_source_records", "vision_sequences",
        // Shown by the one screen that writes them, or by a screen that polls them.
        "ai_conversations", "ai_investigation_jobs", "ai_investigation_steps", "ai_messages",
        "ai_research_documents", "ai_research_passages", "insight_dismissals", "instrument_provider_map",
        "provider_api_keys", "provider_health", "provider_quota", "research_dossier_links",
        "research_dossier_versions", "research_dossiers", "watchlist",
        // The settings model tells the shell itself (`nativeSettingsDidAcknowledge`).
        "user_settings",
        // The migration ledger.
        "vision_migrations",
    ])
}

/// Where the forecast and the insights digest keep their own results. Computing one writes here, and
/// no answer cached under `changeStamp` reads these tables, so such a write leaves the response
/// caches alone (ADR-302).
enum KeptAnswers {
    static let tables: Set<String> = [
        "cashflow_forecast_accuracy", "cashflow_forecast_mc", "cashflow_forecast_mc_rolling",
        "insight_cash_projections", "insight_digest_state",
    ]
}

/// The forecasts kept in the database for the next reader: the nightly one and those the digest
/// computed. One is right only as long as nothing it was computed from changes, so the connection
/// drops them after a write to any of these (ADR-297).
enum StoredForecasts {
    static let tables = ["cashflow_forecast_mc", "cashflow_forecast_mc_rolling"]
    static let inputs: Set<String> = [
        "transactions", "planned_transactions", "recipients", "categories", "exchange_rates",
    ]

    /// `WHERE TRUE` turns off SQLite's shortcut for clearing a whole table, which writes to the
    /// file even when the table is empty, as it is after most changes.
    static func drop(_ session: BackendSession) {
        for table in tables {
            DiagnosticLog.shared.attempt("drop the stored forecasts") { try session.write("DELETE FROM \(table) WHERE TRUE") }
        }
    }
}
