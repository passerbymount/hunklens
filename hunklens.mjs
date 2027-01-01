import { constants, closeSync, fstatSync, lstatSync, openSync, readFileSync, realpathSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { parseArgs } from 'node:util'
import { audit, paths } from './_build/js/debug/build/hunklens.js'

const usage = 'Usage: node hunklens.mjs [--json] PATCH [DIRECTORY]'
const MiB = 1024 * 1024
const utf8 = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true })

function readText(path, limit) {
  if (!lstatSync(path).isFile()) throw Error('Expected regular file: ' + path)
  const fd = openSync(path, constants.O_RDONLY | (constants.O_NOFOLLOW ?? 0))
  try {
    const stat = fstatSync(fd)
    if (!stat.isFile() || stat.size > limit) throw Error('Unsupported type or size: ' + path)
    const bytes = readFileSync(fd)
    if (bytes.length !== stat.size) throw Error('File changed size during scan: ' + path)
    if (bytes.includes(0)) throw Error('Binary input: ' + path)
    return utf8.decode(bytes)
  } finally {
    closeSync(fd)
  }
}

function target(root, name) {
  let path = root
  const parts = name.split('/')
  for (const [i, part] of parts.entries()) {
    if (!part || part === '.' || part === '..' || /^\.git[. ]*$/i.test(part) ||
        /[\\:\x00-\x1f\x7f]/.test(part) || (process.platform === 'win32' && /[ .]$/.test(part))) {
      throw Error('Unsafe path component')
    }
    path = join(path, part)
    const stat = lstatSync(path, { throwIfNoEntry: false })
    if (!stat) return undefined
    if (stat.isSymbolicLink()) throw Error('Refusing symbolic link: ' + name)
    if (i + 1 < parts.length && !stat.isDirectory()) throw Error('Expected directory: ' + part)
  }
  return path
}

function decode(response) {
  const value = JSON.parse(response)
  if (!Array.isArray(value)) throw Error(value.error)
  return value
}

function scan(patch, directory) {
  const root = realpathSync(directory)
  if (!lstatSync(root).isDirectory()) throw Error('Invalid working directory')
  const names = decode(paths(patch))
  if (names.length > 1024) throw Error('More than 1024 files in patch')
  const files = Object.create(null)
  let remaining = 16 * MiB
  for (const name of names) {
    const path = target(root, name)
    if (!path) continue
    files[name] = readText(path, Math.min(4 * MiB, remaining))
    remaining -= Buffer.byteLength(files[name])
  }
  return decode(audit(patch, JSON.stringify(files)))
}

function run() {
  const { values, positionals } = parseArgs({
    allowPositionals: true,
    options: { json: { type: 'boolean' }, help: { type: 'boolean', short: 'h' } }
  })
  if (values.help) return console.log(usage)
  if (positionals.length < 1 || positionals.length > 2) throw Error(usage)
  const [file, dir = '.'] = positionals
  const report = scan(readText(resolve(file), 2 * MiB), dir)
  if (values.json) console.log(JSON.stringify(report, null, 2))
  for (const { path, kind, findings } of report) {
    if (!values.json) console.log(kind + ' ' + JSON.stringify(path))
    for (const f of findings) {
      if (f.state !== 'ready') process.exitCode = 1
      if (!values.json) {
        const at = f.line == null ? '' : ' at line ' + f.line
        const header = '@@ -' + f.from_line + ' +' + f.to_line + ' @@'
        console.log('  %s  %s%s  (old %d, new %d)', header, f.state, at, f.old_hits, f.new_hits)
      }
    }
  }
}

try {
  run()
} catch (err) {
  console.error('hunklens: ' + JSON.stringify(err.message))
  process.exitCode = 2
}
