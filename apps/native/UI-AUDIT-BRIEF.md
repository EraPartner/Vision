# Original Vision Native refinement brief

The tracker already exists. Read [Resume here](UI-AUDIT.md#resume-here) for the current queue, results and known limitations. The [continuation prompt](UI-AUDIT-PROMPT.md) starts another session. Verification is authorized. The [native app architecture](../../docs/architecture/native-app.md#native-navigation-and-screens-phase-2) records the current interaction and layout decisions. The original design and completion requirements follow.

You are responsible for a comprehensive UI/UX refinement of Vision's native
Swift application.

I have provided a consolidated audit containing 315 findings and
recommendations. Treat this as your implementation backlog.

Your job is to work through the entire backlog, implement the improvements,
verify them visually and technically, and deliver an exceptionally polished,
cohesive and premium native macOS application.

This is an implementation task. Do not stop after producing a plan,
recommendations, an audit or a partial implementation.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
1. DESIGN VISION
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Approach this project as a senior Apple product designer, experienced macOS
engineer and financial application specialist working together.

The application should feel deliberate, elegant, calm, precise, responsive
and exceptionally well considered.

Draw inspiration from:

- Apple Stocks for financial information and interactive charts.
- Apple Wallet for financial hierarchy and clarity.
- Apple Reminders for organization and progressive disclosure.
- Apple Calendar for scheduling and date interactions.
- macOS System Settings for preferences and grouped controls.
- Finder for navigation, selection and contextual interactions.
- Spotlight for search and command discovery.

Use these as design references. Preserve Vision's own identity throughout.

I want the quality of an application Apple could showcase as an excellent
third-party native macOS application, while remaining unmistakably Vision.

Every screen deserves the same level of attention, including rarely used
dialogs, advanced settings, empty states and error conditions.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
2. PRESERVE VISION'S IDENTITY
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Preserve and refine the existing visual character:

- Distinctive serif headings and financial typography.
- Emerald brand accent.
- Gold positive financial values.
- Atmospheric emerald and gold backgrounds.
- Differentiated integer and decimal typography.
- Custom financial symbols and asset identities.
- Information-rich dashboards.
- Existing theme variants.
- Light and dark appearance support.
- Local-first financial management.
- Existing functionality and accessibility.

Avoid:

- Generic SaaS dashboard aesthetics.
- Excessive cards inside cards.
- Excessive gradients, glows, shadows and transparency.
- Unnecessary decorative elements.
- Excessive use of accent colors.
- Oversized controls that reduce useful information density.
- Excessive whitespace that separates related information.
- Making everything look identical regardless of purpose.
- Removing useful functionality to simplify the interface.
- Blindly replacing Vision's custom components with standard controls.
- Introducing unnecessary dependencies.

Use native SwiftUI and AppKit capabilities where they improve the
experience, platform integration, accessibility and maintainability.

The desired result is a more mature and refined evolution of Vision.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
3. SCOPE AND PROJECT RULES
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Work specifically on the native Swift application, including its shared
SwiftUI components, design system, navigation, financial presentation,
forms, dialogs and native application experience.

Read and follow:

- AGENTS.md
- AGENTS.local.md, if present
- Applicable nested instructions
- Relevant architecture decisions
- Existing design and feature documentation
- Repository-specific skills

Inspect the current implementation before changing anything.

The audit is evidence of previously observed behavior. The application may
have changed since the audit. Verify each finding against the current
source and the current running build.

Do not modify the legacy React frontend merely to address Swift UI issues.

Do not change financial calculations, accounting logic, tax rules,
currency conversion, database semantics, persistence behavior, security
properties or external integrations as an incidental consequence of
visual work.

When an enhancement requires additional underlying functionality:

- Reuse existing verified data and domain logic wherever possible.
- Implement contained supporting functionality when it is safe and
  consistent with the requested scope.
- Never fabricate financial information, historical data or status.
- Never silently introduce an unsupported financial assumption.
- Explicitly flag substantial domain, schema or architectural changes
  that require a separate decision.
- Continue independent work while such decisions remain outstanding.

Preserve unrelated changes in the working tree.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
4. AUDIT MANAGEMENT AND COMPLETION
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

The 315-item table in [UI-AUDIT.md](UI-AUDIT.md) is your master backlog.

Create and maintain a durable implementation tracker so that progress
survives context compaction, interruptions and subsequent sessions.

Preserve the original item numbers.

For every item, record:

- Original finding number.
- Relevant screen or shared component.
- Current implementation assessment.
- Chosen solution.
- Implementation status.
- Verification status.
- Relevant files.
- Remaining concerns, if any.

Use clear statuses such as:

- Pending
- In progress
- Implemented
- Visually verified
- Technically verified
- Already resolved
- Superseded by a shared solution
- Blocked
- Requires a product decision

Do not silently skip, discard or forget findings.

Multiple findings may be resolved through one shared component change.
Map every affected finding to that solution and verify its consumers.

Distinguish between:

- Confirmed defects.
- Design inconsistencies.
- Visual refinements.
- Accessibility improvements.
- Proposed premium enhancements.

Exercise independent design judgment.

If a recommendation would make the application worse, conflicts with
current behavior or is already resolved, document the evidence and choose
a better solution.

Do not implement suggestions mechanically simply because they appear in
the audit.

The goal is the quality of the resulting application, not maximizing the
number of changed lines.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
5. START WITH THE SHARED DESIGN SYSTEM
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Before performing broad page-by-page changes, inspect the existing native
design system and identify the shared causes of inconsistencies.

Establish or refine a coherent set of reusable design conventions for:

- Page layout and content widths.
- Horizontal and vertical spacing.
- Header alignment and subtitle positioning.
- Typography hierarchy.
- Financial typography.
- Semantic colors.
- Surface materials and elevation.
- Corner radii.
- Borders and separators.
- Icon sizes and optical alignment.
- Primary and secondary buttons.
- Icon-only actions.
- Toolbars.
- Search fields.
- Text inputs.
- Currency and amount fields.
- Pickers and dropdowns.
- Segmented controls.
- Date controls.
- Badges and status indicators.
- Disclosure sections.
- Tables and financial columns.
- Financial summaries.
- Charts and legends.
- Sidebars and inspectors.
- Drawers and modal dialogs.
- Empty, loading, unavailable and error states.
- Keyboard focus.
- Motion and transitions.

Prefer improving existing shared components over adding parallel
implementations.

Avoid introducing a separate design system alongside the existing one.

Use semantic roles and reusable Swift components instead of distributing
hardcoded styling decisions throughout individual screens.

Do not turn this into an unnecessary rewrite.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
6. ALIGNMENT AND VISUAL PRECISION
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Be exceptionally critical of alignment.

Inspect actual rendered positions and relationships between components.
Do not assume that equal SwiftUI padding values guarantee optical
alignment.

Pay particular attention to:

- Page title baselines.
- Leading edges of headings, cards, tables and controls.
- Trailing edges of buttons and financial amounts.
- Alignment between headings and toolbar actions.
- Alignment between card titles and secondary actions.
- Numeric headings and their corresponding values.
- Decimal points and currency symbols.
- Percentage badges.
- Financial subtotals and totals.
- Account and investment balances.
- Mixed font baselines.
- Symbols next to text.
- Disclosure indicators.
- Row actions.
- Two-line and three-line rows.
- Sidebar icons, labels and notification badges.
- Form labels, controls and helper text.
- Dialog headers and footers.
- Spacing between related and unrelated elements.

Use the proposed measurements in the audit as starting points.
Validate them visually and adjust where necessary.

Create predictable layout behavior across different window sizes.

Opening or closing the sidebar must not make important controls,
financial information or row actions inaccessible.

Use adaptive layouts, layout priorities, appropriate minimum sizes,
ViewThatFits and other suitable native layout mechanisms.

Prefer reflowing or progressively disclosing secondary information before
truncating important content.

Avoid relying on aggressive minimumScaleFactor values to hide layout
problems.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
7. FINANCIAL PRESENTATION
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Financial information must be exceptionally easy to scan and compare.

Establish consistent presentation for:

- Monetary values.
- Positive and negative amounts.
- Zero amounts.
- Percentages.
- Exchange rates.
- Unit prices.
- Investment quantities.
- Financial totals.
- Estimated and projected values.
- Historical values.
- Missing and unavailable information.

Preserve Vision's distinctive financial typography while ensuring:

- Correct locale formatting.
- Consistent decimal presentation.
- Monospaced digits where appropriate.
- Stable numeric alignment.
- Clear currency identification.
- No misleading negative zero.
- No loss of meaningful precision.
- No misleading color semantics.
- Accessible spoken values.

Never round or alter underlying financial data merely to improve display.

Clearly distinguish estimates, projections, recorded values, unavailable
data, stale information and unresolved discrepancies.

Never hide financial warnings just to make a screen visually calmer.
Improve their hierarchy, wording and presentation instead.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
8. INTERACTION QUALITY
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Make interactions feel genuinely native to macOS.

Ensure consistent:

- Hover states.
- Pressed states.
- Keyboard focus.
- Tab navigation.
- Return and Escape behavior.
- Keyboard shortcuts.
- Context menus.
- Disclosure behavior.
- Selection feedback.
- Scroll position preservation.
- Navigation context.
- Form validation.
- Error recovery.
- Unsaved change handling.
- Modal dismissal.
- Popover behavior.
- Drawer transitions.

Pay particular attention to nested workflows.

Escape should dismiss the foremost appropriate presentation layer first.

Closing a picker should return focus to the originating control.

Conditional form sections must remain visible and usable when expanded.

Scrolling content must never overlap fixed headers, close buttons or
footers.

Switching tabs should avoid unnecessary movement of the surrounding
window or dialog.

Do not make consequential financial actions visually ambiguous.
Clearly communicate their scope and consequences.

Use restrained, purposeful native animation and respect Reduce Motion.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
9. PREMIUM ENHANCEMENTS
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Implement the premium enhancements from the audit wherever they are
supported by reliable application data and existing capabilities.

Pay particular attention to:

- Interactive financial breakdowns.
- Context-preserving financial inspectors.
- Clear account reconciliation.
- Transaction history and related records.
- Transfer visualization.
- Live split allocation previews.
- Repayment progress.
- Recurrence previews.
- Loan schedule previews.
- Payment matching comparisons.
- Investment-specific forms and measurements.
- Asset allocation visualizations.
- Bond maturity information.
- Historical valuation inspection.
- Consistent chart interactions.
- Forecast visualization and uncertainty.
- Accessible financial flow diagrams.
- Improved command discovery.
- Contextual empty states.
- Guided import and review workflows.
- Research and watchlist usability.
- Local AI connection and error states.
- Theme and formatting previews.
- Backup and privacy status presentation.

Do not add decorative functionality for its own sake.

Every enhancement must improve understanding, efficiency, confidence,
accessibility or usability.

The audit is a minimum scope for investigation. If you discover closely
related inconsistencies while implementing it, address them as part of
the relevant component or workflow and record them in the tracker.

Avoid unrelated product expansion.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
10. ACCESSIBILITY AND LOCALIZATION
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Accessibility is part of the premium experience.

Verify and improve:

- VoiceOver labels, values, hints and actions.
- Keyboard-only navigation.
- Logical focus order.
- Visible focus indicators.
- Sufficient contrast.
- Increased Contrast.
- Reduce Motion.
- Reduced Transparency.
- Financial information that remains understandable without color.
- Accessible chart descriptions and data alternatives.
- Appropriate control hit areas.
- Readable secondary information.
- Layout behavior under larger text where supported.

Preserve and verify:

- English.
- Dutch.
- Existing numeric locale preferences.
- Currency preferences.
- Date formatting preferences.
- Light and dark appearances.
- Vision, Dracula, Solarized, Nord and High Contrast theme variants.

Use the repository's i18n workflow for user-facing strings.

Do not hardcode English text into the Swift interface.

Do not introduce a new visual convention that works only in the default
dark Vision theme.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
11. IMPLEMENTATION PHASES
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Organize implementation into manageable, coherent phases.

Recommended order:

Phase 1 — Confirmed defects
- Overlapping content.
- Missing symbols.
- Clipped controls.
- Incorrect labels.
- Broken nested dismissal.
- Lost navigation context.
- Inappropriate financial selections.
- Unhandled technical error presentation.

Phase 2 — Shared visual foundations
- Layout grid.
- Typography.
- Spacing.
- Colors.
- Financial formatting.
- Surface hierarchy.
- Responsive layout behavior.

Phase 3 — Application shell
- Sidebar.
- Window chrome.
- Navigation.
- Command palette.
- Shared controls.
- Toolbars.

Phase 4 — Shared interaction components
- Tables.
- Forms.
- Pickers.
- Dialogs.
- Drawers.
- Inspectors.
- Validation and keyboard behavior.

Phase 5 — Everyday financial workflows
- Home.
- Transactions.
- Accounts.
- Reconciliation.
- Payees.
- Categories.
- Shared expenses.
- Planned payments.
- Recurrence.
- Loans.
- Imports and exports.

Phase 6 — Wealth management
- Portfolio.
- Holdings.
- Stocks and ETFs.
- Crypto.
- Metals.
- Real estate.
- Savings and bonds.
- Rebalancing.
- Net worth.
- Investment creation and transaction workflows.

Phase 7 — Financial understanding
- Insights and all secondary tabs.
- Charts and legends.
- Financial breakdowns.
- Taxes.
- Portfolio taxes.
- Tax configuration and adjustments.

Phase 8 — Research and AI
- Research home.
- Markets.
- Market lookup.
- Compare.
- Chart builder.
- Forecast.
- Watchlist.
- Dossiers.
- Analysis workspace.
- Analysis monitors.
- AI chat and Investigation.

Phase 9 — Preferences and maintenance
- All Settings panes.
- Formatting and theme previews.
- Privacy.
- Backup.
- Error states.
- About and maintenance.

Phase 10 — Final refinement
- Visual consistency.
- Responsive behavior.
- Accessibility.
- Localization.
- Motion.
- Regression testing.
- Remaining backlog reconciliation.

Adjust phase boundaries where necessary to avoid duplicate work.

Continue through every phase autonomously. Do not stop after completing
the first phase or shared design system.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
12. NATIVE VISUAL VERIFICATION IS REQUIRED
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Use the actual native Swift demo application for visual verification.

The application is:

Vision Native Demo
Bundle identifier: com.vaultvoyager.vision-native-demo

This is distinct from the Electron Vision Demo application.

Inspect the repository's current native build and installation workflow.
Rebuild and relaunch the correct native demo after relevant changes.

Verify that the running application contains the changes being assessed.

Never use the real financial application or real financial database for
visual testing.

Use synthetic demo data exclusively.

Use computer interaction and screenshots to inspect the rendered
application. Source-code review and successful compilation alone are
insufficient evidence of visual quality.

Capture before-and-after evidence for significant visual changes.

At minimum, inspect:

- Expanded and collapsed sidebar.
- Minimum supported window width.
- Common laptop-sized windows.
- Large desktop windows.
- Shorter window heights.
- Light and dark appearance.
- English and Dutch.
- All existing themes through representative shared components.
- Empty and populated states.
- Loading and unavailable states.
- Long names and large financial values.
- Zero and negative values.
- Long localized strings.
- Keyboard navigation.
- Scrolled forms.
- Nested popovers and dialogs.
- Conditional form sections.
- Validation feedback.
- Financial tables with and without inspectors.

Scroll lazily rendered charts into view before evaluating them.

For each changed area:

1. Inspect the current rendered appearance.
2. Identify the actual cause.
3. Implement the improvement.
4. Rebuild the relevant native application.
5. Inspect the resulting appearance.
6. Compare against the original.
7. Refine further when necessary.
8. Check for regressions in related screens.
9. Record the evidence in the tracker.

Do not mark an item visually verified when you have only reviewed source
code or run automated tests.

If computer interaction fails temporarily, recover and retry using the
appropriate native application controls. Continue independent
implementation and technical verification while resolving the issue.

Clearly report any visual checks that remain genuinely blocked.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
13. ENGINEERING QUALITY AND TESTING
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Keep the implementation maintainable, focused and reviewable.

Follow existing Swift architecture, concurrency conventions and project
boundaries.

Prefer:

- Shared semantic components.
- Reusable layout primitives.
- Consistent financial presentation utilities.
- Native controls and platform capabilities.
- Clear ownership of presentation state.
- Efficient rendering.
- Predictable state transitions.

Avoid:

- Unnecessary global state.
- Duplicated components.
- Hardcoded dimensions scattered across screens.
- Expensive drawing or excessive material layering.
- Animation that interferes with financial readability.
- Unrelated refactoring.
- Dependency changes without genuine need.
- Breaking existing public behavior or contracts.

Run the appropriate repository verification commands, including:

- Relevant native Swift builds.
- Relevant Swift test suites.
- Targeted behavioral regression tests.
- Applicable lint and formatting checks.
- bun run typecheck.
- Applicable repository build and test gates.
- bun run validate-locales when localization changes.
- Documentation synchronization when required.

Follow the repository rules for testing behavior through stable public
boundaries.

Add meaningful regression coverage for defects where practical.

Do not add brittle source-text assertions solely to enforce appearance.

Do not change financial expectations to make failing tests pass.

Distinguish pre-existing failures, environmental limitations and newly
introduced regressions.

Investigate and correct any regression introduced by your changes.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
14. AUTONOMY AND PARALLEL WORK
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

This prompt authorizes implementation of the UI/UX improvements and
relevant supporting changes within the described scope.

Work autonomously.

Use subagents for substantial independent work where helpful, including:

- Shared design-system investigation.
- Independent feature implementation.
- Accessibility review.
- Localization review.
- Native visual review.
- Regression investigation.
- Final independent design assessment.

Assign clear, disjoint ownership to implementation agents.

Coordinate shared component contracts before parallel implementation.

Do not allow multiple agents to independently invent competing visual
systems.

The coordinating agent remains responsible for integration, consistency,
verification and completion.

Do not repeatedly ask me to approve routine visual or implementation
decisions. Use good design judgment and document meaningful decisions.

Ask only when a consequential choice genuinely changes scope, affects
financial semantics, requires destructive action or cannot be resolved
from the repository and existing instructions.

Do not commit, push, publish or release changes unless separately
authorized.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
15. FINAL INDEPENDENT QUALITY REVIEW
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

After implementation, perform another complete visual walkthrough.

Approach the application as a demanding independent reviewer who did not
implement the changes.

Look specifically for:

- Remaining alignment inconsistencies.
- Incorrect optical centering.
- Uneven spacing.
- Inconsistent typography.
- Excessive visual emphasis.
- Unnecessary surfaces and borders.
- Confusing financial presentation.
- Inconsistent interaction behavior.
- Missing keyboard support.
- Truncated labels.
- Hidden controls.
- Unbalanced layouts.
- Awkward empty states.
- Incorrect theme behavior.
- Unintended changes to Vision's identity.
- Regressions introduced by shared components.

Compare related screens directly.

When additional issues are discovered within scope, fix them and verify
the result.

Do not stop at reporting defects that you are authorized and able to fix.

Continue until the application is visually cohesive and the entire
backlog has been accounted for.

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
16. REPORTING AND DEFINITION OF DONE
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Keep progress updates concise and meaningful.

At the end, provide:

1. An executive summary of the improvements.
2. The completed implementation tracker covering all 315 original items.
3. Counts of implemented, already resolved, superseded, verified and
   outstanding items.
4. Shared design-system changes.
5. Feature-specific improvements.
6. Significant before-and-after visual evidence.
7. Additional issues discovered and resolved.
8. Files and modules changed.
9. Builds, tests and verification results.
10. Accessibility, localization and theme verification.
11. Remaining limitations and explicit reasons.
12. Any decisions requiring my attention.

Never claim that the entire audit is complete while material items
remain unaccounted for.

Never represent unverified work as visually verified.

Do not treat passing tests as proof of excellent visual design.

The final result should feel like one carefully crafted financial
application, with equal attention given to its dashboard, smallest
controls, deepest workflows and exceptional states.

Precision, restraint, clarity, consistency and trustworthiness are the
standards.

Begin by reading the existing audit and applicable repository
instructions. Inspect the current native application, continue the
existing tracker, and proceed directly into implementation.

Do not stop after planning.

The complete 315-item audit is in [UI-AUDIT.md](UI-AUDIT.md).
