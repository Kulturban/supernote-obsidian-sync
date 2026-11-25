"""Unit tests for single-file sync (--file) and generalized custom OCR instruction tabs."""

from __future__ import annotations

import importlib
import json
import sys
from pathlib import Path

import pytest


REPO_ROOT = Path(__file__).resolve().parents[1]
SRC_DIR = REPO_ROOT / "src"
MODULE_NAME = "supernote_obsidian_sync"


@pytest.fixture
def load_sync_module(monkeypatch: pytest.MonkeyPatch, tmp_path: Path):
    test_home = tmp_path / "home"
    monkeypatch.setenv("HOME", str(test_home))
    monkeypatch.syspath_prepend(str(SRC_DIR))

    def load(config: dict | None = None):
        app_support = test_home / "Library" / "Application Support" / "Supernote Obsidian Sync"
        app_support.mkdir(parents=True, exist_ok=True)
        if config is not None:
            (app_support / "config.json").write_text(json.dumps(config), encoding="utf-8")

        sys.modules.pop(MODULE_NAME, None)
        importlib.invalidate_caches()
        return importlib.import_module(MODULE_NAME)

    yield load
    sys.modules.pop(MODULE_NAME, None)


def test_custom_ocr_instructions_apply_to_all_providers_and_fingerprints(
    load_sync_module,
) -> None:
    module = load_sync_module(
        {
            "custom_ocr_instructions": [
                {
                    "id": "task-conversion",
                    "name": "Task Conversion",
                    "enabled": True,
                    "instruction": "Convert # lines to tasks.",
                },
                {
                    "id": "math-rules",
                    "name": "Math Rules",
                    "enabled": True,
                    "instruction": "Use LaTeX for integrals.",
                },
                {
                    "id": "disabled-tab",
                    "name": "Disabled Tab",
                    "enabled": False,
                    "instruction": "NEVER INCLUDE THIS",
                },
            ]
        }
    )

    composed = module.compose_custom_ocr_instruction()
    assert "- Task Conversion: Convert # lines to tasks." in composed
    assert "- Math Rules: Use LaTeX for integrals." in composed
    assert "NEVER INCLUDE THIS" not in composed

    # Included in Cloud VLM prompt, Qwen3-VL prompt, AND olmocr2 prompt
    assert "Use LaTeX for integrals." in module.build_cloud_vlm_ocr_prompt()
    assert "Use LaTeX for integrals." in module.resolve_local_ollama_prompt("qwen3-vl:8b-instruct")
    assert "Use LaTeX for integrals." in module.resolve_local_ollama_prompt("richardyoung/olmocr2:7b-q8")

    # Changing instructions invalidates fingerprint across all providers
    fp_mistral_before = module.ocr_settings_fingerprint("mistral")
    fp_gemini_before = module.ocr_settings_fingerprint("gemini")
    fp_ollama_before = module.ocr_settings_fingerprint("local_ollama")
    fp_hybrid_before = module.ocr_settings_fingerprint("hybrid_marker_olmocr")

    module.CUSTOM_OCR_INSTRUCTIONS[1]["enabled"] = False

    assert module.ocr_settings_fingerprint("mistral") != fp_mistral_before
    assert module.ocr_settings_fingerprint("gemini") != fp_gemini_before
    assert module.ocr_settings_fingerprint("local_ollama") != fp_ollama_before
    assert module.ocr_settings_fingerprint("hybrid_marker_olmocr") != fp_hybrid_before


def test_disabling_task_conversion_tab_disables_hash_task_conversion(
    load_sync_module,
) -> None:
    module_enabled = load_sync_module(
        {
            "custom_ocr_instructions": [
                {
                    "id": "task-conversion",
                    "name": "Task Conversion",
                    "enabled": True,
                    "instruction": "Convert # lines to tasks.",
                }
            ]
        }
    )
    assert module_enabled.convert_hash_lines_to_tasks("# Buy milk") == "- [ ] #task Buy milk"

    module_disabled = load_sync_module(
        {
            "custom_ocr_instructions": [
                {
                    "id": "task-conversion",
                    "name": "Task Conversion",
                    "enabled": False,
                    "instruction": "Convert # lines to tasks.",
                }
            ]
        }
    )
    assert module_disabled.convert_hash_lines_to_tasks("# Buy milk") == "# Buy milk"


