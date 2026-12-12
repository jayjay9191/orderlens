// Repeatable end-to-end JS bridge timing, including JSON decoding and output.
const assert = require('node:assert/strict')
const {performance} = require('node:perf_hooks')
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
