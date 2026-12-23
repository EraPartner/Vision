---
title: {Component Name}
type: component
status: active
date: 2026-12-23
tags: [component, frontend, react, {domain}]
description: {Brief description of what this component does}
aliases: [component, react, {component-name}]
related_code: ["apps/frontend/src/components/{path}/{Component}.tsx"]
---

# {Component Name}

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

> [!abstract] Overview
> {One-sentence description of what this component does}

## Component Details

| Property | Value |
|----------|-------|
| **Type** | {Presentation / Container / Compound} |
| **Location** | `apps/frontend/src/components/{path}/{Component}.tsx` |
| **Used By** | {Page/Component that uses this} |

## Props Interface

```typescript
interface {Component}Props {
  // Props here
  className?: string;
}
```

## Usage

### Basic Usage

```tsx
<{Component} />
```

### With Props

```tsx
<{Component}
  prop1="value"
  prop2={42}
/>
```

## States

| State | Description | Visual |
|-------|-------------|--------|
| Default | Normal state | Normal styling |
| Loading | Async data loading | Spinner/skeleton |
| Error | Error state | Error message |
| Empty | No data | Empty state message |

## Behavior

### Events Handled

| Event | Handler | Description |
|-------|---------|-------------|
| `onClick` | `{Component}Props.onClick` | Click handler |
| `onChange` | `{Component}Props.onChange` | Change handler |

### Edge Cases

- {Edge case 1} — How it's handled
- {Edge case 2} — How it's handled

## Related

- [[docs/components/index|Components Index]]
- [[docs/features/{feature}|{Feature}]]
- [[docs/api/{endpoint}|API {Endpoint}]]