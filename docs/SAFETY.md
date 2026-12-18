# Safety model

whisk runs `rm`. This page documents the guarantees that make it safe to point at your machine,
the single guard that enforces them, and the test suite that proves they hold.

## The deletion contract

1. **Preview by default.** A bare run, and every `--report` / `--json` run, deletes nothing. The
   only thing that enables deletion is the explicit `--apply` flag.
2. **`--dry-run` always wins.** If both `--apply` and `--dry-run` are present (or
   `WHISK_APPLY_DEFAULT=true` is set), preview wins, you can always force a safe run.
3. **Refuses to run as root.** Running under `sudo` exits immediately. The only privileged steps
   are Time Machine snapshot pruning (`sudo tmutil`, `--apply` only) and the `--deep` sweep of your
   own user's Apple cache dir (`sudo rm`, guarded to `/private/var/folders`); each asks for your
   password. Listing snapshots in a preview needs no sudo.
4. **Deletion is irreversible by default.** Removal is a real `rm -rf`, not a move to the Trash.
   There is no undo. This is *why* preview-first is the default: read the preview, then apply.
   The one exception is opt-in: `--trash` moves deletions to `~/.Trash` so they can be restored.
   It is deliberately **not** the default, because a trashed file still occupies its blocks — under
   `--trash` whisk reclaims nothing until you empty the Trash, so those bytes are reported
   separately and never counted as "freed".
5. **Your data is never a target.** Model weights, generated outputs, chat/session history, source
   code, git history, and configuration are detected and kept. Only regenerable caches, build
   artifacts, and downloadable assets are eligible for deletion.
6. **Everything `_rm` removes is logged.** Under `--apply`, each path `_rm` deletes and its size is
   appended to `~/.cache/whisk/run-<timestamp>.log`. (The few deletions that bypass `_rm`, namely
   `--deep`'s `sudo` system-cache sweep, `--models`' `ollama rm`, tools' own collectors (package-manager cleanups, `docker ... prune`, `nix-collect-garbage`), interactive `--scan`'s native
   env-manager uninstallers, and `--uninstall`/`--purge` removing whisk's own footprint, are not in
   this log.)

### Questions people ask before running a file-deleter

- **Can it delete anything outside my home directory?** No. The delete primitive refuses any path
  not under `$HOME`, `/var/folders`, or `/tmp` (and their `/private/...` symlink aliases), see the
  guard below.
- **Is a deletion recoverable?** No, it's `rm`, not Trash. Preview first; that's the recovery
  mechanism.
- **Could "duplicate detection" delete a model weight I still need?** No. Duplicate detection is
  **report-only**. It never deletes weights; you remove a redundant copy yourself via `--models`
  after verifying.
- **Why are model weights treated differently from caches?** Because they are not cheaply
  regenerable. A cache costs nothing to lose, it rebuilds on next use. A model weight costs a slow,
  multi-GB re-download (sometimes gated behind a login or license), and a fine-tuned or private weight
  may be **irreplaceable**. So weights are never swept by Tier 1 / `--deep` / `--scan`, never offered
  in the `--pick` picker, and never auto-deleted, the duplicate analysis only *reports* them. Removing
  one is always a deliberate, opt-in `--models` action.
