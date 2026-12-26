---
title: Contributing Guide
type: guide
status: active
date: 2026-12-23
tags: [guide, contributing, development, workflow, code-standards, swift]
description: How to contribute to Vision: workflow, commit messages, tests and documentation.
aliases: [contributing-guide, development-workflow, code-standards, pull-requests]
related_code: [[AGENTS.md]]
---

# Contributing Guide

This guide covers how to contribute to Vision, including development workflow, code standards, and best practices.

## Getting Started

### 1. Fork and Clone

```bash
# Fork the repository on GitHub
# Then clone your fork
git clone https://github.com/YOUR_USERNAME/Vision.git
cd Vision

# Add upstream remote
git remote add upstream https://github.com/original/Vision.git
```

### 2. Setup Development Environment

Follow the [[docs/guides/setup|Setup Guide]] to configure your local development environment.

**Turn on the Git hooks:**

```bash
git config core.hooksPath .githooks
brew install gitleaks
```

The `pre-commit` hook scans staged changes for secrets, checks the repository structure and lints
Swift sources; `commit-msg` checks the message. Without gitleaks the scan is skipped with a warning,
and the `Repo Checks` job in CI still runs it.

See [[docs/adr/050-ci-supply-chain-security-tooling|ADR-050]] for details.

### 3. Create a Feature Branch

```bash
# Sync with upstream
git fetch upstream
git checkout main
git merge upstream/main

# Create feature branch
git checkout -b feature/your-feature-name
# Or bugfix/issue-description
```

## Development Workflow

### Making Changes

1. **Read first**: Check existing documentation in [[docs/index|Knowledge Base]]
2. **Check ADRs**: Review [[docs/adr/index|Architecture Decision Records]] for design decisions
3. **Look at the operation docs**: See [[docs/api/index|API Documentation]] before adding a backend operation
4. **Make changes**: Follow code style guidelines below
5. **Write tests**: Cover new functionality with tests
6. **Update docs**: Keep documentation in sync

### Committing Changes

```bash
# Stage changes
git add .

# Commit with descriptive message
git commit -m "feat: add transaction categorization feature

- Add category selection to transaction form
- Implement auto-categorization based on recipient
- Add category statistics to dashboard"
```

#### Commit Message Format

Use conventional commits:

```
<type>(<scope>): <subject>

<body>

<footer>
```

**Types:**

- `feat`: New feature
- `fix`: Bug fix
- `docs`: Documentation
- `style`: Code style (formatting)
- `refactor`: Code refactoring
- `test`: Tests
- `perf`: Performance
- `ci`, `build`: Pipeline and build
- `chore`: Maintenance

### Pull Request Process

> [!note] Two workflows
> External contributors branch from `main` and open a pull request, as below. Repository agents follow `AGENTS.md` and `REVIEW.md`: when a task authorizes a local commit they commit directly to `main` unless asked for a branch.

1. **Update branch**: Rebase onto latest main
2. **Run tests**: Ensure all tests pass
3. **Lint code**: Run `swift run --package-path apps/native/Tools vision-native-lint`
4. **Push branch**: `git push origin feature/your-feature`
5. **Create PR**: Use clear title and description
6. **Link issues**: Reference related issues

## Code Style

The rules for Swift code are in `apps/native/AGENTS.md`. The compiler settings and the lint enforce
most of them ([[docs/adr/274-swift-language-safety|ADR-274]]). The repository takes no JavaScript or
TypeScript ([[docs/adr/287-archive-the-javascript-code|ADR-287]]).

## Testing

```bash
swift test --package-path apps/native                              # everything
swift test --package-path apps/native --filter MigrationFilesTests # one suite
```

Write tests at stable boundaries: backend operations, the state of a real SQLite file, pure
functions for money, tax and parsers, backup files, and rendered screens
([[docs/adr/215-behaviour-boundary-tests|ADR-215]]). A test that only repeats the structure of the
code is not wanted.

## Database Migrations

Create the next numbered file in `db/migrations/` with a `.down.sql` rollback, and run
`MigrationFilesTests`. Pending migrations run at the next launch of the app, so ship a destructive
statement only after the code that stops reading the object. Never edit an applied migration. See
[[docs/guides/migrations|Database Migration Guide]].

## Documentation

### When to Update Docs

- Adding new features
- Adding backend operations
- Changing existing behavior
- Adding new configuration options

### Documentation Types

| Type     | Location         | Description            |
| -------- | ---------------- | ---------------------- |
| API Docs | `docs/api/`      | Backend operations     |
| Features | `docs/features/` | Feature overviews      |
| ADRs     | `docs/adr/`      | Architecture decisions |
| Guides   | `docs/guides/`   | How-to guides          |

### Using Wiki Links

Link to code files using Obsidian-style links:

```markdown
See [[apps/native/Sources/VisionBackend/Persistence/MigrationRunner.swift]] for implementation.
```

## AI Agent Guidelines

When working with AI agents on this project:

1. **Read AGENTS.md** - Contains project-specific guidelines
2. **Check knowledge base** - Use [[docs/index]]
3. **Run tests** - Verify changes work
4. **Evaluate docs impact** - Update docs only when a documented surface changed

See [[AGENTS.md]] for more details on working with AI agents.

## Code Review Checklist

Before submitting a PR, verify:

- [ ] Code follows style guidelines
- [ ] Tests pass locally
- [ ] No linting errors
- [ ] Documentation impact evaluated; affected docs updated or a no-update reason recorded
- [ ] No debug code left
- [ ] Error handling implemented
- [ ] Related docs linked in PR

## Issue Reporting

### Bug Reports

Include:

- Steps to reproduce
- Expected vs actual behavior
- Environment details
- Relevant logs

### Feature Requests

Include:

- Use case description
- Proposed solution
- Alternative considerations
- Related features

## Related

- [[docs/guides/ai-agent-kb-usage|AI Agent KB Usage Guide]]
- [[docs/guides/kb-maintenance|KB Maintenance Guide]]
- [[docs/guides/setup|Setup Guide]]
- [[docs/guides/deployment|Deployment Guide]]
- [[docs/adr/index|Architecture Decisions]]
- [[docs/api/index|API Documentation]]
- [[docs/testing/index|Testing Documentation]]
