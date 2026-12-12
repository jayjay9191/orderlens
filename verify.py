"""Independent full-match regex oracle. Run from this repo after the JS build."""
from itertools import product
import json, random, re, subprocess, sys, tempfile, zipfile
from pathlib import Path

rng = random.Random(202612)
patterns = ["a", "b", "*", "**", "?", "a*", "*b", "a?b", "a/**", "**/a",
            "*/?", "a/**/b", "*a*", "**b*", "?*/b", "a?/*", "a/b", "a/*/a"]
def rules():
    return [rng.choice("+-")+rng.choice(patterns) for _ in range(rng.randrange(5))]

def compile_rule(rule):
    pieces = re.findall(r"\*\*|.", rule[1:])
    body = "".join({"**":".*", "*":"[^/]*", "?":"[^/]"}.get(x, re.escape(x)) for x in pieces)
    return re.compile(body).fullmatch

def decide(filters, path):
    for i, (action, matches) in enumerate(filters):
        if matches(path):
            return i, action
    return -1, False

cases = [dict(before=rules(), after=rules()) for _ in range(600)]
paths = ["".join(t) for n in range(1,7) for t in product("abc/", repeat=n)
         if t[0] != "/" and t[-1] != "/" and "//" not in "".join(t)]
rows = subprocess.run(["node","cli.cjs"], input="".join(json.dumps(c)+"\n" for c in cases),
                      text=True, capture_output=True, check=True).stdout.splitlines()
assert len(rows) == len(cases)
rechecks = []
def check_cover(report):
    # Independent optimum: try every subset, without using matching.
    from itertools import combinations
    edges = [(c["before"],c["after"]) for c in report["changes"]]
    def vertices(ids):
        return {(side,rule) for i in ids for side,rule in enumerate(edges[i])}
    all_ids = range(len(edges))
    target = vertices(all_ids)
    chosen = report["cover"]
    assert chosen == sorted(set(chosen)) and all(i in all_ids for i in chosen)
    assert vertices(chosen) == target, (edges,chosen)
    if chosen:
        assert not any(vertices(ids)==target for ids in combinations(all_ids,len(chosen)-1)), (edges,chosen)

for case, raw in zip(cases,rows):
    r = json.loads(raw)
    a,b = [[(s[0]=="+",compile_rule(s)) for s in case[key]] for key in ["before","after"]]
    check_cover(r)
    changes = {(c["before"],c["after"]): c["path"] for c in r["changes"]}
    assert len(changes) == len(r["changes"])
    for c in r["changes"]:
        assert decide(a,c["path"]) == (c["before"], not c["included"])
        assert decide(b,c["path"]) == (c["after"], c["included"])
    witness = r["witness"]
    assert r["status"] == ("different" if witness else "equivalent"), (case,r)
    for key, target in [("added", (False, True)), ("removed", (True, False))]:
        if r[key]:
            assert (decide(a,r[key])[1],decide(b,r[key])[1]) == target
    if witness:
        assert decide(a,witness) == (r["before"],r["before_included"])
        assert decide(b,witness) == (r["after"],r["after_included"])
        assert r["before_included"] != r["after_included"]
    for key,filters in [("before",a),("after",b)]:
        proof = r["keep_"+key]
        assert len(proof) == len(filters)
        reduced_rules = [rule for rule,x in zip(case[key],proof) if x]
        rechecks.append(json.dumps(dict(before=case[key],after=reduced_rules)))
        deletion = r["deletion_"+key]
        assert len(deletion)==len(filters)
        for idx,x in enumerate(deletion):
            if x:
                assert decide(filters,x)[0]==idx
                assert decide(filters,x)[1]!=decide(filters[:idx]+filters[idx+1:],x)[1]
        examples = r["examples_"+key]
        assert len(examples)==len(filters)
        assert [i for i,x in enumerate(examples) if not x] == r["shadow_"+key]
        for i,x in enumerate(examples):
            if x: assert decide(filters,x)[0]==i
    for path in paths:
        i,left = decide(a,path)
        j,right = decide(b,path)
        for side,filters,winner,action in [("before",a,i,left),("after",b,j,right)]:
            if winner<0: continue
            if decide(filters[:winner]+filters[winner+1:],path)[1]!=action:
                assert 0<len(r["deletion_"+side][winner])<=len(path),(case,r,path)
            for k in range(winner+1,len(filters)):
                if filters[k][1](path):
                    assert winner in r["blockers_"+side][k],(case,r,path)
        if left != right:
            assert len(changes[i,j]) <= len(path)
            direction = r["added" if right else "removed"]
            assert direction and witness and len(path)>=len(direction)>=len(witness), (case,r,path)
        for k,key in [(i,"examples_before"),(j,"examples_after")]:
            if k>=0: assert 0<len(r[key][k])<=len(path), (case,r,path)
