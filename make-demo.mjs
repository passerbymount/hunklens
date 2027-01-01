import { readFileSync, writeFileSync } from 'node:fs'

const read = name => readFileSync(new URL(name, import.meta.url), 'utf8')
const engine = read('_build/js/debug/build/hunklens.js').replace(/^\/\/# sourceMappingURL=.*$/m, '')
const embedded = Buffer.from(engine).toString('base64')
const sample = JSON.stringify({ patch: read('sample.patch'), source: read('settings.txt') })
const html = read('playground.html')
  .replace('ENGINE_BASE64', embedded)
  .replace('SAMPLE_DATA', () => sample.replaceAll('<', '\\u003c'))
writeFileSync(new URL('hunklens-demo.html', import.meta.url), html)
