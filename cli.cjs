// One request per JSON line. Run moon build --target js --release first.
const api = require('./_build/js/release/build/bridge/bridge.js')
const input = require('node:readline').createInterface({input:process.stdin, crlfDelay:Infinity})
const flags = process.argv.slice(2)
const strict = flags.includes('--tree-domain')
if (strict) flags.splice(flags.indexOf('--tree-domain'), 1)
const flag = flags[0]
const tree = flag === '--check-tree'
const inventory = tree || flag === '--manifest' || flag === '--check-manifest'
if (flags.length > 1 || strict && inventory || flags.length && !inventory && !['--check','--no-expand'].includes(flag)) {
  console.error("usage: node cli.cjs [--tree-domain] [--check|--no-expand] or node cli.cjs --manifest|--check-manifest|--check-tree"); process.exit(2)
}
const analyze = tree ? api.tree : inventory ? api.manifest : strict ? api.compare_tree : api.run
let seen = false
input.on('line', line => {
  if (!line.trim()) return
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
})
input.on('close',()=>{if (!seen) process.exitCode = 2})
