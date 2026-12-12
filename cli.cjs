// One request per JSON line. Run moon build --target js --release first.
const api = require('./_build/js/release/build/bridge/bridge.js')
const input = require('node:readline').createInterface({input:process.stdin, crlfDelay:Infinity})
const flag = process.argv[2]
const tree = flag === '--check-tree'
const inventory = tree || flag === '--manifest' || flag === '--check-manifest'
if (process.argv.length !== 2 && (process.argv.length !== 3 || !inventory && !['--check','--no-expand'].includes(flag))) {
  console.error("usage: node cli.cjs [--check|--no-expand|--manifest|--check-manifest|--check-tree]"); process.exit(2)
}
let seen = false
input.on('line', line => {
  if (!line.trim()) return
  seen = true
  const output = tree ? api.tree(line) : inventory ? api.manifest(line) : api.run(line)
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
