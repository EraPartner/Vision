---
title: "ADR-292: Areas answer the screens' own values"
type: adr
status: accepted
date: 2026-12-24
tags: [adr, swift, backend, performance]
description: A Swift backend area answers the type the screen holds; its JSON form is built only when something reads it.
related_code: ["apps/native/Sources/VisionBackend/HTTP/Answer.swift", "apps/native/Sources/VisionBackend/HTTP/WireEncoder.swift", "apps/native/Sources/VisionNativeCore/API/InProcessAnswer.swift", "apps/native/Tests/VisionBackendTests/ParityTests.swift"]
---

# ADR-292 · Areas answer the screens' own values

## Context

[[docs/adr/283-in-process-answers-without-json-text|ADR-283]] stopped writing JSON text between the
in-process backend and the screens. An area still built a JSON value from its rows, and the service
decoded that value into the screen's type. The JSON value is also what the recorded parity corpora
check and what the AI tools read, so it could not simply go.

## Decision

1. An area returns `Answer<Value>`: the value the screens hold, and its JSON form as a closure. The
   typed services take `value`. Nothing builds the JSON on that path.
2. Where the screen's type has the fields of the wire contract, the JSON form is the value encoded
   by `JSONValue.wire`, which writes a missing value as `null` except for the fields the contract
   leaves out. Where the contract has more, the area writes the JSON form itself.
3. The generated client takes the typed value from the answer too (`InProcessAnswer`).
4. The parity replay checks both forms for every recorded request: the JSON form against the
   corpus, and the typed value against what decoding that JSON form gives.
5. A stored value that no screen type holds, such as a currency that is no ISO code, fails the
   typed read with a `DecodingError`, as decoding its JSON did. The rate list and the rebalance also
   answer such data on the wire, so they implement `WireOnlyAnswerable`.

These answers stay JSON:

- Data that is stored as JSON: setting values, saved parsers, the monthly and rolling forecast
  payload, research dossiers, saved analyses, monitors and proposals.
- Analysis results, whose columns the user defines.
- The Belgian tax overview and the two tax dashboards, which are built over the stored household,
  snapshot and frozen-result documents. The tax calculation itself is typed.
- Provider answers (quotes, news, charts, search, fundamentals, macro series), which arrive as JSON.
- Report documents, the portfolio forecast and the AI chat, whose screen models hold JSON.
- The screens that still go through the request client, until they get a typed service: database
  administration, provider health, AI model status, provider keys and a single recipient.
- Portfolio import batches, and small receipts of writes whose answer the screen discards.

Request bodies are not part of this decision.

## Consequences

A screen's read of a converted area builds no JSON value. A new area returns an `Answer`; it returns
a `HandlerResult` only for a file, an empty answer or a stored JSON document.

The typed value is built eagerly, also for a caller that reads only the JSON form. An area whose
JSON form must survive a value that no screen type holds has to say so (`WireOnlyAnswerable`).
