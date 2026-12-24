---
title: "ADR-291: One Apple model session per chat"
type: adr
status: accepted
date: 2026-12-23
tags: [adr, ai, apple-foundation-models, swift, privacy]
description: Each chat keeps its own Apple model session in its own helper process and sends it only new messages.
related_code: ["apps/native/Sources/VisionBackend/AI/AppleChatMemory.swift", "apps/native/Sources/VisionBackend/AI/AppleHelperPool.swift", "packaging/electron/apple-ai/main.swift"]
---

# ADR-291 · One Apple model session per chat

## Status

Accepted. Swift app only. Extends [[docs/adr/246-apple-foundation-models-helper]].

## Context

The Swift app kept the `vision-apple-ai` process between turns, but every request made a new model
session that read the trimmed chat again as one text. Tor asked to finish this: a session per chat,
with no text passing between chats, and accepted that answers can change.

## Decision

- **A chat has a helper process of its own**, and the process keeps one model session. A helper
  never gets a request of another chat, so the separation does not depend on code inside the
  helper. AI requests without a chat (investigations, analysis proposals) share another helper and
  still get a new session each.
- **The database stays the source of a chat.** `AppleChatMemory` records what the session has read.
  A request that continues it sends only the messages after that. The session is replaced by a new
  one that reads the trimmed stored messages, as before this ADR, when:
  - the messages differ from what it read (a stopped or retried turn, a restored backup);
  - the question matches a tool that the session does not have, because a session's tools are fixed;
  - it would hold more than 6,000 characters of chat;
  - the model fails to continue, for example because its 4,096 tokens are full.
- **The model waits in a tool call.** The helper ends the reply with the call and gives the result
  to the same model answer when the next request brings it.
- At most three helpers wait, each for ten minutes after its last turn. Deleting a chat ends its
  helper. Quitting the app ends all of them. Nothing of a session is written to disk.
- `--serve` requests get `"session": "new"` or `"continue"`. Electron does not send it, and its one
  request per process works as before.

## Consequences

- A follow-up question is read as the next turn of a conversation, and keeps the tools of the
  earlier questions. Within a session, earlier messages stay up to 6,000 characters instead of
  4,000.
- When a session is replaced, the model again has only the newest 4,000 characters of the chat.
- Up to three idle helper processes instead of one, for ten minutes instead of two.
- Answer quality, speed and memory on a Mac are not measured. CI and Linux cannot run the model.

## Alternatives considered

- **One process with a session for every chat.** Less memory, but one wrong key would give a chat
  the text of another.
- **Restoring a session from its transcript after a restart.** The stored messages give nearly the
  same start, without a second copy of the chat.
