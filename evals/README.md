# Evaluations

Evaluation files capture repeatable behavioral scenarios for skills.

Name each file after its skill:

```text
evals/<skill-name>.md
```

An evaluation should state the input, the expected behavior, and the observable
signals that distinguish a pass from a failure. Keep execution results separate
from the scenario definition when they are generated artifacts.

`manifest.json` contains repository-level configuration and exceptions. Keep it
empty until a skill needs an explicit override.
