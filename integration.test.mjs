import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, mkdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { spawnSync } from 'node:child_process'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { audit } from './_build/js/debug/build/hunklens.js'

const cli = fileURLToPath(new URL('./hunklens.mjs', import.meta.url))

function sandbox(t) {
  const cwd = mkdtempSync(join(tmpdir(), 'hunklens-'))
  t.after(() => rmSync(cwd, { recursive: true, force: true }))
  const put = (path, data) => writeFileSync(join(cwd, path), data)
  const env = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith('GIT_')))
  const run = (command, args, input) => spawnSync(command, args, {
    cwd, encoding: 'utf8', input,
    env: { ...env, GIT_CONFIG_NOSYSTEM: '1', GIT_CONFIG_GLOBAL: '/dev/null' }
  })
  function git(...args) {
    const proc = run('git', args)
    assert.equal(proc.status, 0, proc.stderr)
    return proc.stdout
  }
  function scan(patch, code, json = true) {
    put('diff.patch', patch)
    const proc = run(process.execPath, [cli, ...(json ? ['--json'] : []), 'diff.patch', cwd])
    assert.equal(proc.status, code, proc.stderr || proc.stdout)
    if (code === 2) {
      assert.equal(proc.stdout, '')
      return proc.stderr
    }
    return json ? JSON.parse(proc.stdout) : proc.stdout
  }
  return { cwd, put, run, git, scan }
}

const states = rows => rows.flatMap(file => file.findings.map(f => f.state))
const patchFor = name => '--- a/' + name + '\n+++ b/' + name + '\n@@ -1 +1 @@\n-before\n+after\n'

test('real Git diff across four working trees, with no writes by the CLI', t => {
  const { put, git, run, scan, cwd } = sandbox(t)
  const path = 'notes with spaces.txt'
  const original = Array.from({ length: 24 }, (_, i) => 'row ' + i + '\n').join('')
  const partial = original.replace('row 2\n', 'early\n')
  const final = partial.replace('row 19\n', 'late\n')
  git('init', '-q')
  put(path, original)
  git('add', '--', path)
  put(path, final)
  const patch = git('diff', '--no-color', '--', path)
  for (const [text, expected] of [
    [original, ['ready', 'ready']], [partial, ['present', 'ready']],
    [final, ['present', 'present']], [partial.replace('row 19', 'other'), ['present', 'conflict']]
  ]) {
    put(path, text)
    const clean = text === original
    assert.equal(run('git', ['apply', '--check', '-'], patch).status === 0, clean)
    assert.deepEqual(states(scan(patch, clean ? 0 : 1)), expected)
    assert.equal(readFileSync(join(cwd, path), 'utf8'), text)
  }
})

test('real Git additions and deletions, UTF-8 path and missing final newline', t => {
  const { put, git, scan, cwd } = sandbox(t)
  git('init', '-q')
  put('old.txt', 'gone')
  git('add', 'old.txt')
  rmSync(join(cwd, 'old.txt'))
  put('新.txt', 'hello')
  git('add', '-N', '新.txt')
  const patch = git('-c', 'core.quotePath=false', 'diff', '--no-color')
  assert.deepEqual(states(scan(patch, 1)).sort(), ['absent', 'present'])
  rmSync(join(cwd, '新.txt'))
  put('old.txt', 'gone')
  assert.deepEqual(states(scan(patch, 0)), ['ready', 'ready'])
  put('新.txt', 'hello\n')
  assert.deepEqual(states(scan(patch, 1)).sort(), ['conflict', 'ready'])
})

test('literal prototype-like keys, UTF-8 BOM and CRLF', t => {
  const { put, scan } = sandbox(t)
  put('__proto__', 'before\r\n')
  assert.deepEqual(states(scan(patchFor('__proto__'), 0)), ['ready'])
  put('constructor', '\ufeffbefore\n')
  assert.deepEqual(states(scan(patchFor('constructor'), 1)), ['conflict'])
})

test('reports locations without printing source text', t => {
  const { put, scan } = sandbox(t)
  put('x', 'secret\nbefore\n')
  const text = scan(patchFor('x'), 0, false)
  assert.match(text, /ready at line 2/)
  assert.doesNotMatch(text, /secret|before|after/)
  assert.deepEqual(states(scan(patchFor('absent'), 1)), ['missing'])
})

test('bounded, fail-closed handling of invalid inputs', t => {
  const { cwd, put, scan } = sandbox(t)
  mkdirSync(join(cwd, 'dir'))
  for (const name of ['../file', '.git/config', 'dir', '/etc/passwd']) scan(patchFor(name), 2)
  for (const data of [Buffer.from([0xff]), Buffer.alloc(2), Buffer.alloc(4194305, 97)]) {
    put('bad', data)
    scan(patchFor('bad'), 2)
  }
  scan(Buffer.alloc(2097153, 97), 2)
  scan(patchFor('x').replace('+after\n', ''), 2)
})

test('refuses file, directory and dangling symlinks', { skip: process.platform === 'win32' }, t => {
  const { cwd, put, scan } = sandbox(t)
  put('x', 'before\n')
  symlinkSync('x', join(cwd, 'leaf'))
  symlinkSync('.', join(cwd, 'parent'))
  symlinkSync('unknown', join(cwd, 'dangling'))
  for (const p of ['leaf', 'parent/x', 'dangling']) assert.match(scan(patchFor(p), 2), /symbolic link/)
})

test('all 1,093 small ternary files agree with an independent overlap counter', () => {
  const patch = '--- a/x\n+++ b/x\n@@ -1,2 +1,2 @@\n a\n-a\n+b\n'
  for (let n = 0; n <= 6; n++) {
    for (let i = 0; i < 3 ** n; i++) {
      const lines = Array.from({ length: n }, (_, j) => 'abc'[Math.floor(i / (3 ** j)) % 3])
      const count = last => lines.filter((c, j) => c === 'a' && lines[j + 1] === last).length
      const x = lines.map(c => c + '\n').join('')
      const f = JSON.parse(audit(patch, JSON.stringify({ x })))[0].findings[0]
      assert.deepEqual([f.old_hits, f.new_hits], [count('a'), count('b')], x)
    }
  }
})