- **Does it ever delete without asking?** Within `--apply`, the **cache tiers are batch-cleaned with
  no per-item prompt**, both **Tier 1** (always-safe caches) and **Tier 2** (`--deep`, more
  aggressive caches). They touch only regenerable data, so the gate is the global preview→`--apply`
  gate, not a question per file. (This is exactly why `--deep`'s "real cost after deletion" caveat
  matters: there is no per-item confirmation, so preview it first.) The **interactive modes** are
  different: `--scan` prompts **per entry** (and `--models` **per tool**, it lists a tool's models then
  asks once before clearing that tool's set), unless you run `--scan --pick`,
  which opens one `fzf` picker per category (biggest first; TAB / Ctrl-A to mark) and, per category,
  reprints the chosen set and asks once. `--pick` is interactive-only (it does not run the Tier 1/Tier 2
  batch sweeps), an empty selection or Esc skips that category and deletes nothing, and env-manager
  removals (conda/uv/Android/Rust)
  are delegated to their native uninstaller (which manages its own files), while every path whisk
  removes itself still passes the `_rm` guard below. In all cases nothing deletes without `--apply`,
  and any path on your ignore list is skipped and announced.
- **Can `--yes` empty my Trash?** No. The Trash is the one Tier 1 item that does not come back on its
  own, so it is a strict ask: a typed `y` at a terminal, never `--yes`.
- **Can `--yes` delete my AI-tool or editor data?** No. Claude, Codex, Cursor, VS Code and similar
  data is asked about with a *strict* prompt: it needs a typed `y` at a terminal, `--yes` does not
  answer it, and a run with no terminal skips it.
- **What if an app is open?** Its cache is kept and the run says so (`⊘ … is running`). That covers
  browser caches, a browser's update clone (a running browser executes from it), Unsloth Studio and
  the Cowork VM. Right before deleting, `_rm` also keeps any database file another process still has
  open.

## The `_rm` safe-root guard

Nearly every path whisk removes goes through one function, `_rm`, the central chokepoint that
applies the whitelist so no individual cleanup rule has to. A few audited deletions delete outside it,
all `--apply`-gated: `--deep`'s root-owned system-cache sweep (`sudo rm`, which can't run through the
user-space guard), `--models`' `ollama rm`, tools' own collectors (package-manager cleanups, `docker ... prune`, `nix-collect-garbage`), interactive
`--scan` (both the per-entry prompts and `--pick`) handing an environment to its native manager
(conda/uv/sdkmanager/cargo, falling back to `_rm`), a trivial `rmdir` of emptied parent dirs, and
`--uninstall`/`--purge` removing whisk's own footprint (a fixed set of `$HOME`-relative paths,
behind its own preview and confirm). Everything else funnels through the guard below.

> **Reading the diagrams:** 🟩 deletes · 🟥 refuses · 🟨 asks you · 🟦 prints only · grey dashed = kept and announced.
> The thick line is the only road to a deletion; dotted lines are the ways off it.

```mermaid
---
config:
  layout: dagre
---
flowchart TD
    IN(["_rm(path)"]):::io
    G1{{"DRY_RUN is<br/>true or false?"}}:::check
    G2{{"unsafe<br/>path?"}}:::check
    G3{{"download in<br/>progress?"}}:::check
    G4{{"outside the<br/>safe roots?"}}:::check
    G5{{"on your<br/>ignore list?"}}:::check
    G6{{"preview run?"}}:::check
    G7{{"file open<br/>in an app?"}}:::check
    RM(["🗑 rm, or --trash<br/>then log it"]):::del
    XR["⛔ refuse, warn<br/>nothing deleted"]:::refuse
    SK("⊘ kept, announced"):::skip
    PV[/"👁 print: would delete"/]:::preview

    IN ==> G1 ==>|yes| G2 ==>|no| G3 ==>|no| G4 ==>|no| G5 ==>|no| G6 ==>|"no (--apply)"| G7 ==>|no| RM
    G1 -.->|no| XR
    G2 -.->|yes| XR
    G4 -.->|yes| XR
    G3 -.->|yes| SK
    G5 -.->|yes| SK
    G7 -.->|yes| SK
    G6 -.->|yes| PV
    classDef io      fill:none,stroke:#8c959f,stroke-width:2px
    classDef check   fill:none,stroke:#8c959f,stroke-width:1.5px
    classDef step    fill:none,stroke:#8c959f,stroke-width:1.5px
    classDef preview fill:#0969da,stroke:#54aeff,stroke-width:2px,color:#ffffff
    classDef ask     fill:#9a6700,stroke:#d4a72c,stroke-width:2px,color:#ffffff
    classDef del     fill:#1a7f37,stroke:#4ac26b,stroke-width:2px,color:#ffffff
    classDef refuse  fill:#cf222e,stroke:#ff8182,stroke-width:2px,color:#ffffff
    classDef skip    fill:#6e7781,stroke:#afb8c1,stroke-width:2px,color:#ffffff,stroke-dasharray:5 4
```

