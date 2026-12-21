#!/usr/bin/env python3
"""One-click book image pipeline.
Usage: python process.py <input_dir> <output_dir> [--config config.json]
Rules (stored in config.json):
- rotate so text is horizontal and upright ("front")
- perspective-correct book/page boundary, crop tight with small margin
- mild natural brightening; no AI upscale / heavy sharpen
"""
import sys, os, json
from pathlib import Path
for p in ("/tmp/ort", "/tmp/cv2410", "/tmp/rapid"):
    if p not in sys.path: sys.path.insert(0, p)
import cv2, numpy as np, onnxruntime as ort
from PIL import Image
from rapidocr_onnxruntime import RapidOCR

MODEL = "/tmp/u2net.onnx"

def score_orientation(im, ocr):
    h, w = im.shape[:2]
    scale = 800 / max(h, w)
    small = cv2.resize(im, (int(w * scale), int(h * scale)))
    best_ang, best_score = 0, -1
    for ang, rot in ((0, None), (90, cv2.ROTATE_90_CLOCKWISE), (180, cv2.ROTATE_180), (270, cv2.ROTATE_90_COUNTERCLOCKWISE)):
        im2 = small if rot is None else cv2.rotate(small, rot)
        res, _ = ocr(im2)
        if not res:
            continue
        s = 0.0
        for box, text, conf in res:
            b = np.array(box); bw = b[:, 0].max() - b[:, 0].min(); bh = b[:, 1].max() - b[:, 1].min()
            if bw > bh * 1.2:
                s += float(conf) * len(text) * 2
            else:
                s += float(conf) * len(text) * 0.2
        if s > best_score:
            best_score, best_ang = s, ang
    return best_ang

def order_points(pts):
    pts = np.array(pts, dtype=np.float32)
    s = pts.sum(1); d = np.diff(pts, axis=1).ravel()
    return np.array([pts[np.argmin(s)], pts[np.argmin(d)], pts[np.argmax(s)], pts[np.argmax(d)]], np.float32)

def process_image(path, out_path, sess, ocr, cfg):
    im = cv2.imread(str(path))
    if im is None: return False
    ang = score_orientation(im, ocr)
    if ang == 90: im = cv2.rotate(im, cv2.ROTATE_90_CLOCKWISE)
    elif ang == 180: im = cv2.rotate(im, cv2.ROTATE_180)
    elif ang == 270: im = cv2.rotate(im, cv2.ROTATE_90_COUNTERCLOCKWISE)
    h, w = im.shape[:2]
    # segmentation
    x = cv2.resize(im, (320, 320)); x = cv2.cvtColor(x, cv2.COLOR_BGR2RGB).astype(np.float32) / 255.0
    mean = np.array([0.485, 0.456, 0.406], np.float32); std = np.array([0.229, 0.224, 0.225], np.float32)
    x = (x - mean) / std; x = np.transpose(x, (2, 0, 1))[None]
    inp = sess.get_inputs()[0].name
    out = sess.run(None, {inp: x})[0][0, 0]
    out = (out - out.min()) / (out.max() - out.min())
    mask = (cv2.resize(out, (w, h)) > 0.5).astype(np.uint8)
    cnts, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    if not cnts:
        # fallback: trim margin from full image
        m = int(min(h, w) * cfg["margin_ratio"])
        crop = im[m:h-m, m:w-m]
    else:
        c = max(cnts, key=cv2.contourArea)
        area_ratio = cv2.contourArea(c) / (h * w)
        if area_ratio < 0.05:
            m = int(min(h, w) * cfg["margin_ratio"]); crop = im[m:h-m, m:w-m]
        else:
            ap = cv2.approxPolyDP(c, 0.02 * cv2.arcLength(c, True), True).reshape(-1, 2).astype(np.float32)
            if len(ap) > 6:
                ap = cv2.boxPoints(cv2.minAreaRect(c)).astype(np.float32)
            cen = ap.mean(0); ap = (ap - cen) * (1 + cfg["margin_ratio"]) + cen
            ap[:, 0] = np.clip(ap[:, 0], 0, w - 1); ap[:, 1] = np.clip(ap[:, 1], 0, h - 1)
            r = order_points(ap); tl, tr, br, bl = r
            W = int(max(np.linalg.norm(br - bl), np.linalg.norm(tr - tl)))
            H = int(max(np.linalg.norm(tr - br), np.linalg.norm(tl - bl)))
            dst = np.array([[0, 0], [W - 1, 0], [W - 1, H - 1], [0, H - 1]], np.float32)
            M = cv2.getPerspectiveTransform(r, dst)
            crop = cv2.warpPerspective(im, M, (W, H))
    # mild brighten
    g = cfg["brighten_gamma"]
    lut = np.array([min(255, int(255 * ((i / 255) ** (1 / g)) + 0.5)) for i in range(256)], dtype=np.uint8)
    crop = cv2.LUT(crop, lut)
    cv2.imwrite(str(out_path), crop, [cv2.IMWRITE_JPEG_QUALITY, 95])
    return True

def main():
    src = Path(sys.argv[1]); dst = Path(sys.argv[2])
    cfg_path = Path(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[3] == "--config" else Path(__file__).with_name("config.json")
    cfg = json.loads(cfg_path.read_text())
    dst.mkdir(parents=True, exist_ok=True)
    sess = ort.InferenceSession(MODEL, providers=["CPUExecutionProvider"])
    ocr = RapidOCR(use_cls=False)
    exts = {".jpg", ".jpeg", ".png", ".webp"}
    files = sorted([p for p in src.iterdir() if p.suffix.lower() in exts])
    ok = 0
    for i, f in enumerate(files, 1):
        out = dst / f"{f.stem}_fixed.jpg"
        if process_image(f, out, sess, ocr, cfg):
            ok += 1; print(f"OK {i}/{len(files)} {f.name} -> {out.name}")
        else:
            print(f"SKIP {f.name}")
    print(f"Done {ok}/{len(files)}")

if __name__ == "__main__":
    main()
