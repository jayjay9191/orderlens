"""Independent full-match regex oracle. Run from this repo after the JS build."""
from itertools import product
import json, random, re, stat, subprocess, sys, tempfile, zipfile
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
                  ('{"before":["+***"],"after":[]}',2),('{"before":[],"before":[],"after":[]}',2),('',2),
                  ('\ufeff{"before":[],"after":[]}',0),('{"before":[],"after":[]}\n\u00a0',2),
                  ('{"before":[],"after":[]}\u2028{"before":[],"after":[]}',2)]:
    check = subprocess.run(["node","cli.cjs","--check"],input=data,encoding="utf-8",capture_output=True)
    assert check.returncode==code, (data,check)
print("PASS 8 CLI exit-code checks")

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

# Independent suffix oracle. The same names under a different directory
# should still complete when an unrelated rule makes reversal expensive.
names_rng = random.Random(1217)
names = ["".join(names_rng.choices("ab", k=52)) + ".zip" for _ in range(8500)]
assert len(set(names)) == len(names)
for directory in ("src/", "other/"):
    files = [directory + name for name in names]
    rules = ["+src/**b" + "?" * 20 + ".zip"]
    if directory == "other/":
        rules.append("+" + "?" * 19 + "b**")
    wanted = [f for f in files if f.startswith("src/") and f[-25] == "b"]
    job = subprocess.run(["node", "cli.cjs", "--check-tree"], text=True, capture_output=True,
                         input=json.dumps(dict(before=[], after=rules, paths=files)))
    report = json.loads(job.stdout)
    assert job.returncode == int(bool(wanted)) and report["added"] == wanted
    assert report["unchanged"] == len(files) - len(wanted) and not report["removed"]
    assert report["deletion_counts_after"] == [len(wanted)] + [0] * (len(rules) - 1)
print("PASS 8500 shared suffixes and 8500 prefix rejections")

for paths in [["a","a//b"],["/root"],["file name"],["a/"],["ok","x"*4097]]:
    job = subprocess.run(["node","cli.cjs","--manifest"],text=True, capture_output=True,
                         input=json.dumps(dict(before=[],after=[],paths=paths)))
    assert job.returncode==2 and job.stdout.strip()=="null"
print("PASS manifest errors never return partial inventories")

# Independent optimizer. A bit represents one path. Prepending a rule
# to each suffix overrides exactly its matched bits (first-match semantics).
# Enumerate all 2**n subsequences, including the empty one, with no pruning.
def check_optimum(report, side, filters, samples):
    outcomes = [0]
    for include, matches in reversed(filters):
        hit = sum(1 << i for i,x in enumerate(samples) if matches(x))
        outcomes += [(tail | hit) if include else (tail & ~hit) for tail in outcomes]
    proof = report["keep_"+side]
    assert len(proof) == len(filters) and report["optimal_"+side] is True,report
    retained = [i for i,x in enumerate(proof) if x]
    chosen = sum(1 << (len(filters)-1-i) for i in retained)
    best = min(i.bit_count() for i,result in enumerate(outcomes) if result == outcomes[-1])
    assert outcomes[chosen] == outcomes[-1] and len(retained) == best,(best,proof)
    return retained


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
    # Independent mask classes include even the non-winning matches.
    predicates = [compile_rule(rule) for rule in t]
    def signature(x):
        return tuple(i for i,match in enumerate(predicates) if match(x))
    shortest = {}
    for x in universe:
        if signature(x):
            shortest.setdefault(signature(x),len(x))
    assert len(r["basis"]) == len(shortest)
    assert {signature(x):len(x) for x in r["basis"]} == shortest
    forward = [(rule[0]=="+",compile_rule(rule)) for rule in t]
    reverse = forward[::-1]
    # Check each deletion with the independent matcher, including earlier
    # newly exposed matches. Enumerate all 8 subsequences for this small domain.
    repair = r["rollback"]
    dropped = set()
    assert len(repair["forced"]) == len(repair["witnesses"])
    for j,x in zip(repair["forced"],repair["witnesses"]):
        assert j not in dropped and all(k < j for k in dropped)
        assert reverse[j][1](x) and reverse[j][0] != decide(forward,x)[1]
        assert not any(reverse[k][1](x) for k in range(j) if k not in dropped)
        dropped.add(j)
    solutions = []
    for bits in product([False,True],repeat=3):
        kept = [rule for rule,take in zip(reverse,bits) if take]
        if all(decide(kept,x)[1]==decide(forward,x)[1] for x in universe):
            solutions.append({i for i,yes in enumerate(bits) if not yes})
    gap = repair["uncovered"]
    if gap:
        assert not solutions and decide(forward,gap)[1]
        assert not any(match(gap) for i,(_,match) in enumerate(reverse) if i not in dropped)
    else:
        assert dropped in solutions and all(dropped <= s for s in solutions)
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
        retained = check_optimum(r,side,filters,universe)
        proof = r["keep_"+side]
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
# Longer finite lists include exclusions, overlaps, empty languages and ties.
model_rng = random.Random(4619)
pool = [sign+p for sign in "+-" for p in ("?", "a", "b", "a?", "?a", "??", "a/b",
                                          "a/?", "?/b", "?/?", "b??", "???", "/a")]
