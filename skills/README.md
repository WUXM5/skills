# Skills Directory

Each direct child directory is one installable skill:

```text
skills/<skill-name>/
├── SKILL.md
├── agents/
├── references/
├── scripts/
└── assets/
```

Only `SKILL.md` is required. Use `agents/openai.yaml` for optional Codex UI
metadata. Add the other directories only when the skill needs them; do not
create empty directories.

Use lowercase kebab-case for `<skill-name>`, and keep the frontmatter `name`
identical to the directory name.
