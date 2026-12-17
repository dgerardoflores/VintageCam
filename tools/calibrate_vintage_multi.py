"""Fit an sRGB residual LUT from aligned, independently photographed pairs."""
import argparse
import io
import json
from pathlib import Path

import cv2
import numpy as np
from PIL import Image, ImageCms, ImageOps
from scipy import sparse
from scipy.ndimage import map_coordinates
from scipy.sparse.linalg import spsolve

N = 17
M = N ** 3


def read_rgb(path):
    with Image.open(path) as image:
        image = ImageOps.exif_transpose(image)
        icc = image.info.get("icc_profile")
        if icc:
            try:
                image = ImageCms.profileToProfile(
                    image, ImageCms.ImageCmsProfile(io.BytesIO(icc)),
                    ImageCms.createProfile("sRGB"), outputMode="RGB")
            except (OSError, ValueError, ImageCms.PyCMSError) as error:
                raise ValueError(f"Cannot convert ICC profile: {path}") from error
        return np.asarray(image.convert("RGB"))


def resize_limit(image, limit=1400):
    h, w = image.shape[:2]
    if max(h, w) <= limit:
        return image
    factor = limit / max(h, w)
    return cv2.resize(image, (round(w * factor), round(h * factor)), interpolation=cv2.INTER_AREA)


def samples(entry, base, rng, count):
    src = resize_limit(read_rgb(base / entry["source"]))
    ref = read_rgb(base / entry["reference"])
    if "crop" in entry:
        x0, y0, x1, y1 = entry["crop"]
        if not (0 <= x0 < x1 <= 1 and 0 <= y0 < y1 <= 1):
            raise ValueError("crop must contain normalized x0,y0,x1,y1")
        h, w = ref.shape[:2]
        ref = ref[round(y0*h):round(y1*h), round(x0*w):round(x1*w)]
    ref = resize_limit(ref)
    h, w = ref.shape[:2]
    src = cv2.resize(src, (w, h), interpolation=cv2.INTER_AREA)
    gray = lambda image: cv2.cvtColor(image, cv2.COLOR_RGB2GRAY)
    sift = cv2.SIFT_create(nfeatures=8000, contrastThreshold=0.018)
    k1, d1 = sift.detectAndCompute(gray(src), None)
    k2, d2 = sift.detectAndCompute(gray(ref), None)
    if d1 is None or d2 is None:
        raise ValueError("Not enough image features")
    matches = cv2.BFMatcher().knnMatch(d1, d2, k=2)
    good = [pair[0] for pair in matches if len(pair) == 2 and pair[0].distance < 0.73 * pair[1].distance]
    if len(good) < 30:
        raise ValueError("Not enough matching features; check the pair and crop")
    p = np.float32([k1[m.queryIdx].pt for m in good])
    q = np.float32([k2[m.trainIdx].pt for m in good])
    H, inliers = cv2.findHomography(p, q, cv2.RANSAC, 2.5)
    if H is None or inliers.sum() < 20 or inliers.mean() < 0.25:
        raise ValueError("Unreliable alignment")
    points = q[inliers.ravel().astype(bool)]
    if cv2.contourArea(cv2.convexHull(points)) < 0.12 * w * h:
        raise ValueError("Matches cover too little of the image")
    aligned = cv2.warpPerspective(src, H, (w, h), flags=cv2.INTER_LINEAR)
    valid = cv2.warpPerspective(np.full(src.shape[:2], 255, np.uint8), H, (w, h))
    valid = cv2.erode((valid == 255).astype(np.uint8), np.ones((13, 13), np.uint8)).astype(bool)
    # Exclude pale, low-chroma frame regions connected to the reference boundary.
    # A manual crop remains available for textured or non-white frames.
    pale = ((ref.min(axis=2) >= 205) & ((ref.max(axis=2).astype(int) - ref.min(axis=2)) <= 38)).astype(np.uint8)
    _, labels = cv2.connectedComponents(pale, connectivity=8)
    border_labels = np.unique(np.concatenate([labels[0], labels[-1], labels[:, 0], labels[:, -1]]))
    border_labels = border_labels[border_labels != 0]
    if len(border_labels):
        frame = np.isin(labels, border_labels).astype(np.uint8)
        frame = cv2.dilate(frame, np.ones((9, 9), np.uint8)).astype(bool)
        valid &= ~frame
    # Blur reduces sensitivity to JPEG grain and subpixel misregistration.
    a = cv2.GaussianBlur(aligned, (0, 0), 2).astype(np.float32) / 255
    b = cv2.GaussianBlur(ref, (0, 0), 2).astype(np.float32) / 255
    ga = gray(a)
    edge = cv2.Sobel(ga, cv2.CV_32F, 1, 0) ** 2 + cv2.Sobel(ga, cv2.CV_32F, 0, 1) ** 2
    valid &= edge < np.percentile(edge[valid], 75) if valid.any() else False
    ys, xs = np.where(valid)
    if len(xs) < 1000:
        raise ValueError("Too little aligned image area")
    indices = rng.choice(len(xs), min(count, len(xs)), replace=False)
    return a[ys[indices], xs[indices]].astype(float), b[ys[indices], xs[indices]].astype(float)


