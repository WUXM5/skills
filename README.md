# Skills

[![Validate](https://github.com/WUXM5/skills/actions/workflows/validate.yml/badge.svg)](https://github.com/WUXM5/skills/actions/workflows/validate.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

> A focused collection of reusable skills for AI agents.

This repository turns practical workflows and domain knowledge into small,
inspectable skill packages. Each skill is designed to be understandable on its
own, easy to install, and straightforward to evaluate.

## Installation

After the first skill is published, install the collection with:

```bash
npx skills add WUXM5/skills
```

The repository follows the open Agent Skills layout and can be used by agents
that support `SKILL.md`, including Codex, Claude Code, and Cursor.

## Skills

No skills have been published yet. Each new skill will be listed here with a
short description and a link to its directory.

## Repository Structure

```text
.
├── .github/workflows/   # Continuous validation
├── evals/               # Behavioral evaluation suites
├── scripts/             # Repository maintenance tools
└── skills/              # One directory per skill
```

Every skill starts with this structure:

```text
skills/<skill-name>/
├── SKILL.md
├── references/          # Optional supporting material
├── scripts/             # Optional executable helpers
└── assets/              # Optional templates or static assets
```

## Development

Validate the repository before opening a pull request:

```bash
python3 scripts/validate_skills.py
```

The validator checks skill naming, required frontmatter, semantic versions,
document size, local links, and evaluation configuration. The same command runs
in GitHub Actions on every push and pull request.

See [CONTRIBUTING.md](./CONTRIBUTING.md) for the authoring conventions and review
checklist.

## License

Released under the [MIT License](./LICENSE).
