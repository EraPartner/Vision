import Foundation

/// `repositories/accountBalanceSql.ts` and `bankChronologySql.ts`: the anchor + delta balance of
/// an account, partitioned by transaction currency, as SQL text. `asOfDate` is the SQL of the
/// cut-off day (a bound `YYYY-MM-DD` parameter or `today()`).
enum AccountBalanceSQL {
    /// `bankChronologySql`: the bank's own sequence, else the row id after every sequence.
    static func chronology(_ alias: String) -> String {
        "dec_key(coalesce(\(alias).bank_sequence, dec_add('1000000000000000000000000000000', \(alias).id)))"
    }

    /// `newestFirst`: date, then bank chronology, then id, all descending.
    static func newestFirst(_ alias: String) -> String {
        "\(alias).date DESC, \(chronology(alias)) DESC, \(alias).id DESC"
    }

    /// `afterAnchor`: the row comes after the anchor in (date, chronology, id) order, or there
    /// is no anchor.
    static func afterAnchor(_ row: String, _ anchor: String) -> String {
        """
        (\(anchor).id IS NULL OR (\(row).date >= \(anchor).date
              AND (\(row).date, \(chronology(row)), \(row).id) > (\(anchor).date, \(chronology(anchor)), \(anchor).id)))
        """
    }

    /// `balanceProvenanceLateral`: per account, the latest stamped row up to `asOfDate`
    /// (`anchor_date`) and how many active rows follow it (`post_anchor_count`, as text).
    static func provenanceJoin(asOfDate: String) -> String {
        """
        LEFT JOIN (
          SELECT lb_anchor.lb_account_id,
                 to_char(lb_anc.date, 'YYYY-MM-DD') AS anchor_date,
                 CAST((
                   SELECT COUNT(*)
                   FROM transactions t2
                   WHERE t2.account_id = lb_anchor.lb_account_id AND t2.is_active = 1
                     AND t2.date <= \(asOfDate)
                     AND \(afterAnchor("t2", "lb_anc"))
                 ) AS TEXT) AS post_anchor_count
          FROM (
            SELECT lb_acc.id AS lb_account_id,
                   (SELECT t.id
                      FROM transactions t
                     WHERE t.account_id = lb_acc.id AND t.is_active = 1
                       AND t.date <= \(asOfDate)
                       AND t.balance IS NOT NULL
                     ORDER BY \(newestFirst("t"))
                     LIMIT 1) AS anchor_id
            FROM accounts lb_acc
          ) lb_anchor
          LEFT JOIN transactions lb_anc ON lb_anc.id = lb_anchor.anchor_id
        ) lb ON lb.lb_account_id = a.id
        """
    }

    /// `partitionBalancesSelect`: one row per (account, currency) with the partition's latest
    /// stamp plus the active amounts after it. `account` limits it to one account's SQL.
    static func partitionBalancesSelect(asOfDate: String, account: String? = nil) -> String {
        let accountFilter = account.map { "t.account_id = \($0)" } ?? "t.account_id IS NOT NULL"
        return """
            SELECT ccy.account_id, ccy.currency,
                   dec_add(COALESCE(anch.balance, '0'), (
                     SELECT COALESCE(dec_sum(t2.amount), '0')
                     FROM transactions t2
                     WHERE t2.account_id = ccy.account_id AND t2.is_active = 1
                       AND t2.date <= \(asOfDate)
                       AND t2.currency = ccy.currency
                       AND \(afterAnchor("t2", "anch"))
                   )) AS balance
            FROM (
              SELECT g.account_id, g.currency,
                     (SELECT t.id
                        FROM transactions t
                       WHERE t.account_id = g.account_id AND t.is_active = 1
                         AND t.date <= \(asOfDate)
                         AND t.balance IS NOT NULL
                         AND t.currency = g.currency
                       ORDER BY \(newestFirst("t"))
                       LIMIT 1) AS anchor_id
              FROM (
                SELECT t.account_id, COALESCE(t.currency, 'EUR') AS currency
                FROM transactions t
                WHERE \(accountFilter)
                  AND t.is_active = 1
                  AND t.date <= \(asOfDate)
                GROUP BY t.account_id, COALESCE(t.currency, 'EUR')
              ) g
            ) ccy
            LEFT JOIN transactions anch ON anch.id = ccy.anchor_id
            """
    }

    /// `computedBalanceByCurrencyLateral`: one row per (account, currency partition), each with
    /// its own anchored running balance. Callers re-fold the partitions per account and convert
    /// each one at its own rate (`getBankBalances`).
    static func balancePartitionsJoin(asOfDate: String, alias: String = "bal") -> String {
        """
        JOIN (
          SELECT bal_part.account_id AS \(alias)_account_id, bal_part.currency, bal_part.balance
          FROM (\(partitionBalancesSelect(asOfDate: asOfDate))) bal_part
        ) \(alias) ON \(alias).\(alias)_account_id = a.id
        """
    }

