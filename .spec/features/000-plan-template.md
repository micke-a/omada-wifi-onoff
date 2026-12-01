# Plan NNN — <!-- title -->

Implementation plan for [`NNN-name-setup.md`](NNN-name-setup.md), grounded in [`../constitution.md`](../constitution.md).

## Context

<!-- Why this work is happening. What problem prompted it. Anything about current state that the plan needs to react to (e.g. existing code, prior decisions). One or two short paragraphs. -->

### Decisions

| Decision | Choice | Rationale |
|---|---|---|
| <!-- e.g. ID strategy --> | <!-- UUID v4 --> | <!-- avoids collision across devices --> |
| | | |

---

## Step 1 — <!-- headline -->

<!-- What this step does and why. -->

### 1.1 <!-- sub-step -->

<!-- concrete actions, files touched -->

### 1.2 Verify Step 1

- <!-- e.g. `flutter analyze` reports 0 issues -->
- <!-- e.g. App launches; new screen reachable from /home -->

---

## Step 2 — <!-- headline -->

<!-- ... -->

### 2.1 Verify Step 2

- <!-- ... -->

---

## Critical files

Created or modified during execution:

- `lib/...`
- `.spec/constitution.md` — <!-- if data model / screen inventory changes -->

Removed:

- <!-- if any -->

---

## End-to-end verification gate

Before declaring this feature complete:

1. `flutter pub get` — clean.
2. `flutter analyze` — 0 issues.
3. `flutter test` — passes.
4. `flutter build apk --debug` — succeeds.
5. Manual smoke test on an Android emulator (`flutter run`): <!-- describe the user-visible flow to walk through -->
6. (Optional) `flutter test integration_test/` — passes against the emulator.

If any step fails, fix before declaring the feature complete.
