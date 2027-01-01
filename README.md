# HunkLens

[![Check](https://github.com/passerbymount/hunklens/actions/workflows/check.yml/badge.svg)](https://github.com/passerbymount/hunklens/actions/workflows/check.yml)

**Which parts of this patch are already here?** HunkLens checks both sides of each unified diff hunk against a directory. It reports matching lines, duplicate matches and conflicting context without applying the patch. The directory can be an unpacked source tree.

**这份补丁还差哪几处？** 同一个文件可能已经合入了第一段，却还缺第二段。HunkLens 在本地逐段寻找旧内容和新内容，给出位置与匹配次数。它只读文件，不执行补丁中的代码。下方示例和中文离线演示都可直接复现。

## Quick start

Install [MoonBit](https://www.moonbitlang.com/download/) and Node.js 24. Tests also use Git. No npm dependencies or server are needed.

```sh
git clone https://github.com/passerbymount/hunklens.git
cd hunklens
moon build --target js
node hunklens.mjs sample.patch .
```

The example returns exit code **1** because only the first change has landed.

```text
edit "settings.txt"
  @@ -1 +1 @@  present at line 1  (old 0, new 1)
  @@ -8 +8 @@  ready at line 8  (old 1, new 0)
```

The display section already uses the dark theme. The sync section still has two retries. Try a second run after changing `retries=2` to `retries=5` in a copy of [settings.txt](settings.txt). Both hunks should now read `present`.

### 中文离线演示

完成上面的构建后运行 `node make-demo.mjs`，用浏览器打开生成的 `hunklens-demo.html`。页面将同一份 MoonBit 引擎和示例打包到一个文件中，断网也可以使用。选择“重复匹配”时，第二段旧内容出现两次，工具会标出“需核对”。切换到“内容有冲突”时，新旧内容都找不到。也可粘贴自己的单文件修改，注意保留末尾换行。

## Checking your own patch

```sh
git -C /path/to/source -c core.quotePath=false diff --no-color --no-ext-diff --no-renames HEAD > change.patch
node hunklens.mjs --json change.patch /path/to/target
```

Use a regular UTF-8 patch file. The directory defaults to the current directory. Exit codes are **0** when all hunks are ready, **1** when at least one needs review or is already present, and **2** for usage, input or I/O errors. Errors go to stderr. A successful JSON report is an array of files with `path`, `kind` and `findings`. Each finding has the two header line numbers, old and new hit counts, state and an optional 1-based location.

| State | Evidence for an edit |
| --- | --- |
| `ready` | The old block occurs once and the new block is absent. |
| `present` | The new block occurs once and the old block is absent. |
| `ambiguous` | Both versions occur, a block repeats, one side lacks an anchor, or chosen ranges overlap or run backwards. |
| `conflict` | Neither complete block matches. |
| `missing` | The target file could not be found. |

For file additions and deletions the **whole file** must match. Adding a missing path is ready. Deleting a missing path reports `absent`. An existing but different file conflicts. A location retained on an ambiguous row identifies a unique match that overlaps or conflicts with another hunk's order.

## Using the engine

[patch.mbt](patch.mbt) parses paired file headers, counts, context, creates, deletions and missing final newlines. [match.mbt](match.mbt) uses Knuth–Morris–Pratt searches over lines, including overlapping matches. Each search takes linear line comparisons in the file plus the pattern. Forward and backward passes flag inconsistent locations. The Node CLI handles filesystem access. Both the CLI and the offline page call the same exported functions.

```js
import { paths, audit } from './_build/js/debug/build/hunklens.js'
const patch = '--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b\n'
console.log(JSON.parse(paths(patch))) // ["x"]
const files = { x: 'a\n' }
console.log(JSON.parse(audit(patch, JSON.stringify(files)))[0].findings[0].state) // ready
```

MoonBit callers can use `paths(String) -> String` and `audit(String, String) -> String` directly. Both return JSON strings. Invalid input returns an object with an `error` field. Omit a path from the snapshot only if its absence is known.

## Scope

- Exact text comparisons include context and preserve the last newline. CRLF and LF compare equally. Hunk header offsets never break a tie. Context at one edge of a pure insertion may match both versions.
- Use Git's standard `a/` and `b/` prefixes. Binary patches, quoted or renamed paths, repeated file sections, mode-only changes, symlinks and submodules are outside the supported format. The CLI rejects unsafe relative paths, symlinks below the chosen root, NUL bytes, invalid UTF-8 and non-regular files.
- Use a stable local directory. File reads are sequential and do not form an atomic snapshot. The tool does not check the Git index, permissions, blobs or semantics. Verify the final patch separately with `git apply --check`.
- CLI limits are 2 MiB per patch, 4 MiB per target, 16 MiB combined and 1,024 paths. The engine caps the sum of file lengths in UTF-16 units times hunk counts at 100 million. The browser example is for one edited file with up to 120,000 combined characters.

## Verification

```sh
moon fmt --check
moon check --deny-warn
moon test --target js
moon test --target wasm-gc --release
moon build --target js
node --test integration.test.mjs
node make-demo.mjs
```

The integration suite generates Git diffs in temporary repositories, compares four working-tree states with Git, checks that target bytes remain unchanged and tests the search against an independent counter for all 1,093 sequences of length zero through six over three symbols.

This is an original implementation using the [Git diff format](https://git-scm.com/docs/diff-format) and the standard KMP algorithm. The examples are synthetic. [MIT license](LICENSE).
