---
title: Hook Template
type: component
status: template
date: 2026-12-23
tags: [component, template, hooks, react]
description: Template for documenting React custom hooks
aliases: [hook template]
---

# Hook Template

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

> [!abstract] Overview
> Copy this template to document a new React custom hook

## Hook Details

| Property | Value |
|----------|-------|
| **Name** | `use{Resource}` |
| **Location** | `apps/frontend/src/hooks/use{Resource}.ts` |
| **Used By** | {Page/Component} |

## Function Signature

```typescript
export function use{Resource}(params?: { /* params */ }) {
  // Hook implementation
}
```

## API

### Query Hooks

```typescript
// List query
use{Resource}({ limit: 50, offset: 0 })

// Single query  
use{Resource}(id: number)
```

### Mutation Hooks

```typescript
// Create
useCreate{Resource}()

// Update
useUpdate{Resource}()

// Delete
useDelete{Resource}()
```

## Query Key

```typescript
['resources', params]  // list
['resources', id]      // single
```

## Related

- [[docs/components/index|Components Index]]
- [[docs/api/{endpoint}|{Endpoint} API]]
- [[docs/reference/react-query-keys|React Query Keys]]