*Unsafe* means empty, `/`, `$HOME` itself, a `..` segment, or a control character (a name that cannot
be logged faithfully). *Outside the safe roots* is judged on the **real** path, with every symlinked
parent resolved, and also catches a short list of protected paths that are never caches. A path
whose folder is redirected inside the roots is allowed but announced, and the `removed:` line names
the resolved path. Deletion comes first and the log line is written only once `rm` succeeded, so the log
never names something that is still there.


**Fail-closed precondition.** The very first thing `_rm` checks is that its safety state (`$DRY_RUN`)
holds one of exactly two legal values, `true` or `false`. Anything else — unset, empty, or corrupted
— makes `_rm` **refuse and delete nothing** rather than risk treating a broken flag as "not a
preview." Safe by default, even against its own future bugs. (Tests assert this for an unset flag
and for the values `0`, `1`, `""`, `TRUE`, and `yes`; in each case `_rm` refuses a path that is
otherwise inside the safe roots.)

Checking only for *unset* would not be enough, and the reason is worth stating because it is
counter-intuitive. `$DRY_RUN` is used as a boolean **command** (`if $DRY_RUN; then …`), not as a
string compared to `"true"`. So a value of `0` is not a false-y flag: the shell tries to run a
command named `0`, fails, and control falls through to the **delete** branch. A corrupted flag that
merely *looks* false therefore deletes, and an is-it-empty check waves it straight through.

**The flag itself is read-only.** Once `--apply`/`--dry-run` have been resolved, `$DRY_RUN` is
frozen with `typeset -r`. This is the structural fix, and it is deliberately *upstream* of the `_rm`
check above: `$DRY_RUN` is executed as a boolean command at roughly thirty sites, and most are not
`_rm` — `$DRY_RUN || chmod -R u+w`, the `sudo` Apple-cache sweep, `ollama rm`, `conda env remove`.
Guarding one consumer would leave every other door open. Frozen, any later assignment aborts the run
loudly rather than silently switching it into deletion.

**Numeric environment variables are validated before use.** `CACHE_MIN_MB`, `WHISK_PM_TIMEOUT`,
and `WHISK_HELD_OPEN_MIN_GB` must be bare non-negative integers; a non-numeric value is reported
on stderr and replaced with its documented default. This is a safety guard rather than input
hygiene. zsh evaluates a variable's *value* inside an arithmetic context, recursively, and zsh
arithmetic supports assignment — so `SOME_NUMERIC_VAR='(DRY_RUN=0)'` would not produce a wrong
number, it would assign to `DRY_RUN` and, per the paragraph above, flip a preview into a real
deletion. Validating at the boundary and demanding a legal flag at the chokepoint are deliberately
*both* in place: the first closes the known routes, the second makes the whole class unreachable
even from a route nobody has thought of yet.

Why a central guard matters: whisk has dozens of cleanup rules across many tools. If each one
called `rm` directly, a single bad glob or a mis-computed temp path (for example, `$TMPDIR` being
unset) could escape. Routing **all** deletions through `_rm` means the safe-root whitelist is
enforced once, consistently, no matter which rule requested the delete.

## Ignore list

When you decline a deletion prompt under `--apply`, whisk offers to remember that choice:

```mermaid
---
config:
  layout: dagre
---
stateDiagram-v2
    [*] --> Prompted: candidate found
    [*] --> Ignored: --ignore path · --setup
    Prompted --> Deleted: y
    Prompted --> Skipped: n
    Skipped --> Ignored: "Always skip?" y
    Skipped --> Prompted: asked again next run
    Ignored --> Ignored: skipped, announced ⊘
    Ignored --> Prompted: --unignore · --reset-ignore
    class Prompted ask
    class Deleted del
    class Ignored skip
    classDef io      fill:none,stroke:#8c959f,stroke-width:2px
    classDef check   fill:none,stroke:#8c959f,stroke-width:1.5px
    classDef step    fill:none,stroke:#8c959f,stroke-width:1.5px
    classDef preview fill:#0969da,stroke:#54aeff,stroke-width:2px,color:#ffffff
    classDef ask     fill:#9a6700,stroke:#d4a72c,stroke-width:2px,color:#ffffff
    classDef del     fill:#1a7f37,stroke:#4ac26b,stroke-width:2px,color:#ffffff
    classDef refuse  fill:#cf222e,stroke:#ff8182,stroke-width:2px,color:#ffffff
    classDef skip    fill:#6e7781,stroke:#afb8c1,stroke-width:2px,color:#ffffff,stroke-dasharray:5 4
```

