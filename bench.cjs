// Repeatable end-to-end JS bridge timing, including JSON decoding and output.
const assert = require('node:assert/strict')
const {performance} = require('node:perf_hooks')
// Keep each engine and rule count in its own process so maxRSS values
// do not inherit allocations from a previous case.
if (process.argv[2] === '--fragments') {
  const {execFileSync} = require('node:child_process')
  const engines = [['current', require.resolve('./_build/js/release/build/bridge/bridge.js')]]
  if (process.argv[3]) engines.unshift(['prior', require('node:path').resolve(process.argv[3])])
  for (const n of [2, 4, 8, 10]) {
    let reference
    for (const [name, file] of engines) {
      const row = execFileSync(process.execPath, [__filename, '--sample', file, String(n)])
      const result = JSON.parse(row)
      if (name === 'current') assert.equal(result.status, 'different')
      if (reference && reference.status === 'different') assert.deepEqual(result.report, reference)
      reference = result.report
      delete result.report
      console.log(JSON.stringify({name, ...result}))
    }
  }
  return
}
if (process.argv[2] === '--sample') {
  const api = require(process.argv[3])
  const n = Number(process.argv[4])
  const rules = Array.from({length:n}, (_, i) =>
    (i % 2 ? '-' : '+') + '**' + String.fromCharCode(97 + 2*i) +
    '?'.repeat(16) + String.fromCharCode(98 + 2*i) + '**')
  rules[0] = rules[0].replace('**', '')
  rules[1] = '-**' + rules[0].slice(1)
  const input = JSON.stringify({before:rules, after:rules.slice().reverse()})
  const times = []
  let report
  for (let i=0; i<14; i++) {
    const start = performance.now()
    const output = api.compare_tree(input)
    const elapsed = performance.now() - start
    report = JSON.parse(output)
    if (report.status === 'different') {
      assert.equal(report.removed.length, 18)
      if (n <= 8) assert.equal(report.basis.length, 3 * 2 ** (n-2) - 1)
    } else assert.equal(report.status, 'limit')
    if (i >= 3) times.push(elapsed)
  }
  console.log(JSON.stringify({node:process.version, n, report, status:report.status, states:report.states,
    medianMs:+times.sort((a,b)=>a-b)[5].toFixed(2), peakRSSKiB:process.resourceUsage().maxRSS}))
  return
}
const current = require('./_build/js/release/build/bridge/bridge.js')
const prior = process.argv[2] && require(require('node:path').resolve(process.argv[2]))
const before = Array.from({length:30},(_,i)=>'+**/'+i+'/*.mbt')
const tests = {
  shared: i=>'project/long/hierarchical/prefix/packages/17/module'+i+'.mbt',
  mixed: i=>(i*7919%16001)+'/lib/'+(i%30)+'/main.mbt'
}
for(const [name,path] of Object.entries(tests)){
  const paths = Array.from({length:16000},(_,i)=>path(i))
  const request = JSON.stringify({before,after:[],paths})
  const expected = Array(30).fill(0)
  for(let i=0;i<paths.length;i++) expected[name==='shared'?17:i%30]++
  const engines = prior ? [prior,current] : [current]
  const times = engines.map(()=>[])
  for(let i=0;i<14;i++){
    for(let j=0;j<engines.length;j++){
      const k=(i+j)%engines.length
      const start = performance.now()
      const response = engines[k].manifest(request)
      const ms = performance.now()-start
      const r=JSON.parse(response)
      assert.deepEqual(r.removed,paths)
      assert.deepEqual(r.deletion_counts_before,expected)
      if(i>=3) times[k].push(ms)
    }
  }
  const median = times.map(xs=>xs.sort((a,b)=>a-b)[5].toFixed(2))
  console.log(process.version,name,paths.length,'paths, median ms:',median.join(' -> '))
}