replayed = subprocess.run(["node","cli.cjs","--check"],input="\n".join(rechecks),
                          text=True,capture_output=True,check=True).stdout.splitlines()
assert len(replayed)==len(rechecks)
for line in replayed:
    report=json.loads(line)
    assert report["status"]=="equivalent" and all(report["deletion_after"]),report
print("PASS",len(replayed),"unbounded glob comparisons after joint reduction")
print(f"PASS {len(rows)} pairs x {len(paths)} paths = {len(rows)*len(paths)} path comparisons")
for data,code in [('{"before":[],"after":[]}',0),('{"before":["+*"],"after":[]}',1),
                  ('{"before":["+***"],"after":[]}',2),('{"before":[],"before":[],"after":[]}',2),('',2)]:
    check = subprocess.run(["node","cli.cjs","--check"],input=data,text=True,capture_output=True)
    assert check.returncode==code, (data,check)
print("PASS 5 CLI exit-code checks")

sample = json.loads(open("example.jsonl").read())
for args, data in [([],dict(sample,typo=True)),(["--check","extra"], sample),([], {})]:
    result = subprocess.run(["node","cli.cjs",*args],input=json.dumps(data),text=True,capture_output=True)
    assert result.returncode==2, (args,result)
print("PASS strict schema and arguments")

filters = [f"+**/{i}/*.mbt" for i in range(30)]
files = [f"project/long/hierarchical/prefix/packages/17/module{i}.mbt" for i in range(16000)]
test = subprocess.run(["node","cli.cjs","--manifest"],input=json.dumps(dict(before=filters,after=[],paths=files)),
                      text=True,capture_output=True,check=True)
assert json.loads(test.stdout)==dict(added=[],removed=files,unchanged=0,
    changed_counts=[[16000 if i==18 else 0] for i in range(31)],
    deletion_counts_before=[16000 if i==17 else 0 for i in range(30)],deletion_counts_after=[])
print("PASS shared prefixes, 16000 files and 30 filters")

for paths in [["a","a//b"],["/root"],["file name"],["a/"],["ok","x"*4097]]:
    job = subprocess.run(["node","cli.cjs","--manifest"],text=True, capture_output=True,
                         input=json.dumps(dict(before=[],after=[],paths=paths)))
    assert job.returncode==2 and job.stdout.strip()=="null"
print("PASS manifest errors never return partial inventories")

# Exact finite model: literals a/b and one-character wildcards, length <= 3.
# 'c' represents every other segment character. Only zero/one slash is possible.
universe = ["".join(x) for n in range(1,4) for x in product("abc/", repeat=n)
            if x[0]!="/" and x[-1]!="/"]
tiny = list(product(["+?","-a","+a","+a?","-??","-?/b","+?/?","+a/b","-/a"],repeat=3))
data = "".join(json.dumps(dict(before=t,after=t[::-1]))+"\n" for t in tiny)
rows = subprocess.run(["node","cli.cjs"],input=data,text=True,capture_output=True,check=True).stdout.splitlines()
assert len(rows)==len(tiny)
for t,line in zip(tiny,rows):
    r = json.loads(line)
    forward = [(rule[0]=="+",compile_rule(rule)) for rule in t]
    reverse = forward[::-1]
    expected = {}
    for path in universe:  # all match classes, in increasing length
        i,old = decide(forward,path)
        j,new = decide(reverse,path)
        if old != new:
            expected.setdefault((i,j), (len(path),new))
    actual = {(c["before"],c["after"]):(len(c["path"]),c["included"]) for c in r["changes"]}
    assert actual == expected and len(actual)==len(r["changes"]), (t,actual,expected)
    check_cover(r)
    for side,seq in [("before",t),("after",t[::-1])]:
        filters = [(rule[0]=="+",compile_rule(rule)) for rule in seq]
        # Independent greedy oracle: remove an entire row and replay every
        # path, without the automaton, buckets or suffix optimization.
        retained = list(range(len(filters)))
        for k in reversed(range(len(filters))):
            trial = [filters[j] for j in retained if j != k]
            if all(decide(filters,x)[1] == decide(trial,x)[1] for x in universe):
                retained.remove(k)
        proof = r["keep_"+side]
        assert [j for j,x in enumerate(proof) if x] == retained, (seq,proof)
        final = [filters[j] for j in retained]
        for j,k in enumerate(retained):
            reduced = final[:j]+final[j+1:]
            flips = [x for x in universe if decide(final,x)[1]!=decide(reduced,x)[1]]
            assert proof[k] in flips and len(proof[k]) == min(map(len,flips)),(seq,proof)
        for k,(_,matches) in enumerate(filters):
            reduced = filters[:k]+filters[k+1:]
            blockers = sorted({decide(filters,x)[0] for x in universe if matches(x)}-{k})
            flips = [x for x in universe if decide(filters,x)[1]!=decide(reduced,x)[1]]
            assert r["blockers_"+side][k]==blockers,(seq,k,r)
            assert len(r["deletion_"+side][k])==min(map(len,flips),default=0),(seq,k,r)
