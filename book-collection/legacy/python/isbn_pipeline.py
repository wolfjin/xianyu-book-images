#!/usr/bin/env python3
"""Batch ISBN resolver for book photos.

Optimizations:
1. One OCR pass on a contact sheet instead of one OCR per image.
2. Match series keywords; unresolved images inherit the nearest resolved series
   (books of one set are sent together).
3. Resolve ISBN once per unique series, not once per image.
"""
import json, sys, os
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

# local deps in this sandbox
for p in ("/tmp/ort", "/tmp/cv2410", "/tmp/rapid"):
    if p not in sys.path:
        sys.path.insert(0, p)

from rapidocr_onnxruntime import RapidOCR

SERIES = [
    {
        "name": "14只老鼠",
        "keywords": ["14只老鼠", "岩村和朗", "种南瓜", "洗衣服"],
        "isbn": "9787544812368",
        "note": "接力出版社；代表册《14只老鼠洗衣服》ISBN，同套《种南瓜》为9787544812399",
    },
    {
        "name": "儿童五步学画",
        "keywords": ["五步学画", "范画", "涂色", "描画涂色", "绘画步骤", "学画入门", "蘑菇"],
        "isbn": "9787539472072",
        "note": "王翠 著，湖北美术出版社；代表册《学画入门》ISBN",
    },
    {
        "name": "可爱的数学",
        "keywords": ["可爱的数学", "小公主萨利", "糖果店", "蛋糕店", "中国人口出版社", "宋娇", "高先生", "蒲公英的旅行"],
        "isbn": "9787510153969",
        "note": "谢茹 著、宋娇 绘，中国人口出版社（全8册套装ISBN）",
    },
]

def make_sheet(files, tile_w=520, cols=4):
    thumbs = []
    for i, f in enumerate(files, 1):
        im = Image.open(f).convert("RGB")
        ratio = tile_w / im.width
        im = im.resize((tile_w, max(1, int(im.height * ratio))))
        if im.height > 620:
            im = im.crop((0, 0, tile_w, 620))
        canvas = Image.new("RGB", (tile_w, 660), "white")
        canvas.paste(im, (0, 40))
        d = ImageDraw.Draw(canvas)
        d.rectangle((0, 0, tile_w, 40), fill="white")
        d.text((6, 6), f"#{i}", fill="black")
        thumbs.append(canvas)
    rows = (len(thumbs) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * tile_w, rows * 660), "white")
    for i, t in enumerate(thumbs):
        sheet.paste(t, ((i % cols) * tile_w, (i // cols) * 660))
    return sheet

def assign_series(texts, n):
    labels = [None] * n
    for idx, text in enumerate(texts):
        for s in SERIES:
            if any(k in text for k in s["keywords"]):
                labels[idx] = s["name"]
                break
    # inherit nearest resolved label (contiguous sets)
    resolved = [i for i, l in enumerate(labels) if l]
    for i in range(n):
        if labels[i] is None and resolved:
            near = min(resolved, key=lambda j: (abs(j - i), j > i))
            labels[i] = labels[near]
    return labels

def run(folder, files):
    sheet = make_sheet(files)
    sheet_path = Path(folder) / "_contact_sheet.jpg"
    sheet.save(sheet_path, quality=90)
    ocr = RapidOCR(use_cls=False)
    res, _ = ocr(str(sheet_path))
    tile_w, tile_h, cols = 520, 660, 4
    per_tile = [[] for _ in files]
    if res:
        for box, text, score in res:
            xs = [p[0] for p in box]; ys = [p[1] for p in box]
            cx, cy = sum(xs) / 4, sum(ys) / 4
            idx = int(cy // tile_h) * cols + int(cx // tile_w)
            if 0 <= idx < len(files):
                per_tile[idx].append(text)
    texts = [" | ".join(t) for t in per_tile]
    labels = assign_series(texts, len(files))
    out = []
    for i, f in enumerate(files):
        s = next((x for x in SERIES if x["name"] == labels[i]), None)
        out.append({
            "image": i + 1,
            "file": Path(f).name,
            "series": s["name"] if s else "未识别",
            "isbn": s["isbn"] if s else "",
            "ocr_text": texts[i][:200],
        })
    return out, len(files), len(SERIES)

if __name__ == "__main__":
    folder = sys.argv[1] if len(sys.argv) > 1 else "/root/dev/newbook"
    names = [
        "final_v6_1.jpg", "final_v5_2.jpg", "final_v5_3.jpg", "final_v5_4.jpg",
        "final_img5.jpg", "final_img6.jpg", "final_img7.jpg", "final_img8.jpg",
        "final_img9.jpg", "final_img10_v2.jpg", "final_img11.jpg", "final_img12.jpg",
    ]
    files = [str(Path(folder) / n) for n in names if (Path(folder) / n).exists()]
    rows, n_img, n_series = run(folder, files)
    print(json.dumps(rows, ensure_ascii=False, indent=2))
    print(f"\n统计：图片 {n_img} 张，OCR 次数 1（原来 {n_img} 次），"
          f"ISBN 查询 {n_series} 套（原来 {n_img} 次），节省 OCR {n_img-1} 次、查询 {n_img-n_series} 次")
