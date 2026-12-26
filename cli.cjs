// One request per JSON line. Run moon build --target js --release first.
const api = require('./_build/js/release/build/bridge/bridge.js')
const flags = process.argv.slice(2)
const strict = flags.includes('--tree-domain')
if (strict) flags.splice(flags.indexOf('--tree-domain'), 1)
const flag = flags[0]
const tree = flag === '--check-tree'
const ignore = flag === '--gitignore'
const inventory = ignore || tree || flag === '--manifest' || flag === '--check-manifest'
if (flags.length > 1 || strict && inventory || flags.length && !inventory && !['--check','--no-expand'].includes(flag)) {
  console.error("usage: node cli.cjs [--tree-domain] [--check|--no-expand] or node cli.cjs --manifest|--check-manifest|--check-tree|--gitignore"); process.exit(2)
}
const analyze = ignore ? api.gitignore : tree ? api.tree : inventory ? api.manifest : strict ? api.compare_tree : api.run
let seen = false, firstLine = true
function checkLine(line) {
  if (firstLine) line = line.replace(/^\uFEFF/, '')
  firstLine = false
  if (/^[ \t\r]*$/.test(line)) return
  seen = true
  const output = analyze(line)
  console.log(output)
  const report = JSON.parse(output)
  if (inventory) {
    if (!report || report.error) process.exitCode = 2
    else if (tree || flag === '--check-manifest') {
      if (report.added.length || report.removed.length) process.exitCode ||= 1
      else if (!report.unchanged) process.exitCode = 2
    }
    return
  }
  const verdict = report?.status
  const expansionOnly = flag === '--no-expand'
  const unknown = expansionOnly && verdict === 'different_partial' && !report.added
  if (!verdict || verdict === 'invalid' || verdict === 'limit' || unknown) process.exitCode = 2
  else if (flag && !process.exitCode && (expansionOnly ? report.added : verdict.startsWith('different'))) process.exitCode = 1
}

// Split raw bytes on LF, then decode each record strictly. A bad line
// must not corrupt the next request or disappear inside a Git comment.
const decoder = new TextDecoder('utf-8', {fatal:true, ignoreBOM:true})
let pieces = []
function finishLine(bytes) {
  if (pieces.length) {
    pieces.push(bytes)
    bytes = Buffer.concat(pieces)
    pieces = []
  }
  let line
  try { line = decoder.decode(bytes) }
  catch {
    seen = true
    firstLine = false
    console.log('null')
    process.exitCode = 2
    return
  }
  checkLine(line)
}
process.stdin.on('data', chunk => {
  let start = 0
  for (;;) {
    const end = chunk.indexOf(10, start)
    if (end < 0) break
    finishLine(chunk.subarray(start,end))
    start = end + 1
  }
  if (start < chunk.length) pieces.push(chunk.subarray(start))
}).on('end', () => {
  if (pieces.length) finishLine(Buffer.alloc(0))
  if (!seen) process.exitCode = 2
})