    /// `computedBalanceSeriesCtes`: the daily balance series of the last 12 months, one row per
    /// (account, currency, day). The opening synthetic row carries everything before the grid as
    /// one stamp; the window pass numbers each row's stamp group, `bs_carry` holds the latest
    /// stamp's adjustment, `bs_day_end` keeps each day's end balance, and `bs_spans`/`bs_fill`
    /// forward-fill the quiet days. A day before the account's first active row yields no point.
    static func balanceSeriesCtes(byCurrency: Bool, accountList: String = "account_list", days: String = "days") -> String {
        let currencyExpr = byCurrency ? "COALESCE(t.currency, 'EUR')" : "''"
        let samePartition = { (p: String) in byCurrency ? "AND t.currency = \(p).currency" : "" }
        let partitionBy = byCurrency ? "account_id, currency" : "account_id"
        let firstDay = "(SELECT first_day FROM bs_span)"
        let openingRowCurrency = byCurrency ? "p.currency" : """
            (
              SELECT COALESCE(t.currency, 'EUR')
              FROM transactions t
              WHERE t.account_id = p.account_id AND t.is_active = 1
                AND t.date < \(firstDay)
              ORDER BY \(newestFirst("t"))
              LIMIT 1
            )
            """
        return """
        bs_span AS (
          SELECT MIN(day) AS first_day, MAX(day) AS last_day FROM \(days)
        ),
        bs_opening AS (
          SELECT p.account_id,
                 p.currency,
                 \(openingRowCurrency) AS row_currency,
                 add_days(\(firstDay), -1) AS date,
                 -1 AS id,
                 dec_key('-1') AS chronology,
                 dec_add(COALESCE(anch.balance, '0'), (
                   SELECT COALESCE(dec_sum(t.amount), '0')
                   FROM transactions t
                   WHERE t.account_id = p.account_id AND t.is_active = 1
                     AND t.date < \(firstDay)
                     \(samePartition("p"))
                     AND \(afterAnchor("t", "anch"))
                 )) AS balance,
                 '0' AS amount
          FROM (
            SELECT p0.account_id, p0.currency,
                   (SELECT t.id
                      FROM transactions t
                     WHERE t.account_id = p0.account_id AND t.is_active = 1
                       AND t.balance IS NOT NULL
                       AND t.date < \(firstDay)
                       \(samePartition("p0"))
                     ORDER BY \(newestFirst("t"))
                     LIMIT 1) AS anchor_id
            FROM (
              SELECT DISTINCT t.account_id, \(currencyExpr) AS currency
              FROM transactions t
              JOIN \(accountList) bs_al ON bs_al.account_id = t.account_id
              WHERE t.is_active = 1 AND t.date < \(firstDay)
            ) p0
          ) p
          LEFT JOIN transactions anch ON anch.id = p.anchor_id
        ),
        bs_src AS (
          SELECT account_id, currency, row_currency, date, id, chronology, balance, amount
          FROM bs_opening
          UNION ALL
          SELECT t.account_id,
                 \(currencyExpr),
                 COALESCE(t.currency, 'EUR'),
                 t.date, t.id, \(chronology("t")), t.balance, t.amount
          FROM transactions t
          JOIN \(accountList) bs_al ON bs_al.account_id = t.account_id
          WHERE t.is_active = 1
            AND t.date >= \(firstDay)
            AND t.date <= (SELECT last_day FROM bs_span)
        ),
        bs_rows AS (
          SELECT account_id,
                 currency,
                 row_currency,
                 date,
                 id,
                 chronology,
                 balance,
                 greatest(date, \(firstDay)) AS day,
                 LEAD(greatest(date, \(firstDay))) OVER bs_w AS next_day,
                 dec_sum(amount) OVER bs_w AS cum,
                 COUNT(balance) OVER bs_w AS stamp_group
          FROM bs_src
          WINDOW bs_w AS (PARTITION BY \(partitionBy) ORDER BY date, chronology, id)
        ),
        bs_carry AS (
          SELECT account_id, currency, row_currency, day, next_day, cum,
                 dec_sum(CASE WHEN balance IS NOT NULL THEN dec_sub(balance, cum) END)
                   OVER (PARTITION BY \(partitionBy), stamp_group) AS adj
          FROM bs_rows
        ),
        bs_day_end AS (
          SELECT account_id, currency, row_currency, day,
                 dec_add(cum, COALESCE(adj, '0')) AS balance
          FROM bs_carry
          WHERE next_day IS NOT day
        ),
        bs_spans AS (
          SELECT account_id, currency, balance, row_currency,
                 day AS from_day,
                 COALESCE(
                   add_days(LEAD(day) OVER (PARTITION BY \(partitionBy) ORDER BY day), -1),
                   (SELECT last_day FROM bs_span)
                 ) AS thru_day
          FROM bs_day_end
        ),
        bs_fill AS (
          SELECT account_id, currency, from_day AS day, balance, row_currency, thru_day
          FROM bs_spans
          WHERE from_day <= thru_day
          UNION ALL
          SELECT account_id, currency, add_days(day, 1), balance, row_currency, thru_day
          FROM bs_fill
          WHERE day < thru_day
        ),
        balance_series AS (
          SELECT account_id, currency, day, balance, row_currency
          FROM bs_fill
        )
        """
    }

    /// `computedBalanceByCurrencyAggLateral` with `balancePartsColumn`: per account a JSON array
    /// of `{ balance, currency }` partitions (balance as decimal text), or NULL without rows.
    static func balancePartsJoin(asOfDate: String) -> String {
        """
        LEFT JOIN (
          SELECT bp_acc.id AS bp_account_id,
                 (SELECT CASE WHEN COUNT(*) = 0 THEN NULL
                              ELSE json_group_array(json_object('balance', bp_part.balance, 'currency', bp_part.currency))
                         END
                    FROM (\(partitionBalancesSelect(asOfDate: asOfDate, account: "bp_acc.id"))
                          ORDER BY ccy.currency) bp_part) AS balance_parts
          FROM accounts bp_acc
        ) bp ON bp.bp_account_id = a.id
        """
    }
}
