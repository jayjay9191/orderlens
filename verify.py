"""Independent full-match regex oracle. Run from this repo after the JS build."""
from itertools import product
import json, random, re, subprocess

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
for case, raw in zip(cases,rows):
    r = json.loads(raw)
    a,b = [[(s[0]=="+",compile_rule(s)) for s in case[key]] for key in ["before","after"]]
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
        examples = r["examples_"+key]
        assert len(examples)==len(filters)
        assert [i for i,x in enumerate(examples) if not x] == r["shadow_"+key]
        for i,x in enumerate(examples):
            if x: assert decide(filters,x)[0]==i
    for path in paths:
        i,left = decide(a,path)
        j,right = decide(b,path)
        if left != right:
            direction = r["added" if right else "removed"]
            assert direction and witness and len(path)>=len(direction)>=len(witness), (case,r,path)
        for k,key in [(i,"examples_before"),(j,"examples_after")]:
            if k>=0: assert 0<len(r[key][k])<=len(path), (case,r,path)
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
assert json.loads(test.stdout)==dict(added=[],removed=files,unchanged=0)
print("PASS shared prefixes, 16000 files and 30 filters")

for paths in [["a","a//b"],["/root"],["file name"],["a/"],["ok","x"*4097]]:
    job = subprocess.run(["node","cli.cjs","--manifest"],text=True, capture_output=True,
                         input=json.dumps(dict(before=[],after=[],paths=paths)))
    assert job.returncode==2 and job.stdout.strip()=="null"
print("PASS manifest errors never return partial inventories")