longer = [model_rng.choices(pool,k=n) for n in range(4,11) for _ in range(24)]
data = "\n".join(json.dumps(dict(before=t,after=t[::-1])) for t in longer)
rows = subprocess.run(["node","cli.cjs"],input=data,text=True,capture_output=True,check=True).stdout.splitlines()
assert len(rows)==len(longer)
for t,line in zip(longer,rows):
    report = json.loads(line)
    filters = [(rule[0]=="+",compile_rule(rule)) for rule in t]
    check_optimum(report,"before",filters,universe)
    check_optimum(report,"after",filters[::-1],universe)
print("PASS",2*(len(tiny)+len(longer)),"optimal subsequences vs exhaustive finite models")

# Seven concrete paths give a lower bound over all 256 subsequences.
# The CLI separately checks that a five-rule solution works on all paths.
release = ["+src/generated/public.mbt","-src/generated/**","-src/**_test.mbt",
           "+src/*.mbt","+src/*/*.mbt","+src/*/*/**.mbt","+src/**.mbt","+LICENSE"]
examples = ["src/generated/public.mbt","src/generated/private.mbt","src/a_test.mbt",
            "src/main.mbt","src/parser/ast.mbt","src/net/http/parse.mbt","LICENSE"]
keep = [0,1,2,6,7]
request = dict(before=release,after=[release[i] for i in keep])
result = subprocess.run(["node","cli.cjs","--check"],input=json.dumps(request),
                        text=True,capture_output=True,check=True)
report = json.loads(result.stdout)
filters = [(rule[0]=="+",compile_rule(rule)) for rule in release]
assert report["status"] == "equivalent"
assert check_optimum(report,"before",filters,examples) == keep
print("PASS 8 to 5 release rules, including the originally shadowed recursive glob")

# Check a fixed representative suite against fresh automata. Only actions,
# order and presence change. No edit introduces a new glob.
mutants = [[r for i,r in enumerate(release) if bits >> i & 1] for bits in range(256)]
for i,rule in enumerate(release):
    flipped = ("-" if rule[0]=="+" else "+")+rule[1:]
    mutants.append(release[:i]+[flipped]+release[i+1:])
    for j in range(i):
        swapped = release.copy()
        swapped[i],swapped[j] = swapped[j],swapped[i]
        mutants.append(swapped)
requests = [dict(before=release,after=m) for m in mutants]
def batch(opts,requests):
    data = '\n'.join(map(json.dumps,requests))
    result = subprocess.run(["node","cli.cjs",*opts],input=data,text=True,capture_output=True,check=True)
    rows = list(map(json.loads,result.stdout.splitlines()))
    assert len(rows)==len(requests)
    return rows