- The ignore file (`~/.config/whisk/ignore`, honoring `XDG_CONFIG_HOME`) is plain text, one absolute
  path per line, and you can edit it directly. It is treated as user config: `--uninstall` keeps it,
  `--purge` removes it. (An ignore file from an older version under `~/.cache/whisk/` is migrated to
  this location automatically on the next run.)
- It is **opt-in**: it only ever exists if you explicitly answer "Always skip?". Nothing is written
  during `--report`, `--dry-run`, or a bare preview.
- Every skip is **announced** (`⊘ always-skip`), nothing is silently bypassed, and if the list has
  any entries, whisk says so at startup.
- Add a folder up front with `--ignore <path>` (or `--setup`, which the first interactive run asks
  for). `$HOME` itself is refused, since it would protect everything.
- Manage it with `--list-ignored`, `--unignore <path>`, `--reset-ignore`, or by editing the file.
- `--from-plan` deletes only paths that `--plan` listed AND that are still in `plan.txt`, each through
  the same `_rm` guards. A line added to the plan by hand or by a model is ignored, so a plan can
  only shrink. Plans older than 24 hours are refused.
- Set `WHISK_IGNORE_ENABLED=false` to disable the feature entirely (no prompts, file never
  read/written).

## The test contract

The guarantees above are not promises in prose, they're enforced by a fixture-based test suite
(`test/run.zsh`) that runs in CI on macOS. It points whisk at a throwaway `$HOME` and asserts,
among other things, that:

- a bare run (no `--apply`) deletes nothing;
- `--apply` clears a regenerable cache while model weights, session data, and `$HOME` itself survive;
- `_rm` refuses a path outside the safe roots, and an unset `$TMPDIR` cannot cause an out-of-root delete;
- the destructive external commands (brew/npm/docker) run exactly their documented arguments under
  `--apply`, while a dry-run runs **zero** of them;
- duplicate detection never miscounts a `Q4≠Q8` or `base≠instruct` variant as a true duplicate;
- read-only modes (`--report`, `--json`) never write the ignore file and never delete anything;
- the `--scan --pick` picker deletes only what is marked, an empty/aborted selection deletes nothing
  even under `--apply --yes`, it never runs the Tier 1 batch sweep, and an env-manager item is removed
  through its native uninstaller (falling back to `_rm` if that tool is absent);
- "Storage freed" reflects what was actually deleted: deleting nothing reports zero, a real delete
  reports the removed size, and a run that freed nothing posts no desktop notification;
- `_rm` fails closed on a `$DRY_RUN` that is unset *or* corrupted (`0`, `1`, `""`, `TRUE`, `yes`);
- a numeric env var set to an arithmetic-assignment payload (`(DRY_RUN=0)`) cannot flip a preview
  into a real deletion, while a legitimate numeric override is still honored.
- held-open byte totals are deduplicated on device+inode, so a file lsof reports once per descriptor
  and once per mmap is counted once, not many times;
- a running app's cache and a running browser's update clone are kept, while an idle app's are removed;
- strict prompts (AI-tool and editor data, the Trash) are not answered by `--yes`, and iPhone crash logs
  under 7 days old are kept;
- `--from-plan` deletes only paths `--plan` listed that are still in `plan.txt`, refuses a plan older
  than 24 hours, and ignores lines added by hand.

If a change breaks any of these, CI fails. That suite is the real safety contract; this page is its
human-readable summary.
