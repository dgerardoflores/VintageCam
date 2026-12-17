"""Prepare blinded local comparisons and analyze votes with crossed bootstrap intervals."""
import argparse
import collections
import csv
import hashlib
import json
import os
import random
import secrets
import shutil
import subprocess
import tempfile
from pathlib import Path

NORMALIZER = Path(__file__).with_name("normalize_review_image.swift")
COMPETITORS = ("vsco", "lightroom")


def prepare(manifest, out, key, participant, seed, max_side):
    manifest, out, key = map(Path, (manifest, out, key))
    if out.exists() or key.exists():
        raise ValueError("Output and key must be new paths")
    if key.resolve().is_relative_to(out.resolve()):
        raise ValueError("Keep the private key outside the participant directory")
    if not participant.strip() or max_side < 0:
        raise ValueError("Participant ID required; max-side must be nonnegative")
    scenes = json.loads(manifest.read_text())["scenes"]
    if not scenes:
        raise ValueError("No scenes")
    ids = [str(scene["id"]) for scene in scenes]
    if len(ids) != len(set(ids)):
        raise ValueError("Duplicate scene IDs")
    rng = random.Random(f"{seed}:{participant}")
    trials, answer_key = [], {}
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        executable = tmp / "normalize"
        subprocess.run(["swiftc", "-module-cache-path", str(tmp / "module-cache"), str(NORMALIZER), "-o", str(executable)], check=True)
        normalized = {}
        for scene in scenes:
            sizes = set()
            for field in ("vintage", *COMPETITORS):
                path = (manifest.parent / scene[field]).resolve()
                if not path.is_file():
                    raise ValueError(f"Missing {field} image in scene {scene['id']}")
                dest = tmp / f"{len(normalized)}.png"
                dimensions = subprocess.check_output(
                    [str(executable), str(path), str(dest), str(max_side)], text=True).strip()
                sizes.add(dimensions)
                normalized[(str(scene["id"]), field)] = dest
            if len(sizes) != 1:
                raise ValueError(f"Different output dimensions in scene {scene['id']}: {sizes}")
        digest = hashlib.sha256()
        for item, path in sorted(normalized.items()):
            digest.update(json.dumps(item).encode())
            digest.update(hashlib.sha256(path.read_bytes()).digest())
        dataset = digest.hexdigest()
        out.mkdir(parents=True)
        try:
            (out / "images").mkdir()
            for scene in scenes:
                scene_id = str(scene["id"])
                for competitor in COMPETITORS:
                    token = secrets.token_hex(12)
                    flip = bool(rng.getrandbits(1))
                    left = competitor if flip else "vintage"
                    right = "vintage" if flip else competitor
                    for side, field in (("l", left), ("r", right)):
                        shutil.copyfile(normalized[(scene_id, field)], out / "images" / f"{token}{side}.png")
                    trials.append({"id": token, "left": f"images/{token}l.png", "right": f"images/{token}r.png"})
                    answer_key[token] = {"scene": scene_id, "competitor": competitor, "left": left}
            rng.shuffle(trials)
            data = json.dumps(trials)
            (out / "index.html").write_text(PAGE.replace("TRIAL_DATA", data))
            key.parent.mkdir(parents=True, exist_ok=True)
            descriptor = os.open(key, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(descriptor, "w") as stream:
                json.dump({"participant": participant, "dataset": dataset, "trials": answer_key}, stream, indent=2)
        except Exception:
            shutil.rmtree(out)
            raise


PAGE = """<!doctype html><html lang="es"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Evaluación de fotografía</title>
<style>
body{background:#181818;color:#fff;font:16px system-ui;margin:16px}
main{max-width:1200px;margin:auto}.pair{display:grid;grid-template-columns:1fr 1fr;gap:12px}
img{width:100%;height:60vh;object-fit:contain}button{padding:12px;margin:4px;border-radius:8px;cursor:pointer}
</style><main><h1>Evaluación de fotografía</h1>
<p>Participa si aceptas registrar tus preferencias de forma anónima.</p>
<button id="start">Acepto participar</button>
<section id="review" hidden><p id="progress"></p><p>¿Cuál foto compartirías?</p>
<div class="pair"><img id="left" alt="Foto A"><img id="right" alt="Foto B"></div>
<button data-v="left">A</button><button data-v="right">B</button>
<button data-v="tie">Empate</button><button data-v="skip">Omitir</button></section>
<button id="download" hidden>Descargar resultados</button></main>
<script>
const trials=TRIAL_DATA; let index=0; const votes=[];
const el=id=>document.getElementById(id);
function show(){
 if(index===trials.length){el('review').hidden=true;el('download').hidden=false;el('progress').textContent='Terminado';return;}
 const t=trials[index];el('left').src=t.left;el('right').src=t.right;
 el('progress').textContent='Comparación '+(index+1)+' de '+trials.length;
}
el('start').onclick=()=>{el('start').hidden=true;el('review').hidden=false;show();};
document.querySelectorAll('[data-v]').forEach(b=>b.onclick=()=>{
 if(index>=trials.length)return;
 votes.push([trials[index].id,b.dataset.v]);index++;show();
});
el('download').onclick=()=>{
 const blob=new Blob(['trial,choice\\n'+votes.map(v=>v.join(',')).join('\\n')],{type:'text/csv'});
 const url=URL.createObjectURL(blob),a=document.createElement('a');
 a.href=url;a.download='votes.csv';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
};
</script></html>"""


def load_votes(keys_and_votes):
    rows, seen, participants = [], set(), set()
    dataset = None
    for key_path, votes_path in keys_and_votes:
        key = json.loads(Path(key_path).read_text())
        if dataset is None:
            dataset = key["dataset"]
        elif dataset != key["dataset"]:
            raise ValueError("Keys refer to different image datasets")
        participant = key["participant"]
        if participant in participants:
            raise ValueError(f"Repeated participant: {participant}")
        participants.add(participant)
        with Path(votes_path).open(newline="") as stream:
            reader = csv.DictReader(stream)
            if reader.fieldnames != ["trial", "choice"]:
                raise ValueError("Expected CSV columns trial,choice")
            for vote in reader:
                token, choice = vote["trial"], vote["choice"]
                if token in seen or token not in key["trials"] or choice not in {"left", "right", "tie", "skip"}:
                    raise ValueError("Duplicate or invalid vote")
                seen.add(token)
                trial = key["trials"][token]
                if choice == "skip":
                    score = None
                elif choice == "tie":
                    score = 0.5
                else:
                    winner = trial["left"] if choice == "left" else (
                        trial["competitor"] if trial["left"] == "vintage" else "vintage")
                    score = float(winner == "vintage")
                rows.append((participant, trial["scene"], trial["competitor"], score))
    return rows


def interval(rows, repetitions=3000, seed=42):
    """Approximate two-way cluster bootstrap over participants and scenes."""
    people = sorted({r[0] for r in rows})
    scenes = sorted({r[1] for r in rows})
    if len(people) < 2 or len(scenes) < 2:
        return None
    rng, estimates = random.Random(seed), []
    for _ in range(repetitions):
        p = collections.Counter(rng.choices(people, k=len(people)))
        s = collections.Counter(rng.choices(scenes, k=len(scenes)))
        weight = sum(p[a]*s[b] for a, b, _, _ in rows)
        if weight:
            estimates.append(sum(p[a]*s[b]*v for a, b, _, v in rows) / weight)
    estimates.sort()
    if not estimates:
        return None
    return estimates[int(.025*(len(estimates)-1))], estimates[int(.975*(len(estimates)-1))]


def report(rows):
    result = {}
    for competitor in COMPETITORS:
        all_rows = [r for r in rows if r[2] == competitor]
        valid = [r for r in all_rows if r[3] is not None]
        ci = interval(valid)
        result[competitor] = {
            "votes": len(valid), "skipped": len(all_rows)-len(valid),
            "participants": len({r[0] for r in valid}), "scenes": len({r[1] for r in valid}),
            "vintage_wins": sum(r[3] == 1 for r in valid),
            "ties": sum(r[3] == .5 for r in valid),
            "vintage_score": sum(r[3] for r in valid)/len(valid) if valid else None,
            "approx_95pct_interval": ci,
            "caution": ("Small sample; interval is exploratory." if
                        len({r[0] for r in valid}) < 20 or len({r[1] for r in valid}) < 20 else None)
        }
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("prepare")
    p.add_argument("manifest", type=Path)
    p.add_argument("--out", required=True, type=Path)
    p.add_argument("--key", required=True, type=Path)
    p.add_argument("--participant", required=True)
    p.add_argument("--seed", type=int, default=42)
    p.add_argument("--max-side", type=int, default=1600)
    p = sub.add_parser("report")
    p.add_argument("--pair", nargs=2, action="append", required=True, metavar=("KEY", "VOTES"))
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args.manifest, args.out, args.key, args.participant, args.seed, args.max_side)
        print("Prepared local review. Keep the key private.")
    else:
        print(json.dumps(report(load_votes(args.pair)), indent=2))