def test_scan_once_with_file_filter_syncs_only_selected_note(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    source_dir = tmp_path / "Supernote" / "Work"
    source_dir.mkdir(parents=True)
    note_a = source_dir / "Alpha.note"
    note_b = source_dir / "Beta.note"
    note_a.write_bytes(b"alpha-bytes")
    note_b.write_bytes(b"beta-bytes")

    vault_dir = tmp_path / "Vault"
    vault_dir.mkdir()

    module = load_sync_module(
        {
            "vault_dir": str(vault_dir),
            "open_requires_obsidian_running": False,
            "file_stability_wait_seconds": 0,
            "notebooks": [
                {
                    "name": "Work",
                    "source_dir": str(source_dir),
                    "obsidian_note_folder": "Work",
                    "attachment_folder": "Attachments/Work",
                    "state_file": "processed_work.json",
                }
            ],
        }
    )

    processed: list[Path] = []
    monkeypatch.setattr(module, "is_file_stable", lambda *_args, **_kwargs: True)
    monkeypatch.setattr(module, "process_note", lambda note: processed.append(note))

    module.scan_once(folder_name="Work", note_file_filter=str(note_b))
    assert processed == [note_b]

    # Also works by filename or stem
    processed.clear()
    module.scan_once(folder_name="Work", note_file_filter="Alpha")
    assert processed == [note_a]

    # Missing file raises a clear SystemExit
    with pytest.raises(SystemExit, match="Note file not found"):
        module.scan_once(folder_name="Work", note_file_filter="DoesNotExist.note")


def test_cloud_ocr_skips_blank_pages_locally_without_external_upload(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    fitz = pytest.importorskip("fitz")
    module = load_sync_module(
        {
            "ocr_provider": "gemini",
            "gemini_api_key": "gem-test-key",
        }
    )

    pdf_file = tmp_path / "blank_and_written.pdf"
    doc = fitz.open()
    try:
        # Page 1: completely blank
        doc.new_page(width=400, height=500)
        # Page 2: has text
        p2 = doc.new_page(width=400, height=500)
        p2.insert_text((40, 80), "Written content on page 2", fontsize=16)
        doc.save(pdf_file)
    finally:
        doc.close()

    api_calls: list[int] = []

    def fake_call_cloud(provider: str, image_bytes: bytes, page_number: int, model: str, api_key: str):
        api_calls.append(page_number)
        return f"Transcribed page {page_number}", []

    monkeypatch.setattr(module, "call_cloud_vlm_ocr_page", fake_call_cloud)

    transcriptions, _ = module.cloud_vlm_ocr_selected_pdf_pages(
        pdf_file,
        [1, 2],
        "gemini",
        tmp_path / "extracted_visuals",
        "Attachments/Note",
    )

    # Page 1 was blank -> skipped locally without calling external cloud API!
    assert api_calls == [2]
    assert transcriptions[1] == ""
    assert transcriptions[2] == "Transcribed page 2"


def test_discover_syncable_files_includes_pdfs_and_standalone_marks(
    load_sync_module,
    tmp_path: Path,
) -> None:
    fitz = pytest.importorskip("fitz")
    module = load_sync_module()

    source_dir = tmp_path / "Supernote" / "Reading"
    source_dir.mkdir(parents=True)

    note_file = source_dir / "Notes.note"
    note_file.write_bytes(b"note-bytes")

    annotated_pdf = source_dir / "Paper.pdf"
    annotated_mark = source_dir / "Paper.pdf.mark"
    standalone_mark = source_dir / "CloudOnly.pdf.mark"

    doc = fitz.open()
    try:
        p = doc.new_page(width=300, height=400)
        p.insert_text((30, 60), "Base PDF text", fontsize=14)
        doc.save(annotated_pdf)
    finally:
        doc.close()

    annotated_mark.write_bytes(b"mark-bytes")
    standalone_mark.write_bytes(b"standalone-mark-bytes")

    discovered = module.discover_syncable_files_in_source(source_dir)
    assert discovered == [standalone_mark, note_file, annotated_pdf]


def test_convert_annotated_pdf_supports_annotated_only_all_pages_color_and_bw(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    fitz = pytest.importorskip("fitz")
    from PIL import Image

    module = load_sync_module(
        {
            "annotated_pdf_pages_mode": "annotated_only",
            "annotated_pdf_color_mode": "color",
        }
    )

    source_pdf = tmp_path / "Article.pdf"
    source_mark = tmp_path / "Article.pdf.mark"
    source_mark.write_bytes(b"fake-mark")

    doc = fitz.open()
    try:
        for idx in range(1, 4):
            page = doc.new_page(width=300, height=400)
            page.insert_text((30, 50), f"PDF Page {idx}", fontsize=14, color=(0.8, 0.1, 0.1))
        doc.save(source_pdf)
    finally:
        doc.close()

    overlay_img = Image.new("RGBA", (300, 400), (0, 0, 0, 0))
    for x in range(40, 120):
        for y in range(90, 110):
            overlay_img.putpixel((x, y), (20, 85, 215, 255))
    import io
    buf = io.BytesIO()
    overlay_img.save(buf, format="PNG")
    overlay_bytes = buf.getvalue()

    def fake_extract_overlays(mark_file: Path, color_mode: str = "color"):
        assert mark_file == source_mark
        return {2: overlay_bytes}

    monkeypatch.setattr(module, "extract_mark_page_overlays", fake_extract_overlays)

    # 1. Only annotated pages + Color
    out_annotated_only = tmp_path / "out_annotated_only.pdf"
    module.convert_annotated_pdf_to_pdf(
        source_pdf,
        out_annotated_only,
        pages_mode="annotated_only",
        color_mode="color",
    )
    with fitz.open(out_annotated_only) as exported:
        assert len(exported) == 1
        assert "PDF Page 2" in exported[0].get_text("text")

    # 2. All pages + Black & White
    out_all_bw = tmp_path / "out_all_bw.pdf"
    module.convert_annotated_pdf_to_pdf(
        source_pdf,
        out_all_bw,
        pages_mode="all_pages",
        color_mode="bw",
    )
    with fitz.open(out_all_bw) as exported_bw:
        assert len(exported_bw) == 3
        pix = exported_bw[1].get_pixmap(alpha=False)
        # Verify grayscale rendering (R == G == B across sampled pixels)
        sample = pix.pixel(60, 100)
        assert sample[0] == sample[1] == sample[2]

    # 3. Changing pages_mode or color_mode changes note_state_signature
    sig_annotated_color = module.note_state_signature(source_pdf)
    module.ANNOTATED_PDF_PAGES_MODE = "all_pages"
    sig_all_color = module.note_state_signature(source_pdf)
    module.ANNOTATED_PDF_COLOR_MODE = "bw"
    sig_all_bw = module.note_state_signature(source_pdf)

    assert len({sig_annotated_color, sig_all_color, sig_all_bw}) == 3


def test_sync_edit_mode_regions_mask_ocr_crop_images_and_reset_when_page_changes(
    load_sync_module,
    tmp_path: Path,
) -> None:
    fitz = pytest.importorskip("fitz")
    from PIL import Image

    module = load_sync_module()

    note_file = tmp_path / "Lecture.note"
    note_file.write_bytes(b"note-v1")

    pdf_file = tmp_path / "Lecture.pdf"
    doc = fitz.open()
    try:
        # Page 1: top drawing region, middle normal text, bottom ignored region
        p1 = doc.new_page(width=400, height=600)
        p1.draw_rect(fitz.Rect(40, 40, 200, 140), color=(0.1, 0.2, 0.8), fill=(0.1, 0.2, 0.8))
        p1.insert_text((40, 280), "Keep this normal OCR line", fontsize=14, color=(0, 0, 0))
        p1.draw_rect(fitz.Rect(40, 420, 300, 540), color=(0.8, 0.1, 0.1), fill=(0.8, 0.1, 0.1))

        # Page 2: untouched page
        p2 = doc.new_page(width=400, height=600)
        p2.insert_text((40, 120), "Page 2 content", fontsize=14, color=(0, 0, 0))
        doc.save(pdf_file)
    finally:
        doc.close()

    base_hashes = module.render_pdf_page_hashes(pdf_file)
    assert len(base_hashes) == 2

    # Save manual Sync Edit Mode regions for Page 1 with its current page_hash
    regions_payload = {
        "schema_version": 1,
        "note_path": str(note_file.resolve()),
        "updated_at": "2026-11-24T18:30:00Z",
        "pages": [
            {
                "page_number": 1,
                "page_hash": base_hashes[0],
                "regions": [
                    {
                        "id": "img-1",
                        "kind": "image",
                        "box_2d": [50, 80, 250, 520],
                    },
                    {
                        "id": "ign-1",
                        "kind": "ignore",
                        "box_2d": [680, 80, 920, 780],
                    },
                ],
            }
        ],
    }
    module.save_edit_regions(note_file, regions_payload)

    # 1. Valid regions are loaded while page 1 hash matches
    valid_by_page = module.resolve_valid_edit_regions_by_page(note_file, base_hashes)
    assert 1 in valid_by_page
    assert len(valid_by_page[1]) == 2

    # 2. Masking whites out both the image region and the ignore region
    with fitz.open(pdf_file) as opened:
        pix = opened[0].get_pixmap(matrix=fitz.Matrix(200 / 72, 200 / 72), alpha=False)
        raw_png = pix.tobytes("png")

    masked_png = module.mask_page_image_bytes_for_ocr(raw_png, valid_by_page[1])
    import io
    with Image.open(io.BytesIO(masked_png)) as masked_img:
        w, h = masked_img.size
        # Sample inside top image region (x=20%, y=15%) -> whited out
        assert masked_img.getpixel((int(w * 0.20), int(h * 0.15))) == (255, 255, 255)
        # Sample inside bottom ignore region (x=20%, y=80%) -> whited out
        assert masked_img.getpixel((int(w * 0.20), int(h * 0.80))) == (255, 255, 255)

    # 3. Cropping manual image regions saves only the `image` region (not `ignore`)
    extracted_dir = tmp_path / "extracted_visuals"
    embeds, filenames = module.extract_manual_image_regions_for_page(
        raw_png,
        valid_by_page[1],
        1,
        extracted_dir,
        "Attachments/Lecture",
    )
    assert filenames == ["page-001-manual-001.jpeg"]
    assert embeds == ["![[Attachments/Lecture/extracted_visuals/page-001-manual-001.jpeg]]"]
    assert (extracted_dir / "page-001-manual-001.jpeg").is_file()

    # 4. If Page 1 is modified on Supernote, its hash changes and old regions are automatically dropped
    modified_hashes = ["different_page_1_hash", base_hashes[1]]
    after_page_change = module.resolve_valid_edit_regions_by_page(note_file, modified_hashes)
    assert 1 not in after_page_change

    # 5. Custom note name and custom Obsidian vault folder overrides
    regions_payload["custom_note_name"] = "Vorlesung 1 - Zusammenfassung.md"
    regions_payload["custom_obsidian_folder"] = "Studium/Semester 2"
    module.save_edit_regions(note_file, regions_payload)

    assert module.safe_name(note_file) == "Vorlesung 1 - Zusammenfassung"
    assert module.resolve_note_obsidian_folder_rel(note_file) == "Studium/Semester 2"
    assert module.resolve_note_markdown_path(note_file) == (
        module.VAULT_DIR / "Studium" / "Semester 2" / "Vorlesung 1 - Zusammenfassung.md"
    )


def test_prepend_ocr_by_header_places_provider_at_top_of_note(
    load_sync_module,
) -> None:
    module = load_sync_module(
        {
            "ocr_provider": "gemini",
            "ocr_model": "gemini-4-hydrogen",
            "local_ollama_model": "qwen3-vl:8b-instruct",
        }
    )

    body = "## Page 1\n\nHello from Supernote\n"
    with_gemini = module.prepend_ocr_by_header(body, "gemini")
    assert with_gemini.startswith("OCR by: Google Gemini (gemini-4-hydrogen)\n\n## Page 1")

    # Re-applying with a different provider replaces the top line without duplicating it
    with_hybrid = module.prepend_ocr_by_header(with_gemini, "hybrid_marker_olmocr")
    assert with_hybrid.startswith("OCR by: Local Ollama + Visuals (qwen3-vl:8b-instruct)\n\n## Page 1")
    assert with_hybrid.count("OCR by:") == 1


def test_local_ollama_preprocessing_trims_whitespace_and_skips_blank_pages(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    fitz = pytest.importorskip("fitz")
    from PIL import Image
    import io

    module = load_sync_module(
        {
            "ocr_provider": "local_ollama",
            "local_ollama_model": "qwen3-vl:8b-instruct",
        }
    )

    # 1. Verify whitespace trimming significantly shrinks a partially-written page
    canvas = Image.new("RGB", (1200, 1600), (255, 255, 255))
    for x in range(100, 420):
        for y in range(120, 260):
            canvas.putpixel((x, y), (30, 30, 30))
    raw_buf = io.BytesIO()
    canvas.save(raw_buf, format="PNG")

    processed_bytes, (proc_w, proc_h) = module.preprocess_local_ollama_page_image_bytes(
        raw_buf.getvalue()
    )
    assert 320 <= proc_w <= 400
    assert 140 <= proc_h <= 220

    # 2. Verify blank pages are skipped locally without calling Ollama HTTP endpoint
    pdf_file = tmp_path / "local_blank_and_text.pdf"
    doc = fitz.open()
    try:
        doc.new_page(width=400, height=600)  # Page 1: blank
        p2 = doc.new_page(width=400, height=600)  # Page 2: has content in top third
        p2.insert_text((40, 80), "Handwritten note line", fontsize=16)
        doc.save(pdf_file)
    finally:
        doc.close()

    http_calls: list[dict] = []

    class FakeResponse:
        ok = True
        status_code = 200
        text = ""

        def json(self):
            return {
                "message": {"content": "Transcribed page 2"},
                "prompt_eval_count": 120,
                "eval_count": 8,
                "done_reason": "stop",
            }

    def fake_post(url: str, **kwargs):
        http_calls.append({"url": url, "json": kwargs.get("json")})
        return FakeResponse()

    monkeypatch.setattr(module.requests, "post", fake_post)

    result = module.ollama_ocr_selected_pdf_pages(pdf_file, [1, 2])
    assert result[1] == ""
    assert result[2] == "Transcribed page 2"
    assert len(http_calls) == 1
    assert http_calls[0]["json"]["options"]["temperature"] == 0.0


def test_vertical_image_placement_tall_page_split_and_pdf_text_hint(
    load_sync_module,
) -> None:
    from PIL import Image
    import io

    module = load_sync_module()

    # 1. Vertical image placement puts top image before text, middle image between paragraphs
    md = "First paragraph\n\nSecond paragraph\n\nThird paragraph"
    regions = [
        {"id": "img-top", "kind": "image", "box_2d": [20, 100, 120, 400], "caption": "Top Sketch"},
        {"id": "img-mid", "kind": "image", "box_2d": [450, 100, 550, 400], "caption": "Middle Diagram"},
    ]
    embeds = [
        "![[top.jpeg]]\n*Top Sketch*",
        "![[mid.jpeg]]\n*Middle Diagram*",
    ]
    placed = module.insert_manual_images_by_vertical_position(md, regions, embeds)
    assert placed.index("![[top.jpeg]]") < placed.index("First paragraph")
    assert placed.index("First paragraph") < placed.index("![[mid.jpeg]]") < placed.index("Third paragraph")

    # 2. Tall densely written page splits into 2 strips at a clean whitespace gap
    tall = Image.new("RGB", (400, 1400), (255, 255, 255))
    # Draw ink bands on top half (100..620) and bottom half (740..1300), leaving clean gap around y=680
    for y in range(100, 620, 20):
        for x in range(40, 360):
            tall.putpixel((x, y), (20, 20, 20))
    for y in range(740, 1300, 20):
        for x in range(40, 360):
            tall.putpixel((x, y), (20, 20, 20))
    buf = io.BytesIO()
    tall.save(buf, format="PNG")
    strips = module.split_tall_page_image_into_strips(buf.getvalue(), min_height_px=1100)
    assert len(strips) == 2

    # 3. Embedded PDF text hint is appended locally when printed text is present
    hinted = module.build_local_ollama_prompt_with_pdf_text_hint(
        "Base prompt",
        "Vorlesung Psychomotorik — Kapitel 4: Gleichgewicht und Wahrnehmung",
    )
    assert "Reference printed text extracted locally" in hinted
    assert "Psychomotorik" in hinted






