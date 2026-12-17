"""Create a local, randomized pairwise review page or summarize exported votes."""
import argparse
import csv
import json
import os
import random
from pathlib import Path
from urllib.parse import quote


def create(manifest, output, seed):
    pairs = json.loads(manifest.read_text())
    if not isinstance(pairs, list) or not pairs:
        raise ValueError("Expected a nonempty list of {id, a, b} pairs")
    rng = random.Random(seed)
    seen, items = set(), []
    for pair in pairs:
        key = str(pair["id"])
        if key in seen:
            raise ValueError(f"Duplicate id: {key}")
        seen.add(key)
        paths = []
        for field in ("a", "b"):
            source = (manifest.parent / pair[field]).resolve()
            if not source.is_file():
                raise ValueError(f"Missing image: {source}")
            paths.append(quote(os.path.relpath(source, output.parent.resolve()), safe="/"))
        flipped = bool(rng.getrandbits(1))
        items.append({"id": key, "left": paths[int(flipped)], "right": paths[1-int(flipped)],
                      "flipped": flipped})
    rng.shuffle(items)
    data = json.dumps(items).replace("<", "\\u003c")
    page = """<!doctype html><html lang="es"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Evaluación fotográfica</title>
<style>body{background:#161616;color:white;font:16px system-ui;margin:1rem}main{max-width:1100px;margin:auto}
.photos{display:grid;grid-template-columns:1fr 1fr;gap:12px}img{width:100%;height:65vh;object-fit:contain}
button{padding:12px;margin:5px;border-radius:8px;cursor:pointer}button:disabled{opacity:.5}</style>
<main><h1>Evaluación fotográfica</h1><p>Participa solo si aceptas registrar tus elecciones. Las fotos permanecen en este equipo.</p>
<button id="start">Acepto participar</button><section id="review" hidden>
<p id="progress"></p><p>¿Qué versión compartirías?</p><div class="photos"><img id="left" alt="Versión A"><img id="right" alt="Versión B"></div>
<button onclick="vote(0)">A</button><button onclick="vote(1)">B</button><button onclick="vote(2)">Empate</button>
<button onclick="vote(3)">Omitir</button></section><button id="download" hidden>Descargar resultados CSV</button></main>
<script>
const items = DATA_PLACEHOLDER; let index=0, votes=[];
const el=id=>document.getElementById(id);
function show(){
 if(index>=items.length){el('review').hidden=true;el('download').hidden=false;el('progress').textContent='Evaluación terminada';return;}
 const p=items[index];el('left').src=p.left;el('right').src=p.right;
 el('progress').textContent='Imagen '+(index+1)+' de '+items.length;
}
function vote(choice){const p=items[index];if(!p)return;
 const result=choice===2?'tie':choice===3?'skip':((choice===0)!==p.flipped?'a':'b');
 votes.push([p.id,result]);index++;show();}
el('start').onclick=()=>{el('start').hidden=true;el('review').hidden=false;show();};
el('download').onclick=()=>{
 const csv=s=>'"'+String(s).replaceAll('"','""')+'"';
 const blob=new Blob(['id,result\\n'+votes.map(v=>v.map(csv).join(',')).join('\\n')],{type:'text/csv'});
 const url=URL.createObjectURL(blob);const a=document.createElement('a');a.href=url;a.download='votes.csv';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
};
</script></html>"""
    output.write_text(page.replace("DATA_PLACEHOLDER", data))


def summarize(files):
    counts = dict(a=0, b=0, tie=0, skip=0)
    for file in files:
        with file.open(newline="") as stream:
            for row in csv.DictReader(stream):
                result = row["result"]
                if result not in counts:
                    raise ValueError(f"Invalid result {result}")
                counts[result] += 1
    print(json.dumps(counts, indent=2))
    decisive = counts["a"] + counts["b"]
    if decisive:
        print(f"Preference A among decisive votes: {counts['a']/decisive:.1%}")
    print("Descriptive only. Analyze participant and scene clustering before inference.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    make = sub.add_parser("create")
    make.add_argument("manifest", type=Path)
    make.add_argument("output", type=Path)
    make.add_argument("--seed", type=int, default=0)
    summary = sub.add_parser("summarize")
    summary.add_argument("files", nargs="+", type=Path)
    args = parser.parse_args()
    if args.command == "create":
        create(args.manifest, args.output, args.seed)
    else:
        summarize(args.files)
