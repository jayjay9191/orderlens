// One request per JSON line. Run moon build --target js --release first.
const api = require('./_build/js/release/build/bridge/bridge.js')
const input = require('node:readline').createInterface({input:process.stdin, crlfDelay:Infinity})
const flag = process.argv[2]
if (process.argv.length !== 2 && (process.argv.length !== 3 || !['--check','--no-expand','--manifest'].includes(flag))) {
  console.error("usage: node cli.cjs [--check|--no-expand|--manifest]"); process.exit(2)
}
let seen = false
input.on('line', line => {
  if (!line.trim()) return
  seen = true
  const output = flag === '--manifest' ? api.manifest(line) : api.run(line)
  console.log(output)
  if (flag === '--manifest') {
    if (output === 'null') process.exitCode = 2
    return
  }
  const report = JSON.parse(output)
  const verdict = report?.status
  const expansionOnly = flag === '--no-expand'
  const unknown = expansionOnly && verdict === 'different_partial' && !report.added
  if (!verdict || verdict === 'invalid' || verdict === 'limit' || unknown) process.exitCode = 2
  else if (flag && !process.exitCode && (expansionOnly ? report.added : verdict.startsWith('different'))) process.exitCode = 1
})
input.on('close',()=>{if (!seen) process.exitCode = 2})
