# Contributing to AntigravityBar

## Build & Test
```bash
./build.sh --native
build/AntigravityBar.app/Contents/MacOS/AntigravityBar --selftest
```

## Branch & Commit Conventions
- Feature work lives on `feat/<scope>` branches and merges into `main` with `git merge --no-ff`.
- Use Conventional Commits (`feat(scope): ...`, `fix(scope): ...`, `docs(scope): ...`).
