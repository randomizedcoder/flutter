# Upstream tracking

Where each fix is on its way to flutter/flutter. Update this file at every
step. Our own notes only: never put it in an upstream branch.

Findings are numbered as in [FINDINGS.md](FINDINGS.md). All branches are based
on upstream master `dd0b234154`, with two commits: a failing test, then the fix.
Worktrees are `/home/das/Downloads/flutter-<branch>`.

## Status

| # | Fix | Branch | Head (fix / test) | Fork draft | Upstream issue | Upstream PR | State | Next action |
|---|---|---|---|---|---|---|---|---|
| 2 | JsonMethodCodec type checks | `json-method-codec-types` | 1c07cd3b26 / a1f41b5066 | [#6](https://github.com/randomizedcoder/flutter/pull/6) | [#197617](https://github.com/flutter/flutter/issues/197617) | [#197618](https://github.com/flutter/flutter/pull/197618) | merged (fc9d72c70c) | Done |
| 4 | AsciiTrie whole-entry match | `ascii-trie-match` | dc400bda25 / 2aa591f46e | [#7](https://github.com/randomizedcoder/flutter/pull/7) | — | — | draft on fork | After #8 |
| 3 | StandardMethodCodec error envelope types | `standard-codec-error-types` | 9763bf5a11 (review) / b809537640 / b2f6db629f | [#8](https://github.com/randomizedcoder/flutter/pull/8) | [#197812](https://github.com/flutter/flutter/issues/197812) | [#197813](https://github.com/flutter/flutter/pull/197813) | PR open | Wait for the CICD label and a reviewer. Tick "tests passing" when CI passes |
| 7 | Empty typed list alignment | `standard-codec-empty-list-alignment` | ba07c8c2b3 / 6bb565f9aa | [#9](https://github.com/randomizedcoder/flutter/pull/9) | — | — | draft on fork | After #8 |
| 1 | Linux preedit cursor UTF-16 | `linux-preedit-cursor` | f5110ec9d0 / fa5ed89ec8 | [#10](https://github.com/randomizedcoder/flutter/pull/10) | — | — | draft on fork | After #8 (related: #154072, #188713) |

States, in order: `draft on fork` → `issue filed` → `PR open` → `in review`
→ `changes requested` → `approved` → `merged` (or `closed`).

## Steps for each fix

1. File the issue with the "Report a bug" form. Paste each section from the
   first comment of the fork PR. Add your own `flutter doctor -v` output.
2. In the fork PR description, set `Fixes https://github.com/flutter/flutter/issues/<N>`.
3. Open the upstream PR:
   `https://github.com/flutter/flutter/compare/master...randomizedcoder:flutter:<branch>?expand=1`.
   Paste Bug / Fix / Test / Fixes, then write your own `AI use:` line.
4. Tick only true boxes. Leave "All existing and new tests are passing"
   unticked until CI passes.
5. Check the commits on the upstream PR: author `randomizedcoder`, no
   `Co-Authored-By` line. Check that `cla/google` passes.
6. Record the PR number and the date below.

## Rules for review replies

- Reply in your own words, short. No agent-voiced replies.
- Do not reply to the `gemini-code-assist` bot.
- Answer every maintainer question.
- A change asked for in review is a new commit on the same branch, with no
  Claude trailer. Push it to `origin` (the fork), never force-push during
  review unless the reviewer asks for a rebase.
- Short answers to the review points we expect are in PR-VALIDATION.md §7.

## Not fixed (follow-ups, no branch)

- Finding 3, sizes: decoded sizes are trusted before allocation (needs a
  reader API change).
- `ReadBytes` calls `memcpy(nullptr, …, 0)` for empty lists
  (`byte_buffer_streams.h:43`). Fix: return early when `length == 0`.
- `TextInputModel::DeleteSurrounding` underflow with a lone low surrogate at
  the start of the text (`text_input_model.cc:215`). Not reachable from the
  shipped embedders (by reading).
- Same class as finding 2 in the Windows embedder:
  `text_input_plugin.cc:242,253`, `platform_handler.cc:462`,
  `keyboard_key_channel_handler.cc:161`.
- Later proposal: libFuzzer harnesses for the platform channel codecs. File
  after one or two of the fixes above have merged.

## Log

Newest first.

- 2026-12-02: #197813: applied Gemini review (std::endl → \n in the new logs; no string copy in the message ternary) as 9763bf5a11, pushed. Pre-existing std::endl in the file left alone.
- 2026-12-02: Opened PR #197813 for finding 3. cla/google passes; commits have no trailers; waiting for the CICD label.
- 2026-12-02: Filed issue #197812 for finding 3 (PR #8).
- 2026-12-02: #197618 merged by auto-submit (fc9d72c70c), approved by
  zxdan-git and gaaclarke, no review comments. Issue #197617 closed; it had
  been triaged P3, team-windows, found in release 3.50. Next: #8 (same class,
  same reviewers). Upstream has not changed its files since `dd0b234154`, and
  there are no duplicate issues or PRs.
- 2026-11-30: Plan: open no more upstream PRs until #197618 gets a reaction.
  Do not rebase #197618 for "out of date"; only for a conflict, a CI failure
  from an old base, or a reviewer request. Upstream has not changed the two
  files since `dd0b234154`.
- 2026-11-30: Updated #197618: title `[engine] Check JSON types in
  JsonMethodCodec decode`; unticked the docs and tests-passing boxes; removed
  the text added to the template. Status: mergeable, blocked on CICD label and
  review.
- 2026-11-30: Opened PR #197618 for finding 2. cla/google passes; commits have no trailers; waiting for the CICD label.
- 2026-11-30: Filed issue #197617 for finding 2 (PR #6).
- 2026-11-30: Pushed the `nix` branch to the fork (5a565a5a8e).
- 2026-11-30: Applied review feedback to #7, #8, #9, #10 and force-pushed.
