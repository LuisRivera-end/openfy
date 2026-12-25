# Contacto Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Execution: native, in this session.

**Goal:** two email contact forms (bug, idea) with enough technical data to investigate a bug, on all four clients.

**Architecture:** pure rules (`ContactReport`) live once per platform and are pinned by `contact-report-contract.json`. Each platform adds a collector (technical data and logs) and a native form.

**Tech Stack:** TypeScript/Vue, C#/WinUI, Kotlin/Compose, Swift/SwiftUI.

**Spec:** `docs/superpowers/specs/2026-12-25-contacto-reportes-design.md`

## Global Constraints

- Address `leliezerrivera@gmail.com`; mailto limit 1900 characters; last 5 error lines, 160 characters each; 262144 characters per log.
- Areas: `playback downloads lyrics mixup sync search appearance updates other`. Frequencies: `always sometimes once`.
- Logs are redacted before preview, file and email. A diagnostics failure never blocks the email or playback.
- Every locale key exists in es and en.

## Review Focus

- Very long text: the draft stays under the limit and never splits a character. Contract case.
- Windows user name with spaces in a JSON-escaped path is removed. Contract case.
- No email app: the address and the saved report remain reachable.
- Missing or unreadable logs: the report is still produced.
- Previewed text equals sent text: both come from one prepared object.

## Tasks

- [ ] **1. Rules and contract.** `shared/utils/contact-report.ts` (replaces `bug-report.ts`), fixture, Vitest, locale keys `settings.contact.*`. Produces `contactSubject(kind, area, platform, version, build)`, `contactMessage(fields)`, `redactReport(text)`, `recentErrors(text)`, `tailLog(text)`, `contactReport(subject, message, technical, logs)`, `contactMailto(subject, message, technical, errors) -> { url, truncated }`.
- [ ] **2. Web and server.** `server/utils/session-diagnostics.ts` keeps recent failures in memory; `server/api/diagnostics.get.ts`; `app/lib/diagnostics-log.ts`; `app/plugins/diagnostics.client.ts`; `app/components/ContactForm.vue`; subpages `report` and `suggest`. Unit and e2e tests.
- [ ] **3. Windows.** `Openfy.Core/ContactReport.cs`, `SessionLog` keeps the previous session, `Services/ContactDiagnostics.cs`, `Views/MainWindow.Contact.cs`. xUnit tests.
- [ ] **4. Android.** `ui/ContactReport.kt`, `ui/ContactScreen.kt`, crash capture in `DiagnosticsLog`. JUnit tests.
- [ ] **5. iOS.** `Shared/ContactReport.swift`, `UI/ContactView.swift`, `App/CrashDiagnostics.swift`. XCTest on GitHub Actions.
- [ ] **6. Docs** (README, parity, diagnostics, platform pages, CLAUDE.md contract table, release notes) and the full test matrix.
