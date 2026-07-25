#!/usr/bin/env python3
"""Validate the structure and metadata of every skill in the repository."""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse

ROOT = Path(__file__).resolve().parent.parent
SKILLS_DIR = ROOT / "skills"
EVALS_DIR = ROOT / "evals"
MANIFEST_PATH = EVALS_DIR / "manifest.json"

NAME_PATTERN = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
SEMVER_PATTERN = re.compile(
    r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$"
)
MARKDOWN_LINK_PATTERN = re.compile(r"\[[^\]]+\]\(([^)]+)\)")
REQUIRED_FIELDS = ("name", "version", "description")


class FrontmatterError(ValueError):
    """Raised when a SKILL.md frontmatter block is invalid."""


def unquote_scalar(value: str) -> str:
    """Remove a matching pair of simple YAML quotes."""
    if len(value) >= 2 and value[0] == value[-1] and value[0] in {"'", '"'}:
        return value[1:-1]
    return value


def parse_frontmatter(text: str) -> tuple[dict[str, str], str]:
    """Parse the flat YAML frontmatter supported by this repository."""
    lines = text.splitlines()
    if not lines or lines[0] != "---":
        raise FrontmatterError("frontmatter must start on the first line")

    try:
        closing_index = lines.index("---", 1)
    except ValueError as error:
        raise FrontmatterError("frontmatter is missing its closing delimiter") from error

    metadata: dict[str, str] = {}
    for line_number, line in enumerate(lines[1:closing_index], start=2):
        if not line.strip() or line.lstrip().startswith("#"):
            continue

        key, separator, value = line.partition(":")
        if not separator or not key.strip() or not value.strip():
            raise FrontmatterError(
                f"line {line_number} must contain a non-empty key and value"
            )

        normalized_key = key.strip()
        if normalized_key in metadata:
            raise FrontmatterError(
                f'line {line_number} repeats the key "{normalized_key}"'
            )
        metadata[normalized_key] = unquote_scalar(value.strip())

    body = "\n".join(lines[closing_index + 1 :]).strip()
    return metadata, body


def local_link_targets(body: str) -> list[str]:
    """Return relative file targets from Markdown links in a skill body."""
    targets: list[str] = []
    for match in MARKDOWN_LINK_PATTERN.finditer(body):
        raw_target = match.group(1).strip()
        if raw_target.startswith("<") and raw_target.endswith(">"):
            raw_target = raw_target[1:-1]

        target = raw_target.split(maxsplit=1)[0]
        parsed = urlparse(target)
        if parsed.scheme or target.startswith(("#", "/")):
            continue

        path = unquote(target.split("#", 1)[0])
        if path:
            targets.append(path)
    return targets


def validate_skill(skill_dir: Path) -> list[str]:
    """Validate one skill directory and return human-readable errors."""
    errors: list[str] = []
    skill_name = skill_dir.name
    skill_path = skill_dir / "SKILL.md"

    if not NAME_PATTERN.fullmatch(skill_name):
        errors.append(f"{skill_name}: directory name must use lowercase kebab-case")

    if not skill_path.is_file():
        errors.append(f"{skill_name}: missing SKILL.md")
        return errors

    text = skill_path.read_text(encoding="utf-8")
    try:
        metadata, body = parse_frontmatter(text)
    except FrontmatterError as error:
        errors.append(f"{skill_name}: {error}")
        return errors

    for field in REQUIRED_FIELDS:
        if not metadata.get(field):
            errors.append(f'{skill_name}: frontmatter is missing "{field}"')

    if metadata.get("name") and metadata["name"] != skill_name:
        errors.append(
            f'{skill_name}: frontmatter name "{metadata["name"]}" does not match '
            "the directory name"
        )

    version = metadata.get("version", "")
    if version and not SEMVER_PATTERN.fullmatch(version):
        errors.append(f'{skill_name}: version "{version}" is not valid semver')

    description = metadata.get("description", "")
    if len(description) > 1024:
        errors.append(f"{skill_name}: description exceeds 1024 characters")

    if not body:
        errors.append(f"{skill_name}: SKILL.md body must not be empty")
    elif len(body.splitlines()) > 500:
        errors.append(f"{skill_name}: SKILL.md body exceeds 500 lines")

    for target in local_link_targets(body):
        skill_relative = (skill_dir / target).resolve()
        root_relative = (ROOT / target).resolve()
        if not skill_relative.exists() and not root_relative.exists():
            errors.append(f"{skill_name}: local link does not exist: {target}")

    return errors


def validate_manifest(skill_names: set[str]) -> list[str]:
    """Validate the project-level evaluation manifest."""
    errors: list[str] = []
    if not MANIFEST_PATH.is_file():
        return ["evals/manifest.json: file is missing"]

    try:
        manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    except json.JSONDecodeError as error:
        return [f"evals/manifest.json: invalid JSON: {error.msg}"]

    if manifest.get("schema_version") != 1:
        errors.append("evals/manifest.json: schema_version must be 1")
    if manifest.get("kind") != "project_eval_config":
        errors.append('evals/manifest.json: kind must be "project_eval_config"')

    configured_skills = manifest.get("skills")
    if not isinstance(configured_skills, dict):
        errors.append("evals/manifest.json: skills must be an object")
        return errors

    for skill_name in configured_skills:
        if skill_name not in skill_names:
            errors.append(
                f"evals/manifest.json: configured skill does not exist: {skill_name}"
            )
    return errors


def validate_evals(skill_names: set[str]) -> list[str]:
    """Reject evaluation files that do not have a matching skill."""
    errors: list[str] = []
    for eval_path in sorted(EVALS_DIR.glob("*.md")):
        if eval_path.name == "README.md":
            continue
        if eval_path.stem not in skill_names:
            errors.append(
                f"evals/{eval_path.name}: no matching skills/{eval_path.stem}"
            )
    return errors


def main() -> int:
    """Run all repository validation checks."""
    if not SKILLS_DIR.is_dir():
        print("Validation failed:\n  - skills/: directory is missing", file=sys.stderr)
        return 1

    skill_dirs = sorted(
        path
        for path in SKILLS_DIR.iterdir()
        if path.is_dir() and not path.name.startswith(".")
    )
    skill_names = {path.name for path in skill_dirs}

    errors: list[str] = []
    for skill_dir in skill_dirs:
        errors.extend(validate_skill(skill_dir))
    errors.extend(validate_manifest(skill_names))
    errors.extend(validate_evals(skill_names))

    if errors:
        print("Validation failed:", file=sys.stderr)
        for error in errors:
            print(f"  - {error}", file=sys.stderr)
        return 1

    print(f"Validated {len(skill_dirs)} skill(s).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
