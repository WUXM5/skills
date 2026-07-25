# Contributing

Contributions should keep every skill focused, portable, and easy to inspect.

## Add a Skill

1. Create `skills/<skill-name>/SKILL.md`.
2. Use a lowercase, kebab-case directory name.
3. Add matching frontmatter:

   ```yaml
   ---
   name: example-skill
   version: 0.1.0
   description: Explain what the skill does and when an agent should use it.
   ---
   ```

4. Keep the main workflow in `SKILL.md`.
5. Put optional detail in `references/`, deterministic helpers in `scripts/`,
   and reusable static files in `assets/`.
6. Add `evals/<skill-name>.md` when the skill has behavioral scenarios that
   should be tested repeatedly.
7. Add the skill to the catalog in `README.md`.

## Authoring Guidelines

- Write all repository content in English.
- State trigger conditions in the frontmatter description.
- Prefer direct instructions and observable completion criteria.
- Keep agent-specific tooling out of a skill unless the skill explicitly targets
  that agent.
- Link to supporting files instead of duplicating their contents.
- Keep `SKILL.md` under 500 lines. Move optional detail into references.
- Increment the version whenever installed skill content changes.

## Validation

Run:

```bash
python3 scripts/validate_skills.py
```

The command must complete without errors before a pull request is submitted.

## Pull Request Checklist

- The directory name and frontmatter `name` match.
- The version follows semantic versioning.
- All local links resolve.
- New or changed behavior has an evaluation case when practical.
- `README.md` reflects any added, renamed, or removed skill.