exact = batch([],requests)
suite = report["basis"]
replay = batch(["--manifest"],[dict(req,paths=suite) for req in requests])
old = [x for x in report["examples_before"] if x]
changed = missed = 0
for req,target,seen in zip(requests,exact,replay):
    assert target["status"] in ("equivalent","different")
    new = [(rule[0]=="+",compile_rule(rule)) for rule in req["after"]]
    def differs(x):
        return decide(filters,x)[1]!=decide(new,x)[1]
    assert [x for x in suite if differs(x)] == [x for x in suite if x in seen["added"]+seen["removed"]]
    assert bool(seen["added"] or seen["removed"]) == (target["status"]=="different")
    if target["status"]=="different":
        changed += 1
        missed += not any(map(differs,old))
print("PASS",len(suite),"paths vs",len(requests),"mutations;",changed,"changes;",
      missed,"missed by winner-only examples")


# Each distinct prefix needs a positive rule and LICENSE is separate.
# The last rule also exercises bit 63 in the unsigned mask.
prefixes = "0123456789abcdefghijk"
dense = [r for x in prefixes for r in ("+"+x,"+"+x+"?*","+"+x+"*")]+["+LICENSE"]
plan, = batch([], [dict(before=dense,after=[])])
assert len(dense)==64 and plan["optimal_before"]
assert [r for r,x in zip(dense,plan["keep_before"]) if x] == ["+"+x+"*" for x in prefixes]+["+LICENSE"]
print("PASS 64 rules to 22 independently required prefixes")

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
print("PASS",len(tiny),"rollback proofs vs exhaustive deletion, complete rule-pair maps and shortest lengths")
print("PASS",len(tiny)*2,"joint reductions and shortest retained witnesses")
print("PASS exact finite model", len(tiny)*2*3, "single-rule deletions and blocker sets")

# A contraction alone passes. An incomplete contraction cannot prove safety.
suffix = ["+**a"+"?"*14]
opposed_pair = suffix + ["+"+"?"*14+"b**"]
# A fixed extra row forces the general search for this competing group.
single = ["+**a"+"?"*14+"b**"]
pair = single + ["+**c"+"?"*14+"d**"]
triple = pair + ["+**e"+"?"*14+"f**"]
wide = triple + ["-z"]
for old,new,code in [(["+**"],["+src/**"],0),([],[],0),(["+x"],["+y"],1),
                     (suffix,[],0),([],suffix,1),(opposed_pair,[],0),([],opposed_pair,1),
                     (opposed_pair+["+x"],[],0),([],opposed_pair+["+x"],1),
                     (single,[],0),([],single,1),(pair,[],0),([],pair,1),
                     (triple,[],0),([],triple,1),(wide,[],2),([],wide,2),
                     (wide+["+x"],[],2),([],wide+["+x"],1),(["+***"],[],2)]:
    data = json.dumps(dict(before=old,after=new))
    p = subprocess.run(["node","cli.cjs","--no-expand"],input=data,text=True,capture_output=True)
    assert p.returncode==code,(data,p)
for rows in [("{}",'{"before":[],"after":["+a"]}'),('{"before":[],"after":["+a"]}',"{}")]:
    p=subprocess.run(["node","cli.cjs","--no-expand"],input="\n".join(rows),text=True,capture_output=True)
    assert p.returncode==2
print("PASS 22 no-expansion CI checks including both cutoffs and mixed batches")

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

    # Preserve stored names exactly, even where ZipInfo rewrites separators.
    rules_file = Path(tmp)/"names.rules"
    source = Path(tmp)/"source.txt"
    source.write_text("assets/test.js\n", encoding="utf-8")
    for name,extra,expected in [(b"assets/test.js", "", 0), (b"assets\\test.js", "", 2),
                                (b"assets/test.js", "\v-*", 2), (b"assets/test.js\0x", "", 2)]:
        rules_file.write_text("+assets/**"+extra+"\n",encoding="utf-8")
        # zipfile normalizes some names on write, so use a same-size placeholder.
        stub = "x"*len(name)
        with zipfile.ZipFile(z,"w") as package:
            package.writestr(stub,b"example")
        z.write_bytes(z.read_bytes().replace(stub.encode(),name))
        job=subprocess.run([sys.executable,"check_zip.py",str(rules_file),str(z),"--source",str(source)],
                           text=True,capture_output=True)
        assert job.returncode==expected,(name,extra,job)