def design(x):
    z = np.clip(x, 0, 1) * (N - 1)
    lo = np.minimum(z.astype(int), N - 2)
    t = z - lo
    rows, cols, vals = [], [], []
    for b in range(2):
        for g in range(2):
            for r in range(2):
                rows.append(np.arange(len(x)))
                cols.append((lo[:, 0]+r) + N*(lo[:, 1]+g) + N*N*(lo[:, 2]+b))
                vals.append((t[:, 0] if r else 1-t[:, 0]) *
                            (t[:, 1] if g else 1-t[:, 1]) *
                            (t[:, 2] if b else 1-t[:, 2]))
    return sparse.csr_matrix((np.concatenate(vals), (np.concatenate(rows), np.concatenate(cols))), shape=(len(x), M))


def curvature():
    rows, cols, vals = [], [], []
    row = 0
    for b in range(N):
        for g in range(N):
            for r in range(N):
                i = r + N*g + N*N*b
                for pos, step in zip((r, g, b), (1, N, N*N)):
                    if 0 < pos < N-1:
                        rows.extend([row]*3)
                        cols.extend([i-step, i, i+step])
                        vals.extend([1, -2, 1])
                        row += 1
    return sparse.csr_matrix((vals, (rows, cols)), shape=(row, M))


def fit(pairs):
    # Equal sample counts prevent a single pair from dominating.
    count = min(len(x) for x, _ in pairs)
    x = np.concatenate([a[:count] for a, _ in pairs])
    y = np.concatenate([b[:count] for _, b in pairs])
    D = design(x)
    L = curvature()
    penalty = 50 * (L.T @ L) + 0.3 * sparse.eye(M, format="csr")
    weight = np.ones(len(x))
    for _ in range(5):
        lhs = D.T @ D.multiply(weight[:, None]) + penalty
        coef = spsolve(lhs.tocsc(), D.T @ (weight[:, None] * (y-x)))
        error = np.linalg.norm(D @ coef - (y-x), axis=1)
        weight = np.minimum(1, 0.045 / np.maximum(error, 1e-8))
    return coef


def score(pred, target):
    def lab(x):
        return cv2.cvtColor(np.ascontiguousarray(np.clip(x, 0, 1).astype(np.float32)[:, None, :]),
                            cv2.COLOR_RGB2LAB)[:, 0, :]
    delta = np.linalg.norm(lab(pred) - lab(target), axis=1)
    return float(delta.mean()), float(np.percentile(delta, 90))


def linear(s):
    return np.where(s <= 0.04045, s/12.92, ((s+0.055)/1.055)**2.4)


def encoded(s):
    return np.where(s <= 0.0031308, s*12.92, 1.055*np.maximum(s, 0)**(1/2.4)-0.055)


def apply_baseline(path, x):
    data = np.fromfile(path, dtype="<f4")
    if data.size != 33**3 * 4:
        raise ValueError("Baseline must be a 33-point RGBA Float32 LUT")
    cube = data.reshape(33, 33, 33, 4)
    coordinates = (linear(x)[:, ::-1] * 32).T
    values = np.stack([map_coordinates(cube[..., channel], coordinates, order=1, mode="nearest")
                       for channel in range(3)], axis=1)
    return encoded(np.clip(values, 0, 1))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("output", type=Path, help="New candidate .lut file")
    parser.add_argument("--baseline", type=Path, help="Existing app LUT for held-out comparison")
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Output already exists. Choose a new candidate path.")
    entries = json.loads(args.manifest.read_text())
    if not isinstance(entries, list) or len(entries) < 3:
        parser.error("At least three independent pairs are required")
    sources = [(args.manifest.parent / entry["source"]).resolve() for entry in entries]
    if len(set(sources)) != len(sources):
        parser.error("Each source must be a different photograph")
    cv2.setNumThreads(2)
    cv2.setRNGSeed(214)
    rng = np.random.default_rng(214)
    pairs = []
    for entry in entries:
        try:
            pairs.append(samples(entry, args.manifest.parent, rng, 12000))
        except (ValueError, OSError, cv2.error) as error:
            raise SystemExit(f"Failed pair {entry.get('source')}: {error}") from error
    # Last pair is held out completely. Select it before running the calibration.
    coef = fit(pairs[:-1])
    x, y = pairs[-1]
    baseline = score(apply_baseline(args.baseline, x) if args.baseline else x, y)
    candidate = score(x + design(x) @ coef, y)
    print(f"Held-out mean/p90 Delta E 76: baseline {baseline}, candidate {candidate}")
    if candidate[0] >= baseline[0]:
        raise SystemExit("Candidate did not improve held-out mean error. No LUT written.")
    coef = fit(pairs)
    b, g, r = np.mgrid[0:33, 0:33, 0:33].astype(float) / 32
    x = encoded(np.stack([r, g, b], axis=-1).reshape(-1, 3))
    out = np.clip(x + design(x) @ coef, 0, 1)
    rgba = np.concatenate([linear(out), np.ones((len(out), 1))], axis=1).astype("<f4")
    with args.output.open("xb") as output:
        output.write(rgba.tobytes())
    print(f"Candidate written to {args.output}. Review visually before replacing the app LUT.")


if __name__ == "__main__":
    main()
