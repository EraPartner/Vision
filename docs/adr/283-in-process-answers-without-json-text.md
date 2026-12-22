---
title: "ADR-283: In-process answers without JSON text"
type: adr
status: accepted
date: 2026-12-22
tags: [adr, swift, backend, performance]
description: An in-process answer stays a JSON value and is decoded directly, so no JSON text is written and read.
related_code: ["apps/native/Sources/VisionNativeCore/Runtime/JSONValueDecoder.swift", "apps/native/Sources/VisionNativeCore/API/APIClient.swift", "apps/native/Sources/VisionBackend/HTTP/BackendEnvelope.swift"]
---

# ADR-283 · In-process answers without JSON text

## Context

[[docs/adr/270-swift-backend-in-process|ADR-270]] gave the in-process backend the same request and
response as the HTTP one, so an answer was built as a JSON value, written as text, read back and
decoded into the screen's type. The typed services of ADR-278 did the same between a handler and
its model. Both ends are Swift, and no other process reads the text.

## Decision

1. `JSONValueDecoder` decodes a `Decodable` type from a JSON value in memory. It gives the values
   and the `DecodingError` cases and paths that `JSONDecoder` gives for the value's text, with its
   default strategies. A number JSON cannot hold (NaN, infinity) fails first, as writing it fails.
2. `JSONValue.decode` uses it, and with it every typed service.
3. `APIResponse` can hold a JSON value instead of bytes. The backend's envelope does; the client
   decodes the value. `body` still gives the bytes and writes them only when something reads them,
   such as the parity tests and downloads.

Handlers still build a JSON value: the envelope, the error behaviour and the recorded parity
corpora stay as they are.

## Consequences

An answer is no longer held as a value, as text and as a model at once. The step that is left is
the JSON value itself. Removing it means that every handler returns its model, about 200 of them,
each with its own parity evidence; that is separate work, area by area.

`JSONValueDecoder` must follow `JSONDecoder`. `JSONValueDecoderTests` compares the two over every
kind of value, missing fields and errors. A strategy other than the default needs a change there.
