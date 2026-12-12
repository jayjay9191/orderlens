"""Exercise pinned Git trees against a separate Python regex implementation."""
import json, re, subprocess, sys, zipfile
from pathlib import Path

repos = {
    "Luna-Flow/floating":"d1903472292066315c8f77b628cb76103e361d5b",
    "ihb2032/MoonFrame":"95ab4c322b5b0dd880621f1cecd744da0247098d",
    "moonbitlang/core":"f736627fa0d19fb2e91a69995220095c75ee1490",
    "psf/requests":"76dfda3dbbe33933fa68700320ad889a3b97aa6a",
    "moonbitlang/Hackathon2026":"7d21879969c2b321d3f5deb37d631028272ef935",
}
pairs = [
    (["-**_test.mbt","-**_wbtest.mbt","+**.mbt"],["+**.mbt"]),
    (["-tests/**","-docs/**","+**"],["+**","-tests/**","-docs/**"]),
    (["+**.md"],["+**.py","+**.tsx"]),
    (["-**.png","+**"],["-**.jpg","+**"]),
    (["+**"],["+?**"]),
    (["-**/kind=*%*/*.parquet","+**.parquet"],["+**.parquet"]),
]
def selected(rules,paths):
    checks = []
    for r in rules:
        pattern = "".join({"**":".*","*":"[^/]*","?":"[^/]"}.get(t,re.escape(t))
                          for t in re.findall(r"\*\*|.",r[1:]))
        checks.append((r[0]=="+",re.compile(pattern).fullmatch))
    return {p for p in paths if next((yes for yes,match in checks if match(p)),False)}

# Exercise the actual published file list, without assuming an unpacked
# checkout has the same contents as a MoonBit archive.
if len(sys.argv)==3 and sys.argv[1]=="--archive":
    with zipfile.ZipFile(sys.argv[2]) as package:
        paths=[item.filename for item in package.infolist() if not item.is_dir()]
    assert "orderlens.mbt" in paths and "orderlens_test.mbt" in paths
    before=["-**_test.mbt","+**.mbt"]
    after=["+**.mbt","-**_test.mbt"]
    data=json.dumps(dict(before=before,after=after,paths=paths))
    row=json.loads(subprocess.run(["node","cli.cjs","--manifest"],input=data,
                   capture_output=True,text=True,check=True).stdout)
    tests=[p for p in paths if p.endswith("_test.mbt")]
    sources=[p for p in paths if p.endswith(".mbt")]
    assert row["added"]==tests and not row["removed"]
    assert row["deletion_counts_before"]==[len(tests),len(sources)-len(tests)]
    assert row["deletion_counts_after"]==[len(sources),0]
    # Mutate a private copy only. The actual package should pass, this one must fail.
    import shutil, tempfile
    with tempfile.TemporaryDirectory() as tmp:
        candidate = Path(tmp)/"candidate.zip"
        shutil.copyfile(sys.argv[2], candidate)
        with zipfile.ZipFile(candidate,"a") as out:
            out.writestr("demo/debug.log", b"development build")
        job = subprocess.run([sys.executable,"check_zip.py","release.rules",str(candidate)],
                             text=True,capture_output=True)
        assert job.returncode == 1 and json.loads(job.stdout)["unexpected"] == ["demo/debug.log"],job
        # A second candidate contains only allowed names, but no longer
        # matches the filtered source inventory.
        assert "LICENSE" in paths and "extra.mbt" not in paths
        source = Path(tmp)/"source.txt"
        source.write_text("\n".join(paths + ["demo/debug.log"])+"\n", encoding="utf-8")
        command = [sys.executable,"check_zip.py","release.rules","--source",str(source)]
        subprocess.run(command+[sys.argv[2]],text=True,capture_output=True,check=True)
        with zipfile.ZipFile(sys.argv[2]) as original, zipfile.ZipFile(candidate,"w") as out:
            for name in paths:
                if name != "LICENSE":
                    out.writestr(name,original.read(name))
            out.writestr("extra.mbt",b"")
        job = subprocess.run(command+[str(candidate)],text=True,capture_output=True)
        assert job.returncode == 1 and json.loads(job.stdout) == dict(
            files=len(paths), missing=["LICENSE"], unexpected=["extra.mbt"]),job
        for invalid in ["","a\na\n","a\n\nb","a/../b","/root"]:
            source.write_text(invalid,encoding="utf-8")
            job = subprocess.run(command+[str(candidate)],text=True,capture_output=True)
            assert job.returncode == 2 and not job.stdout,job
    print("PASS source inventory detected missing LICENSE and unexpected extra.mbt")
    print("PASS rejected extra demo/debug.log in a copy of the actual package")
    print("PASS actual package",len(paths),"files, simulated reorder includes",tests)
    sys.exit(0)

