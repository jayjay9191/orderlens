// One request per JSON line. Run moon build --target js --release first.
const api = require('./_build/js/release/build/bridge/bridge.js')
const input = require('node:readline').createInterface({input:process.stdin, crlfDelay:Infinity})
const flag = process.argv[2]
if (process.argv.length !== 2 && (process.argv.length !== 3 || flag !== '--check')) {
  console.error("usage: node cli.cjs [--check]"); process.exit(2)
}
let seen = false
input.on('line', line => {
  if (!line.trim()) return
  seen = true
  const output = api.run(line)
  console.log(output)
  const verdict = JSON.parse(output)?.status
  if (!verdict || verdict === 'invalid' || verdict === 'limit') process.exitCode = 2
  else if (flag && verdict.startsWith('different') && !process.exitCode) process.exitCode = 1
})
input.on('close',()=>{if (!seen) process.exitCode = 2})
