# claude-sync

Dart CLI. The `dart` MCP server is configured in `.mcp.json` with five tools; prefer them over shell commands.

## Tools

- **Formatting:** run `dart_format` after editing Dart files. CI fails on unformatted code (`dart format --set-exit-if-changed`).
- **Lint fixes:** run `dart_fix` to apply analyzer fixes, then review the diff.
- **Language usage:** use `lsp` (hover, signature help, workspace symbol search) to check a type, signature or API before using it, instead of guessing.
- **Dependencies:** use `pub` for `pub get` and `pub add`. Commit `pubspec.lock`; CI installs with `--enforce-lockfile`.
- **Tests:** use `run_tests` instead of `dart test`.

## Checking code

There is no MCP analyzer tool (`analyze_files` is disabled), so check syntax and lints with `dart analyze --fatal-infos` in the shell. A change is done when `dart_format`, `dart analyze --fatal-infos` and `run_tests` are all clean.
