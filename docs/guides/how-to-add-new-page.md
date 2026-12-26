---
title: How to Add a New Page
type: guide
status: active
date: 2026-12-23
updated: 2026-12-23
tags: [guide, frontend, react, page, how-to, tutorial, routing]
description: Step-by-step guide for adding a new page to the Vision frontend
aliases:
  [add page, new page, create page, new route, frontend page, page tutorial]
---

# How to Add a New Page

> [!warning] Archived code
> This page describes the Electron and TypeScript app, which is archived in Git history
> ([[docs/adr/287-archive-the-javascript-code|ADR-287]]). Its paths and commands do not exist in
> the current tree. The app in this repository is the Swift app:
> [[docs/architecture/native-app|Vision Native App Architecture]].

> [!abstract] Overview
> This guide walks through adding a complete new page to the Vision frontend. Covers page creation, routing, sidebar navigation, data fetching, i18n, and documentation.

## Step-by-Step

### 1. Create the Page Component

Create the page file in `apps/frontend/src/pages/`:

```tsx
// apps/frontend/src/pages/<Feature>Page.tsx
import { useLanguage } from '@/stores/hydration/LanguageHydration';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { PageHeader } from '@/components/shared/PageHeader';
import { PageShell } from '@/components/shared/PageShell';
import { use<Feature> } from '@/hooks/use<Feature>';

export function <Feature>Page() {
  const { t } = useLanguage();
  const { data, isLoading } = use<Feature>();

  if (isLoading) return <div className="p-4">Loading...</div>;

  return (
    <PageShell>
      <PageHeader title={t('<feature>.title')} />
      <Card>
        <CardHeader>
          {/* CardTitle defaults to h2 directly beneath the page h1. */}
          <CardTitle>{t('<feature>.cardTitle')}</CardTitle>
        </CardHeader>
        <CardContent>
          {/* Page content */}
        </CardContent>
      </Card>
    </PageShell>
  );
}
```

### 2. Add the Route

Add one record to `appRouteManifest` in `apps/frontend/src/lib/routePreload.ts`:

```tsx
{
  path: '/<feature>',
  loader: () => import('@/pages/<Feature>Page'),
  admin: false,
}
```

The literal import keeps the page in its own analyzable lazy chunk. `App.tsx` derives the route and
lazy component from this manifest. Set `admin: true` only when the whole route requires
`RequireAdmin`. Redirect-only routes remain explicit in `App.tsx`.

### 3. Add Sidebar Navigation

Add one entry to the navigation registry, `apps/frontend/src/lib/navigation.ts`, in the section the page belongs to (`Money`, `Wealth`, `Research`, or `ADMIN_SECTION` for admin pages; see [[docs/adr/180-sidebar-sections-replace-workspaces|ADR-180]]). The sidebar, command palette, go-to keys and page titles all derive from it, and `lib/__tests__/navigation.test.ts` fails if a manifest route has no entry:

```ts
{
  titleKey: 'nav.<feature>',
  url: '/<feature>',
  icon: PAGE_ICONS['/<feature>'], // add the icon to lib/pageIcons.ts
  // shortcutKey: 'x',  // optional `g` then key
  // badge: 'insights', // optional live count id
}
```

### 4. Add i18n Keys

Add translation keys to both `i18n/source/en.json` and `i18n/source/nl.json`:

```json
{
  "nav": {
    "<feature>": "Feature Name"
  },
  "<feature>": {
    "title": "Feature Page Title",
    "cardTitle": "Card Title",
    "noData": "No data available"
  }
}
```

Then regenerate locale bundles:

```bash
bun run build
```

### 5. Create or Use a Data Hook

If the page fetches data, create a hook in `apps/frontend/src/hooks/`:

```ts
// apps/frontend/src/hooks/use<Feature>.ts
import { useQuery } from "@tanstack/react-query";
import { apiClient } from "@/lib/api";

export function use<Feature>() {
  return useQuery({
    queryKey: ["<feature>"],
    queryFn: () => apiClient.get<Feature>(),
  });
}
```

See [[docs/reference/react-query-keys\|React Query Keys Reference]] for key conventions.

### 6. Write Tests

```tsx
// apps/frontend/src/pages/__tests__/<Feature>Page.test.tsx
import { render, screen } from '@testing-library/react';
import { <Feature>Page } from '../<Feature>Page';

describe('<Feature>Page', () => {
  it('renders the page title', () => {
    render(<<Feature>Page />);
    expect(screen.getByText(/feature/i)).toBeInTheDocument();
  });
});
```

### 7. Document the Page

1. Add to [[docs/features/views\|Views & Pages]] with description and code link
2. If the page has unique components, add to the appropriate component doc
3. If the page uses a new API endpoint, add to [[docs/api/index\|API Index]]
4. Update [[docs/reference/frontend-routes\|Frontend Routes Reference]] (this doc)

## Checklist

- [ ] Page component created with TypeScript types
- [ ] Page route and admin flag added to `appRouteManifest`
- [ ] Navigation entry added to `lib/navigation.ts` (section, icon in `lib/pageIcons.ts`)
- [ ] i18n keys added to `en.json` and `nl.json`
- [ ] Locale bundles regenerated (`bun run build`)
- [ ] Data hook created (if fetching data)
- [ ] React Query key follows naming convention
- [ ] Tests written
- [ ] Page documented in views.md
- [ ] Frontend routes reference updated

## Example: Adding a "Reports" Page

```tsx
// apps/frontend/src/pages/ReportsPage.tsx
import { useLanguage } from "@/stores/hydration/LanguageHydration";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { PageHeader } from "@/components/shared/PageHeader";
import { PageShell } from "@/components/shared/PageShell";

export function ReportsPage() {
  const { t } = useLanguage();

  return (
    <PageShell>
      <PageHeader title={t("reports.title")} />
      <Card>
        <CardHeader>
          <CardTitle>{t("reports.recentTitle")}</CardTitle>
        </CardHeader>
        <CardContent>
          <p>{t("reports.noReports")}</p>
        </CardContent>
      </Card>
    </PageShell>
  );
}
```

## Related

- [[docs/features/views\|Views & Pages]] - All page documentation
- [[docs/reference/frontend-routes\|Frontend Routes]] - Complete route table
- [[docs/reference/react-query-keys\|React Query Keys]] - Query key conventions
- [[docs/guides/how-to-add-react-component\|How to Add a React Component]] - Component guide
- [[docs/guides/how-to-add-api-endpoint\|How to Add an API Endpoint]] - Backend API guide
