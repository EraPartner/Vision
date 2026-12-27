---
title: "ADR-300: Returns that follow the money"
type: adr
status: accepted
date: 2026-12-26
tags: [adr, portfolio, performance, finance, swift]
description: "Accepted 2026-12-26. The Swift app shows the yearly return as the money-weighted return, the monthly return as a time-weighted return over the days of the month, and the return after inflation with every payment in today's money. Supersedes the formulas of ADR-008."
aliases: [adr-300, money-weighted return, time-weighted return]
related_code:
  [
    "apps/native/Sources/VisionBackend/Areas/PortfolioReturns.swift",
    "apps/native/Sources/VisionBackend/Areas/InfoFigures.swift",
    "apps/native/Sources/VisionBackend/Portfolio/SnapshotWalk.swift",
  ]
---

# ADR-300: Returns that follow the money

## Status

Accepted. Swift app only. Supersedes the return formulas of
[[docs/adr/008-performance-page-server-computed-response|ADR-008]]; its response stays.

## Date

2026-12-26

## Context

Three figures of the Performance page were wrong as soon as money was added or taken out.

- **Per year** took all money as invested on the first day: `(value / invested)^(1 / years) - 1`.
  Someone who puts in EUR 500 a month for 60 months and has EUR 36,000 saw 3.7 %. The money was
  invested for about half of that time.
- **After inflation** took today's value in the money of the first day and compared it with payments
  in the money of their own day.
- **Monthly return** compared value divided by money put in at the end of two months. That ratio
  moves with every payment. Someone who put in EUR 10,000 and has EUR 20,000 saw -25 % in a month in
  which only EUR 10,000 was added, and +50 % in a month in which only EUR 5,000 was taken out.

## Decision

A payment is the change of "money put in" on a day. Dividends, interest and rent that were paid out
count as money that came back, and fees and taxes as money put in. The daily snapshot stores their
sum in `net_income` (migration 0008, [[docs/adr/301-exact-prices-and-stored-choices|ADR-301]]).

1. **Per year** is the money-weighted return (internal rate of return): the one yearly rate at which
   every payment, from its own day on, grows to today's value. Without such a rate the page shows
   a dash.
2. **Monthly return** is time-weighted: the returns of the days are multiplied. Money that comes in
   works from its first day, money that goes out until its last. The amount or the day of a payment
   does not change the return. A year's total multiplies its months, as before.
3. **After inflation** turns every payment into today's money with the inflation since its own day,
   and compares the gain with the money put in.

The two methods answer different questions. The money-weighted return is what the user's own money
earned, including the timing of the payments. The time-weighted return is what the holdings did, so
months can be compared.

## Worked examples

| Case | Before | Now |
| --- | --- | --- |
| EUR 500 a month for 60 months, worth EUR 36,000 | 3.7 % a year | 7.2 % a year |
| EUR 10,000 doubles in a year and stands still for a year, then half is sold | no figure | 41 % a year |
| EUR 10,000 put in, worth EUR 20,000; EUR 10,000 added, prices flat | -25 % in the month | 0 % |
| The same, EUR 5,000 taken out, prices flat | +50 % in the month | 0 % |

`BugSweepOpenQuestionsTests` computes the cases of the last column.

## Consequences

- The figures of the Performance page and the report change for everyone who invests in steps.
- The snapshots are recomputed at the first start after the update, because `net_income` is new.
- The TypeScript backend is deprecated (ADR-272) and keeps the old formulas.

## Related

- [[docs/features/portfolio|Portfolio]]
- [[docs/adr/index|All ADRs]]