for repo,sha in repos.items():
    data = (Path(sys.argv[1],repo.split("/")[1]+"-tree.json").read_bytes()
            if len(sys.argv)>1 else subprocess.check_output(["gh","api",f"repos/{repo}/git/trees/{sha}?recursive=1"]))
    tree=json.loads(data)
    assert tree["sha"]==sha and not tree["truncated"]
    paths=[r["path"] for r in tree["tree"] if r["type"]=="blob"]
    assert paths
    text="".join(json.dumps(dict(before=a,after=b,paths=paths))+"\n" for a,b in pairs)
    output=subprocess.run(["node","cli.cjs","--manifest"],input=text,text=True,capture_output=True,check=True)
    rows=list(map(json.loads,output.stdout.splitlines()))
    assert len(rows)==len(pairs)
    # Real repository trees must pass validation without changing any counts.
    strict=subprocess.run(["node","cli.cjs","--check-tree"],input=text,text=True,capture_output=True)
    assert strict.returncode==int(any(r["added"] or r["removed"] for r in rows))
    assert list(map(json.loads,strict.stdout.splitlines()))==rows
    policies = [rules for pair in pairs for rules in pair]
    # Deliberate duplicate and trailing shadow. Check the whole reduction
    # against concrete paths, including those absent from the tiny model.
    expanded = [rules + rules + ["-**"] for rules in policies]
    requests = "".join(json.dumps(dict(before=rules,after=[]))+"\n" for rules in expanded)
    reports = subprocess.run(["node","cli.cjs","--tree-domain"],input=requests,text=True,capture_output=True,check=True)
    plans = list(map(json.loads,reports.stdout.splitlines()))
    assert len(plans)==len(expanded)
    for rules,report in zip(expanded,plans):
        proof=report["keep_before"]
        assert report["status"] in ("equivalent","different") and len(proof)==len(rules)
        final=[rule for rule,x in zip(rules,proof) if x]
        assert len(final)<len(rules) and selected(final,paths)==selected(rules,paths)
    print("PASS",len(plans),"joint reductions on",repo)
    for (a,b),r in zip(pairs,rows):
        old,new=selected(a,paths),selected(b,paths)
        for side,rules,base in [("before",a,old),("after",b,new)]:
            counts=[len(base ^ selected(rules[:k]+rules[k+1:],paths)) for k in range(len(rules))]
            assert counts==r["deletion_counts_"+side],(repo,rules,counts,r)
        added,removed = new-old,old-new
        matrix=[[0]*(len(b)+1) for _ in range(len(a)+1)]
        for path in added | removed:
            i,j = [next((k+1 for k,rule in enumerate(rules)
                         if selected(["+"+rule[1:]],[path])),0) for rules in (a,b)]
            matrix[i][j] += 1
        assert matrix == r["changed_counts"]
        assert r["added"]==[p for p in paths if p in added]
        assert r["removed"]==[p for p in paths if p in removed]
        assert r["unchanged"]==len(paths)-len(new^old)
    print(repo,len(paths),"paths x",len(rows),"policies",[(len(r['added']),len(r['removed'])) for r in rows])
