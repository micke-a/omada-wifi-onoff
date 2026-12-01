# `.spec/features/` — Feature requests & execution plans

Each feature lives as a pair of files: a short request (`-setup.md`) and a detailed plan (`-plan.md`).

## Naming convention

```
NNN-short-name-setup.md     # what & why
NNN-short-name-plan.md      # how
```

- `NNN` is a zero-padded sequence (`001`, `002`, …). Assign the next number; don't renumber existing features.
- `short-name` is `kebab-case`, 2–4 words, describing the feature (e.g. `add-favorites`, `import-csv`).
- The two files share the same prefix so they sort together.

## Workflow

1. Copy [`000-feature-template.md`](000-feature-template.md) → `NNN-name-setup.md`. Fill in intent, scope, and rough acceptance.
2. Copy [`000-plan-template.md`](000-plan-template.md) → `NNN-name-plan.md`. Reference the setup file in the Context section. Decompose into numbered, verifiable steps.
3. Execute the plan. Each step has its own verification gate; the whole plan ends with an end-to-end verification.
4. When done, leave both files in place as the historical record. Don't delete or rename.

## Why two files

- `-setup.md` is the *contract* — the thing the user/PM/you-from-yesterday wanted.
- `-plan.md` is the *implementation* — refined after exploration, with concrete file paths and decisions. It can change as you learn; the setup file stays stable.

The split keeps the original intent visible separately from the (often noisier) execution record.
