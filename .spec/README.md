# `.spec/` — Spec-driven development

This folder is the single source of truth for what the app is and how features are built. Read it before writing code; update it when decisions change.

## Layout

```
.spec/
├── README.md          # this file
├── constitution.md    # stack, data model, screens, UI design, testing — the stable spec
└── features/
    ├── README.md                   # numbering and split conventions
    ├── 000-feature-template.md     # blank feature request template
    ├── 000-plan-template.md        # blank execution plan template
    └── NNN-name-{setup,plan}.md    # one pair per feature, in order
```

## Workflow

1. **Constitution first.** [`constitution.md`](constitution.md) captures stack decisions, data model, screen inventory, UI design tokens, and the testing approach. New decisions land here before any code is written for them.
2. **Feature request → execution plan.** For each new feature, create a numbered pair under `features/`:
   - `NNN-name-setup.md` — short *what* and *why*, copied from [`000-feature-template.md`](features/000-feature-template.md).
   - `NNN-name-plan.md` — detailed *how*, copied from [`000-plan-template.md`](features/000-plan-template.md). Includes a decisions table, numbered steps, a critical-files list, and a verification gate.
3. **Verify before declaring done.** Every plan ends with an explicit verification section. `flutter analyze` (0 issues) and a successful debug build are the minimum bar.

## Why this exists

Claude Code performs best when the project's invariants are written down. `constitution.md` is loaded into context via the root [`CLAUDE.md`](../CLAUDE.md) pointer, so every session starts grounded. Feature plans give the agent a concrete contract to execute against, making the work auditable and repeatable.