print("PASS 6 inventory exits and 9 ZIP cases including ambiguous names and policy delimiters")

# Independent tree oracle: enumerate ordered inputs and compare all pairs
# without sorting. A directory may be an ancestor but a file cannot.
pool = ["a", "a/", "a/b", "a/b/", "a/b/c", "a.0", "a-b", "b", "A/b", ".git/x", "../", "x//", "a/./"]
trees = list(product(pool,repeat=3))
lines = "\n".join(json.dumps(dict(before=[],after=["+**"],paths=paths)) for paths in trees)
job = subprocess.run(["node","cli.cjs","--check-tree"], input=lines,text=True,capture_output=True)
reports = list(map(json.loads,job.stdout.splitlines()))
assert job.returncode == 2 and len(reports)==len(trees)
for paths,result in zip(trees,reports):
    files=[x for x in paths if not x.endswith("/")]
    valid=bool(files) and len(set(paths))==len(paths)
    valid &= all(s not in ("",".","..") for p in paths for s in p.removesuffix("/").split("/"))
    valid &= not any(q.startswith(f+"/") for f in files for q in paths)
    if valid:
        assert result["added"]==files,(paths,result)
    else:
        assert "error" in result,(paths,result)
print("PASS",len(trees),"ordered triples vs independent file-tree oracle")

with tempfile.TemporaryDirectory() as tmp:
    z = Path(tmp)/"release.zip"
    policy = Path(tmp)/"allow.rules"
    policy.write_text("+**\n",encoding="utf-8")
    for names,expected in [(["a","a.0","a/b"],2),(["a/b/","a"],2),(["a","a/"],2),
                           (["../","a"],2),(["a/","a.0","a/b"],0)]:
        with zipfile.ZipFile(z,"w") as archive:
            for name in names:
                archive.writestr(name,b"" if name.endswith("/") else b"x")
        job=subprocess.run([sys.executable,"check_zip.py",str(policy),str(z)],capture_output=True)
        assert job.returncode==expected,(names,job)
    with zipfile.ZipFile(z,"w") as archive:
        archive.writestr("a/",b"not a directory")
        archive.writestr("a/b",b"x")
    job=subprocess.run([sys.executable,"check_zip.py",str(policy),str(z)],capture_output=True)
    assert job.returncode==2
print("PASS file-tree validation through ZIP checker")

# Independent file-domain shortest lengths. With only a and dot as literals,
# b represents every other allowed segment character. An explicit two-letter
# alphabet plus dot and slash is enough for these bounded comparisons.
strict_paths=["".join(cs) for n in range(1,7) for cs in product("ab./",repeat=n)
              if not set("".join(cs).split("/")).intersection({"",".",".."})]
atoms=[".", "..", "...", ".*", "..*", "?", "*", "**", "a", "a/.", "a/..",
       "a/.*", "*/..", "**/.", "**/.*", "*./a", "a/../a", "**/../**", "a/**"]
pairs=[dict(before=["+"+a],after=["+"+b]) for a,b in product(atoms,repeat=2)]
matches={p:{x for x in strict_paths if compile_rule("+"+p)(x)} for p in atoms}
replay=[]
for req,r in zip(pairs,batch(["--tree-domain"],pairs)):
    a,b=(matches[req[side][0][1:]] for side in ("before","after"))
    for key,expected in [("added",b-a),("removed",a-b),("witness",a^b)]:
        path=r[key]
        if expected:
            assert path in expected and len(path)==min(map(len,expected)),(req,key,path)
        else:
            assert not path or len(path)>6,(req,key,path)
    assert r["status"] in ("different","equivalent")
    for path in r["basis"]:
        replay.append(dict(**req,paths=[path]))
