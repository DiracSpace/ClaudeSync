# claude-sync

> **Review before you sync.** Rules and skills are instructions Claude follows, and skills can bundle scripts it may run with your permissions. claude-sync downloads other people's content onto your machine: read it, or scan it, before you activate it. See [Security](#security).

## Description

`claude-sync` is a Dart CLI that pulls rules, skills and docs from public GitHub `.claude` repositories (for example [AlexCR97/.claude](https://github.com/AlexCR97/.claude)) into your global Claude Code directory (`~/.claude`). External content stays separate from your own files and is kept up to date from a manifest.

It works in two independent layers:

```mermaid
flowchart LR
    GH[GitHub] --> DL
    subgraph L1 [Layer 1: Downloader]
        DL[Downloader] --> M["~/.claude/external/#lt;owner#gt;/#lt;repo#gt;/<br/>(raw mirror)"]
    end
    subgraph L2 [Layer 2: Resolver]
        M --> R[Resolver]
        R --> RU["~/.claude/rules/external/#lt;name#gt;/…"]
        R --> SK["~/.claude/skills/#lt;folder#gt;/"]
    end
    RU --> CC[Claude Code]
    SK --> CC
```

- **Downloader** reads the repository with the [GitHub Git Trees API](https://docs.github.com/en/rest/git/trees) (one recursive call), filters it with the manifest's include/exclude globs, and downloads files from `raw.githubusercontent.com` pinned to the commit SHA.
- **Resolver** *activates* the mirror by copying it to the places Claude Code reads from. It can be re-run on its own, offline (`claude-sync resolve`).

## Key behaviors

- **Incremental:** a file is downloaded only when its git blob SHA differs from the local copy. When the branch hasn't moved and nothing drifted, `update` downloads nothing.
- **Safe writes:** downloads land in `external/.staging/` and are moved into the mirror only after all of them succeed. Each file is checked against its blob SHA.
- **Ownership:** the lock file records every path the Resolver creates. `update`, `resolve` and `remove` only ever delete those paths, and only inside `rules/` or `skills/`.
- **Rules:** `<mirror>/rules/**/*.md` → `~/.claude/rules/external/<name>/…`, keeping subfolders.
- **Skills:** every top-level folder of `<mirror>/skills/` → `~/.claude/skills/<folder>/`, flat and under its original name. Support folders without a `SKILL.md` (such as `ticket-common`) are copied too, because sibling skills reference them by relative path.
- **Clashes:** if `skills/<folder>` already exists and belongs to you or to another synced repo, it is skipped with a warning. `--force` overwrites it and takes ownership.
- **Reserved:** `skills/synced/` and `skills/.trash/` belong to Claude Code and are never touched, even with `--force`.
- **Docs** (`docs/**`) are mirrored but not activated, because Claude Code has no docs discovery folder. `CLAUDE.md` is not downloaded by default.
- **History:** every sync that changes something is appended to the lock (`from` → `to` commit, plus counts of added, modified and removed files).

## Dependencies

- Dart SDK 3.9+ (developed on 3.13.5).
- Packages (`dart pub get`): `args`, `path`, `http`, `yaml`, `yaml_edit`, `glob`, `crypto`.
- Network access to `api.github.com` and `raw.githubusercontent.com`.

## Configuration

**Claude home:** `--claude-home <dir>`, otherwise `CLAUDE_CONFIG_DIR`, otherwise `~/.claude`.

**`CLAUDE_SYNC_GITHUB_TOKEN`** (optional): sent to the REST API to raise its limit from 60 to 5,000 requests per hour. A sync costs 2 REST calls (`add` costs up to 5); file downloads don't count against the REST limit. Public repositories need no scopes, so create a token with none. If only `GITHUB_TOKEN` is set, it is used with a warning, because that variable is often a broad-scope token.

**Manifest:** `~/.claude/claude-sync.yaml`. Edit it by hand or with `add`/`remove`; comments are kept.

```yaml
repositories:
  - name: alexcr97            # key for remove/diff; folder name under rules/external/
    url: https://github.com/AlexCR97/.claude
    branch: main
    root: ""                  # folder holding rules/ and skills/ ("" or ".claude"); auto-detected by `add`
    # pin: <40-char commit SHA>   # optional; when set, updates never move off it
    activate: true            # false = download only; `resolve` then removes activated copies
    include:                  # globs relative to root
      - 'rules/**'
      - 'skills/**'
      - 'docs/**'
    exclude:
      - '**/settings.json'
      - '**/settings.local.json'
      - '**/__pycache__/**'
      - '**/*.pyc'
```

To keep your own version of a skill, exclude the external one, e.g. `- 'skills/ctl-feature/**'`.

**Lock:** `~/.claude/claude-sync.lock.json`. Managed by the tool; don't edit it.

## Usage

Install once, from this folder:

```powershell
dart pub get
dart pub global activate --source path .
# Make sure %LOCALAPPDATA%\Pub\Cache\bin is on PATH
```

Or build a standalone executable: `dart compile exe bin/claude_sync.dart -o claude-sync.exe`. The **Build executable** GitHub Actions workflow (run manually from the Actions tab) builds one for Windows, Linux and macOS and attaches it, with a SHA-256 checksum, as a workflow artifact.

```powershell
claude-sync add https://github.com/AlexCR97/.claude   # add to manifest, download, activate
claude-sync add <url> --pin <40-char-sha>              # pin on add
claude-sync add <url> --name other --branch dev --exclude 'skills/ctl-*/**'
claude-sync update                                    # all repos (also cleans repos deleted from the manifest)
claude-sync update alexcr97 --force                   # one repo; overwrite clashing skill folders
claude-sync list                                      # name, commit, last sync, counts
claude-sync diff alexcr97                             # remote A/M/D + local drift; exit 1 if not up to date
claude-sync resolve                                   # re-activate from external/, no network
claude-sync pin alexcr97 [sha]                       # stay on a commit (default: the synced one); --unpin to follow the branch
claude-sync scan [alexcr97]                           # scan the downloaded mirror before trusting it
claude-sync remove AlexCR97 [--keep-files]            # deactivate, delete mirror, drop from manifest
```

Without installing: `dart run bin/claude_sync.dart <command>`.

Run the tests with `dart test`.

## Files touched

All inside the Claude home:

| Path | Written by |
|---|---|
| `claude-sync.yaml` | `add`, `remove` |
| `claude-sync.lock.json` | every command except `list` and `diff` |
| `external/<owner>/<repo>/…` | Downloader (`add`, `update`); deleted by `remove` |
| `external/.staging/<name>/` | Downloader, temporary |
| `rules/external/<name>/…` | Resolver |
| `external/.gitignore`, `rules/external/.gitignore`, `skills/<folder>/.gitignore` | Git marker (see [Git](#git)); deleted with their folder |
| `.git/info/exclude` | Git marker, one line for the lock file |
| `skills/<folder>/` | Resolver, only for folders it owns |

## Git

If the Claude home is a git repository (you track your own config in it), claude-sync keeps what it copies out of your history without touching any file you track:

- It writes a `.gitignore` holding `*` inside each folder it owns: `external/`, `rules/external/` and every activated skill folder. Git ignores that file together with its siblings, so the folder vanishes from `git status`. The marker is deleted with its folder by `update` and `remove`.
- It appends `/claude-sync.lock.json` once to `.git/info/exclude`, because the lock sits at the root and cannot hide itself. That file is never committed. In a worktree home (`.git` is a file) it uses the shared git directory.
- `claude-sync.yaml` stays visible on purpose: commit it, and another machine runs `claude-sync update` to get the same content.
- Folders copied by an older version get their marker on the next `update` or `resolve` (offline).
- Nothing is written when the home is not a git repository. To turn it off, add `gitIgnore: false` at the top level of the manifest. A value that is not `true` or `false` prints a warning and counts as `true`.
- A skill that ships a `.gitignore` at the top of its folder has it replaced by the marker; nested ones are kept.

## Notes

- Claude Code picks up skill changes live. Rules load when a session starts, so start a new session after syncing. `/memory` lists the loaded rule files.
- Copies were chosen over symlinks or junctions: symlinks on Windows need admin rights or Developer Mode, and Claude Code doesn't document junction support.
- A personal skill overrides a project skill with the same name. Syncing a skill your project also defines (e.g. `ctl-feature`) makes the external copy win inside that project.
- Trees with over 100,000 entries (the API's truncation limit) are rejected rather than walked folder by folder.

## Security

**Only sync repositories you trust, and review what you pull.** A synced repository can change what Claude does on your machine, and by default `update` follows the branch tip, so a later malicious commit is activated on the next sync.

Recommended workflow:

1. `claude-sync add <url> --pin <sha>` (or `claude-sync pin <name>` after a first sync you reviewed) so updates never move on their own.
2. Before moving the pin: `claude-sync diff <name>` to see what changed upstream, read the changed files, and run `claude-sync scan <name>`.
3. Move the pin to the reviewed commit: `claude-sync pin <name> <new-sha>`, then `claude-sync update <name>`.

**Scanning.** `claude-sync scan` uses [NVIDIA SkillSpector](https://github.com/NVIDIA/SkillSpector) (static analysis only, `--no-llm`) when it finds it:

- a local `skillspector` on your `PATH`, or
- a Docker image named `skillspector` (build it from the SkillSpector repo), run with `--network none` and the mirror mounted read-only.

Without either it falls back to a built-in grep for pipe-to-shell, obfuscation, dynamic execution, destructive commands, secret paths, prompt-injection phrases, permission or hook declarations and hidden Unicode. That grep is only a first filter; a clean result is not a guarantee. Scanners miss things, so reading the content is still the real check. The scan reads the downloaded mirror, which Claude Code does not load, so you can scan before activating. To scan before anything is activated, `add --no-activate`, run `scan`, then set `activate: true` in the manifest and run `claude-sync resolve`.

What claude-sync itself does to limit the risk:

- Every downloaded file is checked against the git blob SHA from the commit's tree, and fetched from a URL pinned to that commit.
- A repository that selects more than 500 MB is refused before anything is downloaded.
- Remote paths that could escape the mirror (`..`, backslashes, `:`, Windows device names) abort the sync.
- Owner and repository names are validated before they become folder names.
- `settings.json` and `settings.local.json` are excluded by default, so a synced repository can't change your hooks or permissions through them.
- `resolve` refuses to activate a mirror that no longer matches the lock.
- Deletions only ever touch paths recorded in the lock, and only under `rules/` and `skills/`.
- `CLAUDE_SYNC_GITHUB_TOKEN` is optional and is sent only to `api.github.com`. Public repositories need no token scopes, so use a token with none. Requests time out after 30 seconds and are retried.
- Nothing is executed during a sync.

Report vulnerabilities privately through GitHub's security advisories rather than a public issue.
