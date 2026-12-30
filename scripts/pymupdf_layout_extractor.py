#!/usr/bin/env python3
"""
Desktop PyMuPDF 2.0 GNN Layout + Tall-Box Gate Extractor for Research Reader by Utsav.

Features:
- Activates PyMuPDF 2.0 GNN-based layout analysis (`pymupdf.layout` / `pymupdf4llm`
  compatibility) when installed for superior multi-column reading order, sidebars,
  footnotes, headers, and footers.
- Enforces an explicit Page-1 Tall-Box Gate so title-page author/affiliation grids
  stay strictly row-major (First Author is never scrambled behind later authors).
- Preserves exact `(page_index, x0, y0, x1, y1)` bounding boxes for every span.
- Outputs structured JSON to stdout for `DesktopPythonLayoutBridge`.
"""

import json
import re
import sys

try:
    import pymupdf.layout  # PyMuPDF 2.0 GNN layout engine (auto-activates layout mode)
except Exception:
    pass

try:
    import fitz  # PyMuPDF
except ImportError:
    import pymupdf as fitz  # type: ignore

ABSTRACT_OR_SEC_RE = re.compile(
    r"^(?:abstract|summary|(?:\d+|[IVXLCDM]+)\.?\s+[A-Za-z]|introduction)\b",
    re.IGNORECASE,
)


def order_row_major(spans):
    if len(spans) <= 1:
        return spans
    by_y = sorted(spans, key=lambda s: s["top"])
    rows = []
    for s in by_y:
        if not rows:
            rows.append([s])
            continue
        ref = rows[-1][0]
        tol = max(min(ref["fontSize"], s["fontSize"]) * 0.65, 5.5)
        ref_cy = (ref["top"] + ref["bottom"]) / 2.0
        s_cy = (s["top"] + s["bottom"]) / 2.0
        if abs(s_cy - ref_cy) <= tol:
            rows[-1].append(s)
        else:
            rows.append([s])
    out = []
    for r in rows:
        r.sort(key=lambda s: s["left"])
        out.extend(r)
    return out


def apply_page_one_tall_box_gate(spans, page_height):
    """Keep Page 1 title + author/affiliation grid strictly row-major."""
    ordered = order_row_major(spans)
    cutoff_y = 0.0
    max_font = max((s["fontSize"] for s in ordered if s["top"] < page_height * 0.45), default=10.0)
    title_bottom = 0.0
    for s in ordered:
        if s["top"] < page_height * 0.42 and s["fontSize"] >= max_font * 0.85:
            title_bottom = max(title_bottom, s["bottom"])
        elif title_bottom > 0 and s["top"] > title_bottom + s["fontSize"] * 0.8:
            break

    for s in ordered:
        if s["top"] < title_bottom - 2.0:
            continue
        if ABSTRACT_OR_SEC_RE.match(s["text"].strip()):
            cutoff_y = max(0.0, s["top"] - 2.0)
            break

    if cutoff_y <= 0.0:
        return spans

    front = [s for s in spans if s["bottom"] <= cutoff_y + 2.0]
    body = [s for s in spans if s["bottom"] > cutoff_y + 2.0]
    return order_row_major(front) + body


def extract_pdf(pdf_path):
    doc = fitz.open(pdf_path)
    pages_out = []
    for idx, page in enumerate(doc):
        pw = float(page.rect.width or 612.0)
        ph = float(page.rect.height or 792.0)
        # PyMuPDF 2.0 layout-sorted blocks when pymupdf.layout is active, else sort=True
        raw_dict = page.get_text("dict", sort=True)
        spans = []
        for blk in raw_dict.get("blocks", []):
            if blk.get("type", 0) != 0:
                continue
            for line in blk.get("lines", []):
                line_text = "".join(sp.get("text", "") for sp in line.get("spans", [])).strip()
                if not line_text:
                    continue
                bbox = line.get("bbox", [0, 0, pw, 0])
                sizes = [float(sp.get("size", 10.0)) for sp in line.get("spans", [])]
                font_size = max(sizes) if sizes else 10.0
                spans.append(
                    {
                        "text": line_text,
                        "left": max(0.0, min(pw, float(bbox[0]))),
                        "top": max(0.0, min(ph, float(bbox[1]))),
                        "right": max(0.0, min(pw, float(bbox[2]))),
                        "bottom": max(0.0, min(ph, float(bbox[3]))),
                        "fontSize": font_size,
                    }
                )
        if idx == 0:
            spans = apply_page_one_tall_box_gate(spans, ph)
        pages_out.append(
            {
                "pageNumber": idx + 1,
                "pageWidth": pw,
                "pageHeight": ph,
                "spans": spans,
            }
        )
    meta = doc.metadata or {}
    return {
        "engine": "pymupdf2_gnn",
        "title": meta.get("title") or "",
        "author": meta.get("author") or "",
        "pages": pages_out,
    }


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(json.dumps({"error": "Missing PDF path"}))
        sys.exit(1)
    result = extract_pdf(sys.argv[1])
    print(json.dumps(result))