proc=subprocess.run(["node","cli.cjs","--check-tree"],text=True,capture_output=True,
                    input="\n".join(map(json.dumps,replay)))
assert proc.returncode==1 and len(proc.stdout.splitlines())==len(replay)
for opts in [["--tree-domain","--check-tree"],["--tree-domain","--tree-domain"]]:
    assert subprocess.run(["node","cli.cjs",*opts],input=json.dumps(pairs[0]),
                          text=True,capture_output=True).returncode==2
print("PASS",len(pairs),"file-domain comparisons and",len(replay),"single-file replays")

# Nonliteral hex digits must share a transition, even in a high-state DFA.
# The independent oracle only needs to inspect the fourteenth last digit.
masks = random.Random(20261213)
names = ["mask/" + "".join(masks.choices("0"*15+"123456789abcdef",k=52)) for _ in range(20000)]
assert len(set(names)) == len(names)
expected = [s for s in names if s[-14] == "0"]
job = subprocess.run(["node","cli.cjs","--check-tree"],text=True,capture_output=True,
                     input=json.dumps(dict(before=[],after=["+**0"+"?"*13],paths=names)))
r = json.loads(job.stdout)
assert job.returncode == 1 and r.get("added") == expected, (job.returncode,r.get("error"))
assert r["unchanged"] == len(names)-len(expected) and not r["removed"]
assert r["changed_counts"] == [[0,len(expected)]] and r["deletion_counts_after"] == [len(expected)]
print("PASS",len(names),"mask files checked by suffix position,",len(expected),"added")
# A literal in the directory must not create separate classes in the suffix.
prefix="v0123456789abcdef/"
req = dict(before=[], after=["+"+prefix+"**0"+"?"*13], paths=[prefix+s for s in names])
job = subprocess.run(["node","cli.cjs","--check-tree"],text=True,capture_output=True,
                     input=json.dumps(req))
assert job.returncode==1 and json.loads(job.stdout)["added"]==[prefix+s for s in expected]
print("PASS inactive prefix literals")
with tempfile.TemporaryDirectory() as tmp:
    z = Path(tmp)/"package.zip"
    policy,inventory = Path(tmp)/"rules",Path(tmp)/"source"
    with zipfile.ZipFile(z,"w") as archive:
        archive.writestr("src/a.mbt","")
    for f,data in [(policy,"+**"),(inventory,"src/a.mbt")]:
        f.write_text(data+"\n",encoding="utf-8-sig")
    subprocess.run([sys.executable,"check_zip.py",str(policy),str(z),"--source",str(inventory)],check=True)

    # An empty regular file is valid. Directory attributes must not fake it.
    for host, mode, dos, version, expected in [
        (3, stat.S_IFREG, 0, 20, 0), (3, 0, 0, 20, 0),
        (3, stat.S_IFLNK, 0, 20, 2), (3, stat.S_IFIFO, 0, 20, 2),
        (3, stat.S_IFSOCK, 0, 20, 2), (0, 0, 8, 20, 2),
        (3, stat.S_IFDIR, 0, 20, 2), (0, 0, 16, 20, 2),
        (3, stat.S_IFDIR, 16, 20, 2), (3, stat.S_IFREG, 16, 20, 2),
        (3, stat.S_IFREG, 0, zipfile.MAX_EXTRACT_VERSION+1, 2),
    ]:
        name = zipfile.ZipInfo("src/a.mbt")
        name.create_system = host
        name.external_attr = ((mode | 0o644) << 16) | dos
        name.extract_version = version
        with zipfile.ZipFile(z,"w") as archive:
            archive.writestr(name,b"")
        job = subprocess.run([sys.executable,"check_zip.py",str(policy),str(z),"--source",str(inventory)],
                             text=True,capture_output=True)
        assert job.returncode == expected and "Traceback" not in job.stderr, (name,job)
print("PASS ZIP types, directory attributes, empty files and unsupported versions")

