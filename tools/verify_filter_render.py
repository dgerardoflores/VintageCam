"""Render the iOS engine and compare against a user-supplied photographic reference.

Requires macOS, Xcode command line tools, OpenCV, NumPy and Pillow.
All image processing is local. Output must be a new directory.
"""
import argparse
import json
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ("EditModels", "VintageCrop", "ImageEffects", "FilmEmulsion", "FilmOptics",
           "AdaptiveLook", "MetalGrade", "PhotoFilter", "LightroomPreset", "QualityReview")


def render(source, output, style):
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        for name in SOURCES:
            shutil.copyfile(ROOT / "VintageCam" / (name + ".swift"), folder / (name + ".swift"))
        shutil.copyfile(ROOT / "tools/render_filter_audit.swift", folder / "main.swift")
        shutil.copyfile(ROOT / "VintageCam/Filters/Resources/VintageReference.lut", folder / "VintageReference.lut")
        binary = folder / "render"
        subprocess.run(["swiftc", "-O", "-module-cache-path", str(folder / "cache"),
                        *map(str, folder.glob("*.swift")), "-o", str(binary)], check=True)
        subprocess.run([str(binary), str(source), str(output), style], check=True)


def compare(output, reference, crop, baseline=None):
    import cv2
    import numpy as np
    from PIL import Image, ImageDraw, ImageOps

    def read(path):
        with Image.open(path) as image:
            return np.asarray(ImageOps.exif_transpose(image).convert("RGB"))

    original = read(output / "original.png")
    ref = read(reference)
    if crop:
        x0, y0, x1, y1 = crop
        if not (0 <= x0 < x1 <= 1 and 0 <= y0 < y1 <= 1):
            raise ValueError("Crop must be normalized x0 y0 x1 y1")
        h, w = ref.shape[:2]
        ref = ref[round(y0*h):round(y1*h), round(x0*w):round(x1*w)]
    h, w = original.shape[:2]
    ref = cv2.resize(ref, (w, h), interpolation=cv2.INTER_AREA)
    gray = lambda im: cv2.cvtColor(im, cv2.COLOR_RGB2GRAY)
    sift = cv2.SIFT_create(nfeatures=8000)
    ka, da = sift.detectAndCompute(gray(ref), None)
    kb, db = sift.detectAndCompute(gray(original), None)
    if da is None or db is None:
        raise ValueError("Insufficient reference features for alignment")
    pairs = cv2.BFMatcher().knnMatch(da, db, k=2)
    good = [a for pair in pairs if len(pair) == 2 for a, b in [pair] if a.distance < 0.72*b.distance]
    if len(good) < 30:
        raise ValueError("Insufficient matching features")
    a = np.float32([ka[m.queryIdx].pt for m in good])
    b = np.float32([kb[m.trainIdx].pt for m in good])
    H, inliers = cv2.findHomography(a, b, cv2.RANSAC, 2.5)
    if H is None or inliers.sum() < 20 or inliers.mean() < 0.25:
        raise ValueError("Unreliable alignment")
    points = b[inliers.ravel().astype(bool)]
    if cv2.contourArea(cv2.convexHull(points)) < 0.12*w*h:
        raise ValueError("Matches cover too little of the image")
    ref = cv2.warpPerspective(ref, H, (w, h))
    valid = cv2.warpPerspective(np.full((h, w), 255, np.uint8), H, (w, h))
    mask = cv2.erode((valid == 255).astype(np.uint8), np.ones((17, 17), np.uint8)).astype(bool)
    edge = cv2.Sobel(gray(original), cv2.CV_32F, 1, 0)**2 + cv2.Sobel(gray(original), cv2.CV_32F, 0, 1)**2
    if not mask.any():
        raise ValueError("No overlapping area")
    mask &= edge < np.percentile(edge[mask], 70)
    if mask.sum() < 1000:
        raise ValueError("Too few comparable pixels")

    def lab(im):
        blurred = cv2.GaussianBlur(im, (0, 0), 2)
        return cv2.cvtColor(blurred.astype(np.float32)/255, cv2.COLOR_RGB2LAB)

    target = lab(ref)
    report = {"inliers": int(inliers.sum()), "compared_pixels": int(mask.sum()),
              "metric": "Delta E 76, Gaussian sigma 2, low-gradient aligned pixels", "results": {}}
    images = [("Reference", ref)]
    names = ["original", "fixed", "adaptive"]
    if baseline:
        names.append("baseline")
    for name in names:
        im = read(baseline if name == "baseline" else output / (name + ".png"))
        if im.shape != original.shape:
            raise ValueError("Rendered image dimensions differ")
        difference = lab(im) - target
        delta = np.linalg.norm(difference, axis=2)[mask]
        report["results"][name] = {"mean": float(delta.mean()), "p90": float(np.percentile(delta, 90)),
                                   "lab_bias": difference[mask].mean(axis=0).tolist()}
        images.append((name, im))
    sheet = Image.new("RGB", (len(images)*250, 380), "#202020")
    draw = ImageDraw.Draw(sheet)
    for i, (label, im) in enumerate(images):
        tile = Image.fromarray(im)
        tile.thumbnail((245, 345))
        sheet.paste(tile, (i*250+(250-tile.width)//2, 25))
        draw.text((i*250+8, 5), label, fill="white")
    sheet.save(output / "comparison.jpg", quality=92)
    (output / "report.json").write_text(json.dumps(report, indent=2))
    print(json.dumps(report, indent=2))
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("reference", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--style", default="originalVintage")
    parser.add_argument("--crop", nargs=4, type=float, help="Normalized crop of reference excluding its frame")
    parser.add_argument("--baseline", type=Path, help="Previous render with the same source dimensions")
    parser.add_argument("--max-regression", type=float, help="Allowed increase in mean Delta E 76 versus baseline")
    parser.add_argument("--max-mean", type=float, help="Maximum allowed mean Delta E 76")
    args = parser.parse_args()
    if args.max_regression is not None and not args.baseline:
        parser.error("--max-regression requires --baseline")
    if any(v is not None and v < 0 for v in (args.max_regression, args.max_mean)):
        parser.error("Thresholds must be nonnegative")
    args.output.mkdir(parents=True, exist_ok=False)
    render(args.source.resolve(), args.output.resolve(), args.style)
    report = compare(args.output, args.reference, args.crop, args.baseline)
    mean = report["results"]["adaptive"]["mean"]
    if args.max_mean is not None and mean > args.max_mean:
        raise SystemExit("FAIL: mean color error exceeds threshold")
    if args.max_regression is not None and mean > report["results"]["baseline"]["mean"] + args.max_regression:
        raise SystemExit("FAIL: color regression exceeds threshold")


if __name__ == "__main__":
    main()