# Realize every 3 x 3 graph through ordinary glob rules. Earlier exact
# includes cancel precisely the edges absent from the graph.
letters = "abc"
old_rules = ["+"+x+"?" for x in letters]
graphs = []
for mask in range(512):
    absent = ["+"+x+y for k,(x,y) in enumerate(product(letters,repeat=2)) if not mask >> k & 1]
    new = absent + ["-?"+y for y in letters] + old_rules
    graphs.append(json.dumps(dict(before=old_rules,after=new)))
result = subprocess.run(["node","cli.cjs"],input="\n".join(graphs),text=True,
                        capture_output=True,check=True).stdout.splitlines()
assert len(result)==len(graphs)
for mask,line in enumerate(result):
    report = json.loads(line)
    assert {c["path"] for c in report["changes"]} == {
        x+y for k,(x,y) in enumerate(product(letters,repeat=2)) if mask >> k & 1}
    check_cover(report)
print("PASS",len(tiny)+len(cases)+len(graphs),"minimum covers vs subset enumeration")
print("PASS",len(tiny),"complete rule-pair maps and shortest lengths")
print("PASS",len(tiny)*2,"joint reductions and shortest retained witnesses")
print("PASS exact finite model", len(tiny)*2*3, "single-rule deletions and blocker sets")

# A contraction alone passes. An incomplete contraction cannot prove safety.
wide = ["+**a"+"?"*14]
for old,new,code in [(["+**"],["+src/**"],0),([],[],0),(["+x"],["+y"],1),
                     (wide,[],2),([],wide,1),(["+***"],[],2)]:
    data = json.dumps(dict(before=old,after=new))
    p = subprocess.run(["node","cli.cjs","--no-expand"],input=data,text=True,capture_output=True)
    assert p.returncode==code,(data,p)
for rows in [("{}",'{"before":[],"after":["+a"]}'),('{"before":[],"after":["+a"]}',"{}")]:
    p=subprocess.run(["node","cli.cjs","--no-expand"],input="\n".join(rows),text=True,capture_output=True)
    assert p.returncode==2
print("PASS 8 no-expansion CI checks including both cutoffs and mixed batches")

# Inventory gates fail on any change. An empty list is not a passing check.
stable = json.dumps(dict(before=["+a"],after=["+**"],paths=["a"]))
change = json.dumps(dict(before=["+a"],after=["+**"],paths=["b"]))
empty = json.dumps(dict(before=[],after=[],paths=[]))
for rows,expected in [([stable],0),([change],1),([empty],2),([empty,change],2),
                      ([change,"{}"],2),([],2)]:
    job = subprocess.run(["node","cli.cjs","--check-manifest"],
                         input="\n".join(rows),text=True,capture_output=True)
    assert job.returncode==expected,(job,expected)
with tempfile.TemporaryDirectory() as tmp:
    z = Path(tmp)/"candidate.zip"
    for names,expected in [(["demo/index.html"],0),(["demo/index.html","demo/debug.log"],1),
                           ([],2),(["./main.mbt"],2),(["a b.mbt"],2)]:
        with zipfile.ZipFile(z,"w") as package:
            for name in names:
                package.writestr(name,b"example")
        job = subprocess.run([sys.executable,"check_zip.py","release.rules",str(z)],
                             text=True,capture_output=True)
        assert job.returncode==expected,(job,expected)
        if expected==1: assert json.loads(job.stdout)["unexpected"]==["demo/debug.log"]
print("PASS 6 inventory exits and 5 ZIPs including a deliberately added debug file")