with tempfile.TemporaryDirectory() as tmp:
    z, policy, source = (Path(tmp)/n for n in ["demo.zip", "rules", "source"])
    policy.write_text("+LICENSE\n", encoding="utf8")
    source.write_text("LICENSE\n", encoding="utf8")
    for old,new in [(b"LICENSE",b"READ.ME"),(b"lib/",b"foo/")]:
        with zipfile.ZipFile(z,"w",compression=zipfile.ZIP_DEFLATED) as out:
            out.writestr("lib/",b"")
            out.writestr("LICENSE",b"notice")
        for expected in (0,2):
            if expected:
                z.write_bytes(z.read_bytes().replace(old,new,1))
            for extra in [[],["--source",str(source)]]:
                p=subprocess.run([sys.executable,"check_zip.py",str(policy),str(z),*extra],capture_output=True)
                assert p.returncode==expected and b"Traceback" not in p.stderr,(old,expected,p)
print("PASS local and central ZIP names agree for files and directories")

# Opposed anchors. At any length only two character positions and whether
# the intervening gap contains a slash can affect these four predicates.
# Enumerate their product with regexes, including overlapping anchors.
def opposed_cases():
    for m,n in product([12,13,16,19], repeat=2):
        for left,right in product("ab", repeat=2):
            yield ["+*"+left+"?"*m, "-**"+left+"?"*m,
                   "+"+"?"*n+right+"*", "-"+"?"*n+right+"**"], m, n

opposed = list(opposed_cases())
requests = "".join(json.dumps(dict(before=t[:2],after=t[2:]))+"\n" for t,_,_ in opposed)
for flags in [[],["--tree-domain"]]:
    rows = subprocess.run(["node","cli.cjs",*flags],input=requests,text=True,
                          capture_output=True,check=True).stdout.splitlines()
    assert len(rows)==len(opposed)
    for line,(t,m,n) in zip(rows,opposed):
        report = json.loads(line)
        assert report["status"]=="different", (t,report["status"])
        regex = [compile_rule(rule) for rule in t]
        def mask(path):
            return tuple(i for i,p in enumerate(regex) if p(path))
        shortest = {}
        for length in range(min(m,n)+1,m+n+7):
            slots = sorted({length-m-1,n} & set(range(length)))
            # One separator suffices. Its position determines which
            # anchored spans it breaks. All other free characters are c.
            for chars in product("abc", repeat=len(slots)):
                path = ["c"]*length
                for i,c in zip(slots,chars):
                    path[i]=c
                for sep in [None,*range(1,length-1)]:
                    sample = path.copy()
                    if sep is not None:
                        sample[sep]="/"
                    bits = mask("".join(sample))
                    if bits:
                        shortest.setdefault(bits,length)
        actual = {mask(x):len(x) for x in report["basis"]}
        assert actual==shortest, (t,actual,shortest)
        assert len(report["basis"])==len(shortest)
        assert len(report["added"])==n+1 and len(report["removed"])==m+1
print("PASS 128 opposed-anchor bases vs regex enumeration in two path domains")

# For k equal-width fragments with distinct starting letters, starts must
# be distinct. Consecutive starts attain the lower bound without collisions
# because the final literal is further away than the number of rules.
for star in ("*", "**"):
    for count in (3, 4, 6, 8):
        group = ["+"+star+chr(97+2*i)+"?"*16+chr(98+2*i)+star for i in range(count)]
        # Pin the first and last starts in the second family. The same
        # shortest lengths remain attainable by ordering these starts first/last.
        pinned = group.copy()
        pinned[0] = "+" + group[0][1+len(star):]
        pinned[1] = group[1][:-len(star)]
        for group in (group, pinned):
            predicates = [compile_rule(v) for v in group]
            expected = {mask:17+bin(mask).count("1") for mask in range(1,1<<count)}
            for opts in ([],["--tree-domain"]):
                job = subprocess.run(["node","cli.cjs",*opts], input=json.dumps(
                    dict(before=group,after=group[::-1])),capture_output=True,text=True,check=True)
                result = json.loads(job.stdout)
                assert result["status"]=="equivalent" and len(result["basis"])==len(expected)
                measured = {sum(1<<i for i,f in enumerate(predicates) if f(path)):len(path)
                            for path in result["basis"]}
                assert measured==expected, (star,count,opts)
print("PASS 32 floating and anchored multi-fragment bases and shortest lengths vs independent regex masks")

# Only one pinned row can match. Each may coexist with either or both
# floating fragments, and either floating fragment can appear alone.
for star in ("*", "**"):
    for count in (11, 16, 24):
        group = [("+" if i%2 == 0 else "-") + ("" if i<count-2 else star)
                 + chr(97+i) + "?"*16 + "z" + star for i in range(count)]
        for rules in (group, [v[0]+v[:0:-1] for v in group]):
            predicates = [compile_rule(v) for v in rules]
            job = subprocess.run(["node", "cli.cjs", "--tree-domain"], text=True,
                                 input=json.dumps(dict(before=rules, after=rules[::-1])),
                                 capture_output=True, check=True)
            result = json.loads(job.stdout)
            assert result["status"] == "different"
            expected = {mask: 17+bin(mask).count("1")
                        for pinned in [0]+[1<<i for i in range(count-2)]
                        for floating in range(4)
                        for mask in [pinned | (floating << (count-2))] if mask}
            measured = {sum(1<<i for i,f in enumerate(predicates) if f(path)):len(path)
                        for path in result["basis"]}
            assert measured == expected and len(result["basis"]) == len(expected)
print("PASS 12 mutually exclusive prefix/suffix bases up to 24 rows")

# A longer row forces every shorter one. Each nonempty feasible mask
# is a prefix, witnessed minimally by a + 12 fillers + b + i fillers.
for count in (13, 16, 20, 24):
    for star in ("*", "**"):
        chain = ["+" + star + "a" + "?"*12 + "b" + "?"*i + star for i in range(count)]
        patterns_rx = [compile_rule(row) for row in chain]
        for left in (chain, chain[::-1], chain[::2]+chain[1::2]):
            pair = dict(before=left, after=left[::-1])
            out = subprocess.run(["node", "cli.cjs", "--tree-domain"], check=True,
                                 input=json.dumps(pair)+"\n", capture_output=True, text=True)
            result = json.loads(out.stdout)
            assert result["status"] == "equivalent"
            got = {tuple(i for i, rx in enumerate(patterns_rx) if rx(path)): len(path)
                   for path in result["basis"]}
            assert len(result["basis"]) == count
            assert got == {tuple(range(i+1)): 14+i for i in range(count)}
print("PASS 24 nested wildcard chains in three rule orders")

# Root ignore rules are checked against Git's untracked-file behavior.
def verify_ignore():
    files = [d+name for d in ("","dist/","build/","src/","src/build/","cache/",
                              "src/cache/","parent.log/","a/b/","src/lib/sub/")
             for name in ["keep.txt","important.log","x.log","cache.bin",".log"]+
                          ["f%d.mbt"%i for i in range(16)]]
    policies = [["build/","!build/keep.txt"],["build/*","!build/keep.txt"],
                ["# CI","*.log","!important.log"],["/build"],["src/**/f?.mbt"],
                ["**/cache/**"],["dist/","!dist/","dist/*","!dist/f0.mbt"]]
    gen = random.Random(725)
    pool = ["*.log","!important.log","**/cache/**","build/","!build/keep.txt",
            "/dist/","?*.mbt","!src/**/f1.mbt","src/*","!src/lib/","!build/",
            "cache.bin","**/f?.mbt","/cache/**","!src/*","f1*","!*.mbt"]
    policies += [gen.sample(pool,gen.randint(2,10)) for _ in range(40)]
    requests = []
    expected = []
    with tempfile.TemporaryDirectory() as d:
        subprocess.run(["git","init","-q"],cwd=d,check=True)
        Path(d,"empty").write_bytes(b"")
        for rules in policies:
            Path(d,".gitignore").write_bytes(("\n".join(rules)+"\n").encode())
            p = subprocess.run(["git","-c","core.ignoreCase=false","-c","core.excludesFile=empty",
                                "check-ignore","--no-index","-z","--stdin"],cwd=d,
                               input=("\0".join(files)+"\0").encode(),capture_output=True)
            assert p.returncode in (0,1),p.stderr
            expected.append(p.stdout.decode().split("\0")[:-1])
            requests.append(dict(before=[],after=rules,paths=files))
    p = subprocess.run(["node","cli.cjs","--gitignore"],input="".join(json.dumps(x)+"\n" for x in requests),
                       text=True,capture_output=True)
    assert p.returncode==0 and len(p.stdout.splitlines())==len(expected),p.stderr
    for req,line,ignored in zip(requests,p.stdout.splitlines(),expected):
        r=json.loads(line)
        assert r["removed"]==ignored and not r["added"] and r["unchanged"]==len(files)-len(ignored), (req["after"],r)
    print("PASS",len(policies),"root ignore policies x",len(files),"paths vs git check-ignore")

verify_ignore()


def verify_inventory_boundaries():
    import subprocess, json
    paths=[f'services/frontend/packages/client/build/assets/chunks/release/product/bundle-{i:05}.js' for i in range(4000)]
    before=[f'*.temp{i}' for i in range(80)]+['*.js']
    after=before+['!bundle-00000.js','!bundle-03999.js']
    line=json.dumps(dict(before=before,after=after,paths=paths)).encode()
    bad=b'{"before":["#\xff"],"after":[],"paths":["a"]}'
    tail=json.dumps(dict(before=['out/'],after=['out/*','!out/a'],paths=['out/b','out/a','other','out/c'])).encode()
    p=subprocess.run(['node','cli.cjs','--gitignore'],input=b'\xef\xbb\xbf'+line+b'\n'+bad+b'\n'+tail,capture_output=True)
    assert p.returncode==2
    assert list(map(json.loads,p.stdout.splitlines()))==[
        dict(added=[paths[0],paths[-1]],removed=[],unchanged=3998),None,
        dict(added=['out/a'],removed=[],unchanged=3)]
    print('PASS shared prefixes, ignored ancestors, malformed UTF-8 and JSONL recovery')

verify_inventory_boundaries()


def check_segment_competition():
    # Disjoint endpoint letters force different start positions. A set of k
    # long fragments needs width+2+k-1 characters. Consecutive starts suffice.
    for tree in (False, True):
        trials = []
        for width in (10, 16, 24, 40):
            for left in ('*', '**'):
                for right in ('', '?', '**'):
                    rows = ['+'+left+a+'?'*width+b+right for a,b in ('ab','cd','ef')]
                    trials.append((width,left,right,dict(before=rows,after=['-'+left+'a?'+right]+rows)))
        run = subprocess.run(['node','cli.cjs','--no-expand']+(['--tree-domain'] if tree else []),
            text=True, input=''.join(json.dumps(t[-1])+'\n' for t in trials), capture_output=True, check=True)
        for (w,left,right,request),line in zip(trials,run.stdout.splitlines(),strict=True):
            r=json.loads(line)
            assert r['status']=='different' and not r['added'] and r['rollback']['forced']==[0],r
            assert len(r['removed'])==w+2+(right=='?'),r
            if right!='**':
                continue
            def mask(path):
                segment = path.split('/')[0] if left=='*' else path
                return sum(1<<i for i,ab in enumerate(('ab','cd','ef'))
                           if re.search(ab[0]+'[^/]{'+str(w)+'}'+ab[1],segment)) + (
                               8 if re.search('a[^/]',segment) else 0)
            got={mask(path):len(path) for path in r['basis'] if mask(path)}
            expected={m:(w+1+bin(m&7).count('1') if m&7 else 2)
                      for m in range(1,16) if not (m&1 and not m&8)}
            assert got==expected,(request,got,expected)
    print('PASS 48 competing policies including shortest membership witnesses')

check_segment_competition()
