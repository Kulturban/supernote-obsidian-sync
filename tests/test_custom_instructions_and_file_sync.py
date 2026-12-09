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
                    "id": "example-light-cleanup",
                    "name": "Light Cleanup",
                    "enabled": True,
                    "instruction": "Fix only obvious spelling errors.",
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
    assert "- Light Cleanup: Fix only obvious spelling errors." in composed
    assert "- Math Rules: Use LaTeX for integrals." in composed
    assert "NEVER INCLUDE THIS" not in composed

    # Included in Cloud VLM prompt, Qwen3-VL prompt, AND olmocr2 prompt
    assert "Use LaTeX for integrals." in module.build_cloud_vlm_ocr_prompt()
    assert "Use LaTeX for integrals." in module.resolve_local_ollama_prompt("qwen3-vl:8b-instruct")
    assert "Use LaTeX for integrals." in module.resolve_local_ollama_prompt("richardyoung/olmocr2:7b-q8")

    # Changing custom instructions invalidates VLM/local fingerprints,
    # while Mistral (/v1/ocr) stays invariant because it ignores custom prompts.
    fp_mistral_before = module.ocr_settings_fingerprint("mistral")
    fp_gemini_before = module.ocr_settings_fingerprint("gemini")
    fp_ollama_before = module.ocr_settings_fingerprint("local_ollama")
    fp_hybrid_before = module.ocr_settings_fingerprint("hybrid_marker_olmocr")

    module.CUSTOM_OCR_INSTRUCTIONS[1]["enabled"] = False

    assert module.ocr_settings_fingerprint("mistral") == fp_mistral_before
    assert module.ocr_settings_fingerprint("gemini") != fp_gemini_before
    assert module.ocr_settings_fingerprint("local_ollama") != fp_ollama_before
    assert module.ocr_settings_fingerprint("hybrid_marker_olmocr") != fp_hybrid_before


def test_unmodified_legacy_task_conversion_prompt_is_ignored_while_custom_prompts_kept(
    load_sync_module,
) -> None:
    module = load_sync_module(
        {
            "custom_ocr_instructions": [
                {
                    "id": "task-conversion",
                    "name": "Task Conversion",
                    "enabled": True,
                    "instruction": (
                        "If a handwritten line starts with '#', convert it into an Obsidian "
                        "task checkbox line: '- [ ] #task <text>' (preserving the original task text)."
                    ),
                },
                {
                    "id": "user-custom",
                    "name": "Lab Formatting",
                    "enabled": True,
                    "instruction": "Preserve chemical equations exactly.",
                },
            ]
        }
    )

    assert len(module.CUSTOM_OCR_INSTRUCTIONS) == 1
    assert module.CUSTOM_OCR_INSTRUCTIONS[0]["name"] == "Lab Formatting"
    composed = module.compose_custom_ocr_instruction()
    assert "Preserve chemical equations exactly." in composed
    assert "#task" not in composed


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


def test_sync_when_obsidian_required_and_not_running_reports_clear_reason(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    source_dir = tmp_path / "Supernote" / "Work"
    source_dir.mkdir(parents=True)
    note_a = source_dir / "Alpha.note"
    note_a.write_bytes(b"alpha-bytes")

    vault_dir = tmp_path / "Vault"
    vault_dir.mkdir()

    module = load_sync_module(
        {
            "vault_dir": str(vault_dir),
            "open_requires_obsidian_running": True,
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
    monkeypatch.setattr(module, "is_obsidian_running", lambda: False)
    monkeypatch.setattr(module, "process_note", lambda note: processed.append(note))

    # Background scan_once skips cleanly without falsely claiming the file was not found
    module.scan_once(folder_name="Work", note_file_filter=str(note_a))
    assert processed == []

    # Manual sync_now_with_summary (full or single-file) fails with a clear Obsidian message
    with pytest.raises(SystemExit, match="Obsidian is not running"):
        module.sync_now_with_summary(folder_name="Work", note_file_filter=str(note_a))

    with pytest.raises(SystemExit, match="Obsidian is not running"):
        module.sync_now_with_summary()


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
        "Lecture Notes — Chapter 4: Motion and Perception",
    )
    assert "Reference printed text extracted locally" in hinted
    assert "Perception" in hinted


def test_detect_blank_note_pages_skips_template_only_pages_for_local_and_cloud_ocr(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    fitz = pytest.importorskip("fitz")
    from PIL import Image
    import supernotelib
    from supernotelib import converter as sn_converter

    module = load_sync_module(
        {
            "ocr_provider": "local_ollama",
            "local_ollama_model": "qwen3-vl:8b-instruct",
        }
    )
    monkeypatch.setattr(module, "OBSIDIAN_NOTE_DIR", tmp_path / "vault" / "notes")

    note_file = tmp_path / "source" / "LinedNotebook.note"
    note_file.parent.mkdir(parents=True, exist_ok=True)
    note_file.write_bytes(b"mock-note")

    # Flattened PDF where EVERY page has dark ruled template lines (exceeds 0.03% ink),
    # so pixel-only checks on the PDF cannot tell page 2/3 are blank.
    pdf_file = tmp_path / "LinedNotebook.pdf"
    doc = fitz.open()
    try:
        for page_idx in range(3):
            page = doc.new_page(width=400, height=600)
            for y in range(60, 560, 28):
                page.draw_line((24, y), (376, y), color=(0.55, 0.55, 0.55), width=1.0)
            if page_idx == 0:
                page.insert_text((40, 80), "Actual handwritten notes", fontsize=16)
        doc.save(pdf_file)
    finally:
        doc.close()

    class FakePage:
        def is_layer_supported(self) -> bool:
            return True

    class FakeNotebook:
        def get_total_pages(self) -> int:
            return 3

        def get_page(self, _index: int):
            return FakePage()

    class FakeImageConverter:
        def __init__(self, _notebook, palette=None) -> None:
            pass

        def convert(self, page_index: int, visibility_overlay=None):
            assert visibility_overlay is not None
            assert visibility_overlay.get("BGLAYER") == sn_converter.VisibilityOverlay.INVISIBLE
            rgba = Image.new("RGBA", (200, 300), (0, 0, 0, 0))
            if page_index == 0:
                # Page 1: real dark ink strokes on foreground layer
                for x in range(20, 140):
                    for y in range(40, 52):
                        rgba.putpixel((x, y), (20, 20, 20, 255))
            elif page_index == 2:
                # Page 3: white-pen eraser strokes + tiny 5-pixel speck (< 32 pixels)
                for x in range(20, 160):
                    rgba.putpixel((x, 100), (255, 255, 255, 255))
                for x in range(10, 15):
                    rgba.putpixel((x, 10), (30, 30, 30, 255))
            return rgba

    monkeypatch.setattr(supernotelib, "load_notebook", lambda *_args, **_kwargs: FakeNotebook())
    monkeypatch.setattr(sn_converter, "ImageConverter", FakeImageConverter)

    blank_pages = module.detect_blank_note_pages(note_file, expected_page_count=3)
    assert blank_pages == {2, 3}

    # Incremental local Ollama must only OCR page 1 and set pages 2 & 3 to ""
    ollama_pages_requested: list[list[int]] = []

    def fake_ollama_selected(_pdf: Path, pages: list[int]) -> dict[int, str]:
        ollama_pages_requested.append(pages)
        return {p: f"Transcribed page {p}" for p in pages}

    monkeypatch.setattr(module, "ollama_ocr_selected_pdf_pages", fake_ollama_selected)
    transcriptions, reconciliation = module.incremental_ollama_page_transcriptions(
        pdf_file,
        note_file,
        "local_ollama",
        module.ocr_settings_fingerprint("local_ollama"),
    )
    assert ollama_pages_requested == [[1]]
    assert reconciliation["blank_note_pages"] == [2, 3]
    assert transcriptions == ["Transcribed page 1", "", ""]

    # Cloud VLM OCR must also skip blank template pages 2 & 3 locally without uploading
    cloud_module = load_sync_module(
        {
            "ocr_provider": "gemini",
            "gemini_api_key": "gem-test-key",
        }
    )
    monkeypatch.setattr(cloud_module, "OBSIDIAN_NOTE_DIR", tmp_path / "vault" / "cloud_notes")
    cloud_api_pages: list[int] = []

    def fake_call_cloud(provider: str, image_bytes: bytes, page_number: int, model: str, api_key: str):
        cloud_api_pages.append(page_number)
        return f"Cloud page {page_number}", []

    monkeypatch.setattr(cloud_module, "call_cloud_vlm_ocr_page", fake_call_cloud)
    cloud_md = cloud_module.cloud_vlm_ocr_pdf(
        pdf_file,
        tmp_path / "cloud_staged",
        "Attachments/LinedNotebook",
        note_file=note_file,
        provider="gemini",
    )
    assert cloud_api_pages == [1]
    assert "Cloud page 1" in cloud_md
    assert "Cloud page 2" not in cloud_md
    assert "Cloud page 3" not in cloud_md


def test_local_ollama_preprocessing_clears_faint_noise_and_skips_blank_page_and_strip(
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

    # 1. Faint gray paper/template noise (RGB 242) must be pulled to white BEFORE autocontrast
    noisy_canvas = Image.new("RGB", (400, 600), (255, 255, 255))
    for y in range(40, 560, 20):
        for x in range(30, 370):
            noisy_canvas.putpixel((x, y), (242, 242, 242))
    noisy_buf = io.BytesIO()
    noisy_canvas.save(noisy_buf, format="PNG")

    processed_bytes, _ = module.preprocess_local_ollama_page_image_bytes(noisy_buf.getvalue())
    assert module.is_page_blank_locally(processed_bytes) is True

    # 2. A PDF page containing only faint gray noise (RGB ~242) is skipped locally after preprocessing
    noisy_pdf = tmp_path / "faint_noise.pdf"
    doc = fitz.open()
    try:
        p1 = doc.new_page(width=400, height=600)
        p1.draw_rect(
            fitz.Rect(20, 20, 380, 580),
            color=(242 / 255.0, 242 / 255.0, 242 / 255.0),
            fill=(242 / 255.0, 242 / 255.0, 242 / 255.0),
        )
        p2 = doc.new_page(width=400, height=600)
        p2.insert_text((40, 80), "Real page 2 content", fontsize=16)
        doc.save(noisy_pdf)
    finally:
        doc.close()

    http_calls: list[dict] = []

    class FakeResponse:
        ok = True
        status_code = 200
        text = ""

        def json(self):
            return {
                "message": {"content": "Real page 2 content"},
                "prompt_eval_count": 100,
                "eval_count": 6,
                "done_reason": "stop",
            }

    def fake_post(url: str, **kwargs):
        http_calls.append({"url": url, "json": kwargs.get("json")})
        return FakeResponse()

    monkeypatch.setattr(module.requests, "post", fake_post)
    result = module.ollama_ocr_selected_pdf_pages(noisy_pdf, [1, 2])
    assert result[1] == ""
    assert result[2] == "Real page 2 content"
    assert len(http_calls) == 1

    # 3. Blank strips from split_tall_page_image_into_strips are skipped locally
    written_strip = Image.new("RGB", (300, 300), (255, 255, 255))
    for x in range(40, 200):
        for y in range(40, 80):
            written_strip.putpixel((x, y), (20, 20, 20))
    blank_strip = Image.new("RGB", (300, 300), (255, 255, 255))
    written_buf = io.BytesIO()
    blank_buf = io.BytesIO()
    written_strip.save(written_buf, format="PNG")
    blank_strip.save(blank_buf, format="PNG")

    monkeypatch.setattr(
        module,
        "split_tall_page_image_into_strips",
        lambda _bytes: [written_buf.getvalue(), blank_buf.getvalue()],
    )
    http_calls.clear()
    strip_result = module.ollama_ocr_selected_pdf_pages(noisy_pdf, [2])
    assert strip_result[2] == "Real page 2 content"
    assert len(http_calls) == 1


def test_hybrid_marker_and_qwen_fallback_skip_blank_pages_and_respect_disable_flag(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    fitz = pytest.importorskip("fitz")

    module = load_sync_module(
        {
            "ocr_provider": "hybrid_marker_olmocr",
            "local_ollama_model": "qwen3-vl:8b-instruct",
            "local_ollama_unload_after_note": False,
            "hybrid_qwen_visual_fallback": True,
        }
    )
    monkeypatch.setattr(module, "OBSIDIAN_NOTE_DIR", tmp_path / "vault" / "notes")

    note_file = tmp_path / "source" / "TwoPage.note"
    note_file.parent.mkdir(parents=True, exist_ok=True)
    note_file.write_bytes(b"mock-note")

    pdf_file = tmp_path / "TwoPage.pdf"
    doc = fitz.open()
    try:
        p1 = doc.new_page(width=400, height=500)
        p1.insert_text((40, 60), "Page one notes", fontsize=14)
        doc.new_page(width=400, height=500)  # Page 2: blank
        doc.save(pdf_file)
    finally:
        doc.close()

    ollama_pages: list[int] = []
    marker_pages: list[int] = []
    qwen_fallback_pages: list[int] = []

    class FakeResponse:
        ok = True
        status_code = 200
        text = ""

        def __init__(self, payload: dict) -> None:
            self._payload = payload

        def json(self):
            return self._payload

    def fake_post(url: str, **kwargs):
        payload = kwargs["json"]
        if payload.get("keep_alive") == 0:
            return FakeResponse({"done": True})
        content = payload["messages"][0]["content"]
        if "box_2d" in content:
            qwen_fallback_pages.append(len(qwen_fallback_pages) + 1)
            return FakeResponse({"message": {"content": '{"visuals": []}'}})
        ollama_pages.append(len(ollama_pages) + 1)
        return FakeResponse(
            {
                "message": {"content": "Page one notes"},
                "prompt_eval_count": 90,
                "eval_count": 5,
                "done_reason": "stop",
            }
        )

    def fake_marker_for_page(_pdf: Path, marker_dir: Path, page_number: int) -> None:
        marker_pages.append(page_number)
        marker_dir.mkdir(parents=True, exist_ok=True)
        (marker_dir / "result.md").write_text("", encoding="utf-8")

    monkeypatch.setattr(module.requests, "post", fake_post)
    monkeypatch.setattr(module, "run_hybrid_marker_for_page", fake_marker_for_page)

    hybrid_md = module.hybrid_marker_olmocr_pdf(
        pdf_file,
        tmp_path / "staged",
        "Attachments/TwoPage",
        note_file=note_file,
    )
    assert ollama_pages == [1]
    assert marker_pages == [1]
    assert qwen_fallback_pages == [1]
    assert "Page one notes" in hybrid_md

    # Direct extract_qwen_fallback_visuals_for_pages also skips blank page 2 locally
    qwen_fallback_pages.clear()
    module.extract_qwen_fallback_visuals_for_pages(
        pdf_file,
        [1, 2],
        ["Page one notes", ""],
        tmp_path / "staged" / "extracted_visuals",
        "Attachments/TwoPage",
    )
    assert len(qwen_fallback_pages) == 1

    # Disabling local_ollama_skip_blank_pages sends blank pages and updates fingerprint
    fp_enabled = module.ocr_settings_fingerprint("local_ollama")
    disabled_module = load_sync_module(
        {
            "ocr_provider": "local_ollama",
            "local_ollama_model": "qwen3-vl:8b-instruct",
            "local_ollama_skip_blank_pages": False,
            "local_ollama_split_tall_pages": False,
        }
    )
    fp_disabled = disabled_module.ocr_settings_fingerprint("local_ollama")
    assert fp_disabled != fp_enabled

    disabled_calls: list[dict] = []

    def fake_post_disabled(url: str, **kwargs):
        disabled_calls.append(kwargs["json"])
        return FakeResponse(
            {
                "message": {"content": ""},
                "prompt_eval_count": 50,
                "eval_count": 0,
                "done_reason": "stop",
            }
        )

    monkeypatch.setattr(disabled_module.requests, "post", fake_post_disabled)
    disabled_module.ollama_ocr_selected_pdf_pages(pdf_file, [1, 2])
    assert len(disabled_calls) == 2


def _build_synthetic_supernote_bytes(
    pages: list[dict],
    extra_padding_before_blocks: int = 0,
) -> bytes:
    """
    Build a valid Supernote X-series binary `.note` payload compatible with
    `supernotelib` and `compute_note_page_fingerprints`.
    """
    buf = bytearray()
    buf.extend(b"note")
    buf.extend(b"SN_FILE_VER_20230015")
    if extra_padding_before_blocks > 0:
        buf.extend(b"\x00" * extra_padding_before_blocks)

    def append_block(data: bytes) -> int:
        addr = len(buf)
        buf.extend(len(data).to_bytes(4, "little"))
        buf.extend(data)
        return addr

    header_addr = append_block(b"<FILE_TYPE:NOTE><APPLY_EQUIPMENT:N5>")
    page_addrs: list[int] = []

    for page_spec in pages:
        main_bitmap = page_spec.get("main_bitmap", b"\x01\x02\x03")
        bg_bitmap = page_spec.get("bg_bitmap", b"\xFF\x00")
        style = page_spec.get("style", "style_white")
        orientation = page_spec.get("orientation", "1000")

        main_bmp_addr = append_block(main_bitmap)
        bg_bmp_addr = append_block(bg_bitmap)

        main_layer_addr = append_block(
            f"<LAYERTYPE:NOTE><LAYERPROTOCOL:RATTA_RLE><LAYERNAME:MAINLAYER><LAYERBITMAP:{main_bmp_addr}>".encode("utf-8")
        )
        bg_layer_addr = append_block(
            f"<LAYERTYPE:NOTE><LAYERPROTOCOL:RATTA_RLE><LAYERNAME:BGLAYER><LAYERBITMAP:{bg_bmp_addr}>".encode("utf-8")
        )

        page_meta = (
            f"<PAGESTYLE:{style}><ORIENTATION:{orientation}>"
            f"<LAYERINFO:[]>"
            f"<MAINLAYER:{main_layer_addr}><LAYER1:0><LAYER2:0><LAYER3:0><BGLAYER:{bg_layer_addr}>"
        ).encode("utf-8")
        page_addrs.append(append_block(page_meta))

    footer_parts = [f"<FILE_FEATURE:{header_addr}>"]
    for idx, addr in enumerate(page_addrs, start=1):
        footer_parts.append(f"<PAGE{idx}:{addr}>")
    footer_addr = append_block("".join(footer_parts).encode("utf-8"))
    buf.extend(footer_addr.to_bytes(4, "little"))
    return bytes(buf)


def test_compute_note_page_fingerprints_is_offset_independent_and_cached(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    fitz = pytest.importorskip("fitz")
    module = load_sync_module(
        {
            "ocr_provider": "local_ollama",
            "local_ollama_model": "qwen3-vl:8b-instruct",
        }
    )
    monkeypatch.setattr(module, "OBSIDIAN_NOTE_DIR", tmp_path / "vault" / "notes")

    base_pages = [
        {"main_bitmap": b"page1-strokes-aaa", "bg_bitmap": b"bg-lined", "style": "style_line"},
        {"main_bitmap": b"page2-strokes-bbb", "bg_bitmap": b"bg-lined", "style": "style_line"},
    ]
    note_a = tmp_path / "NoteA.note"
    note_b_repacked = tmp_path / "NoteB_repacked.note"
    note_c_edited_p2 = tmp_path / "NoteC_edited_p2.note"
    note_d_style_p1 = tmp_path / "NoteD_style_p1.note"
    corrupt_note = tmp_path / "Corrupt.note"

    note_a.write_bytes(_build_synthetic_supernote_bytes(base_pages, extra_padding_before_blocks=0))
    note_b_repacked.write_bytes(_build_synthetic_supernote_bytes(base_pages, extra_padding_before_blocks=512))
    note_c_edited_p2.write_bytes(
        _build_synthetic_supernote_bytes(
            [
                base_pages[0],
                {"main_bitmap": b"page2-strokes-MODIFIED", "bg_bitmap": b"bg-lined", "style": "style_line"},
            ]
        )
    )
    note_d_style_p1.write_bytes(
        _build_synthetic_supernote_bytes(
            [
                {"main_bitmap": b"page1-strokes-aaa", "bg_bitmap": b"bg-lined", "style": "style_grid"},
                base_pages[1],
            ]
        )
    )
    corrupt_note.write_bytes(b"not-a-valid-note")

    fp_a = module.compute_note_page_fingerprints(note_a)
    fp_b = module.compute_note_page_fingerprints(note_b_repacked)
    fp_c = module.compute_note_page_fingerprints(note_c_edited_p2)
    fp_d = module.compute_note_page_fingerprints(note_d_style_p1)

    assert len(fp_a) == 2
    assert all(len(digest) == 64 for digest in fp_a)
    # Offset shifts must produce zero diff
    assert fp_b == fp_a
    # Editing page 2 strokes changes only page 2
    assert fp_c[0] == fp_a[0]
    assert fp_c[1] != fp_a[1]
    # Changing page 1 style changes only page 1
    assert fp_d[0] != fp_a[0]
    assert fp_d[1] == fp_a[1]
    # Corrupt note safely degrades to empty list
    assert module.compute_note_page_fingerprints(corrupt_note) == []

    # Verify cache.json persists note_page_fingerprints
    pdf_file = tmp_path / "NoteA.pdf"
    doc = fitz.open()
    try:
        for text in ("Page 1", "Page 2"):
            p = doc.new_page(width=400, height=500)
            p.insert_text((40, 60), text, fontsize=14)
        doc.save(pdf_file)
    finally:
        doc.close()

    monkeypatch.setattr(
        module,
        "ollama_ocr_selected_pdf_pages",
        lambda _pdf, pages: {p: f"Text {p}" for p in pages},
    )
    module.incremental_ollama_page_transcriptions(
        pdf_file,
        note_a,
        "local_ollama",
        module.ocr_settings_fingerprint("local_ollama"),
    )
    cached = module.load_page_cache(note_a)
    assert cached is not None
    assert cached["note_page_fingerprint_version"] == module.NOTE_PAGE_FINGERPRINT_VERSION
    assert cached["note_page_fingerprints"] == fp_a


def test_multi_file_cli_batch_routes_across_folders_and_validates_unknown_files(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
    capsys: pytest.CaptureFixture[str],
) -> None:
    src_a = tmp_path / "sn" / "FolderA"
    src_b = tmp_path / "sn" / "FolderB"
    vault = tmp_path / "vault"
    src_a.mkdir(parents=True)
    src_b.mkdir(parents=True)
    vault.mkdir(parents=True)

    file_a1 = src_a / "Alpha.note"
    file_a2 = src_a / "SkippedA.note"
    file_b1 = src_b / "Beta.note"
    file_a1.write_bytes(b"a1")
    file_a2.write_bytes(b"a2")
    file_b1.write_bytes(b"b1")

    module = load_sync_module(
        {
            "vault_dir": str(vault),
            "supernote_tool_path": "/usr/bin/true",
            "open_requires_obsidian_running": False,
            "file_stability_wait_seconds": 0,
            "notebooks": [
                {
                    "name": "FolderA",
                    "source_dir": str(src_a),
                    "obsidian_note_folder": "ObsA",
                    "attachment_folder": "Att/A",
                    "state_file": "state_a.json",
                },
                {
                    "name": "FolderB",
                    "source_dir": str(src_b),
                    "obsidian_note_folder": "ObsB",
                    "attachment_folder": "Att/B",
                    "state_file": "state_b.json",
                },
            ],
        }
    )
    monkeypatch.setattr(module, "is_file_stable", lambda *_args, **_kwargs: True)

    recorded: list[tuple[Path, str, Path]] = []
    monkeypatch.setattr(
        module,
        "process_note",
        lambda note: recorded.append((note, module.ACTIVE_NOTEBOOK["obsidian_note_folder"], module.STATE_FILE)),
    )

    monkeypatch.setattr(
        sys,
        "argv",
        ["supernote-obsidian-sync", "--once", "--file", str(file_a1), "--file", str(file_b1)],
    )
    module.main()

    assert len(recorded) == 2
    assert recorded[0][0] == file_a1.resolve()
    assert recorded[0][1] == "ObsA"
    assert recorded[0][2].name == "state_a.json"
    assert recorded[1][0] == file_b1.resolve()
    assert recorded[1][1] == "ObsB"
    assert recorded[1][2].name == "state_b.json"

    output = capsys.readouterr().out
    assert '"stage": "batch_file"' in output
    assert '"file_count": 2' in output
    assert '"file_index": 1' in output
    assert '"file_index": 2' in output

    # Unknown file raises SystemExit with clear message
    with pytest.raises(SystemExit, match="Note file not found"):
        module.scan_once(note_file_filter=[str(file_a1), str(tmp_path / "DoesNotExist.note")])


def test_mistral_ocr_pdf_does_not_send_document_annotation_prompt(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module(
        {
            "ocr_provider": "mistral",
            "custom_ocr_instructions": [
                {
                    "id": "custom-1",
                    "name": "Custom",
                    "enabled": True,
                    "instruction": "Always format math in LaTeX.",
                }
            ],
        }
    )
    monkeypatch.setenv("MISTRAL_API_KEY", "test-mistral-key")

    pdf_file = tmp_path / "sample.pdf"
    pdf_file.write_bytes(b"%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n")
    image_dir = tmp_path / "images"

    captured_payloads: list[dict] = []

    class DummyResponse:
        status_code = 200
        text = ""

        def raise_for_status(self) -> None:
            return None

        def json(self) -> dict:
            return {"pages": [{"index": 0, "markdown": "Hello note", "images": []}]}

    def fake_post(url: str, headers=None, json=None, timeout=None):
        captured_payloads.append(dict(json or {}))
        return DummyResponse()

    monkeypatch.setattr(module.requests, "post", fake_post)

    result = module.mistral_ocr_pdf(pdf_file, image_dir, "Attachments")
    assert "Hello note" in result
    assert len(captured_payloads) == 1
    assert set(captured_payloads[0].keys()) == {"model", "document", "include_image_base64"}


def test_local_ollama_cache_invalidates_when_custom_instructions_change(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    import fitz

    src = tmp_path / "sn"
    vault = tmp_path / "vault"
    src.mkdir(parents=True)
    vault.mkdir(parents=True)

    note_file = src / "Lecture.note"
    note_file.write_bytes(_build_synthetic_supernote_bytes([{"main_bitmap": b"page1-strokes"}]))
    pdf_file = tmp_path / "Lecture.pdf"
    doc = fitz.open()
    page = doc.new_page(width=200, height=200)
    page.insert_text((30, 50), "Handwritten line")
    doc.save(pdf_file)
    doc.close()

    md_dir = vault / "Notes"
    md_dir.mkdir(parents=True)
    md_file = md_dir / "Lecture.md"

    module = load_sync_module(
        {
            "vault_dir": str(vault),
            "ocr_provider": "local_ollama",
            "local_ollama_model": "qwen3.5:9b",
            "local_ollama_skip_blank_pages": False,
            "custom_ocr_instructions": [
                {
                    "id": "rule-1",
                    "name": "Rule 1",
                    "enabled": True,
                    "instruction": "First rule.",
                }
            ],
            "notebooks": [
                {
                    "name": "Notes",
                    "source_dir": str(src),
                    "obsidian_note_folder": "Notes",
                    "attachment_folder": "Att/Notes",
                    "state_file": "state_notes.json",
                }
            ],
        }
    )
    module.ACTIVE_NOTEBOOK = module.NOTEBOOKS[0]

    ocr_calls: list[int] = []

    def fake_ollama(_pdf, pages, **_kwargs):
        ocr_calls.extend(pages)
        return {p: f"Transcribed page {p}" for p in pages}

    monkeypatch.setattr(module, "ollama_ocr_selected_pdf_pages", fake_ollama)

    first_pages, first_rec = module.incremental_ollama_page_transcriptions(
        pdf_file,
        note_file,
        "local_ollama",
        module.ocr_settings_fingerprint("local_ollama"),
    )
    assert ocr_calls == [1]
    assert first_rec["pages_to_ocr_count"] == 1
    md_file.write_text(module.format_ocr_pages(first_pages), encoding="utf-8")

    # Even with an existing Obsidian .md file and unchanged provider/model,
    # changing custom instructions must invalidate the local Ollama page cache.
    module.CUSTOM_OCR_INSTRUCTIONS[0]["instruction"] = "Updated rule requiring different formatting."
    ocr_calls.clear()
    _, second_rec = module.incremental_ollama_page_transcriptions(
        pdf_file,
        note_file,
        "local_ollama",
        module.ocr_settings_fingerprint("local_ollama"),
        existing_md_pages={1: "Transcribed page 1"},
    )
    assert ocr_calls == [1]
    assert second_rec["pages_to_ocr_count"] == 1


def test_cli_version_flag_outputs_semver(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    module = load_sync_module({})
    monkeypatch.setattr(sys, "argv", ["supernote-obsidian-sync", "--version"])
    module.main()
    printed = capsys.readouterr().out.strip()
    parts = printed.lstrip("v").split(".")
    assert len(parts) >= 2 and all(part.isdigit() for part in parts[:3])


def _write_fake_pdf_with_text(pdf_path: Path, text: str) -> None:
    import fitz

    pdf_path.parent.mkdir(parents=True, exist_ok=True)
    doc = fitz.open()
    page = doc.new_page(width=240, height=320)
    page.insert_text((30, 60), text)
    doc.save(pdf_path)
    doc.close()


def test_sync_edit_destination_override_subfolder_and_reset(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    src = tmp_path / "Supernote" / "Work"
    vault_a = tmp_path / "VaultA"
    (vault_a / ".obsidian").mkdir(parents=True)
    src.mkdir(parents=True)

    note_file = src / "Plan.note"
    note_file.write_bytes(_build_synthetic_supernote_bytes([{"main_bitmap": b"plan-strokes"}]))

    module = load_sync_module(
        {
            "vault_dir": str(vault_a),
            "ocr_provider": "mistral",
            "open_requires_obsidian_running": False,
            "file_stability_wait_seconds": 0,
            "notebooks": [
                {
                    "name": "Work",
                    "source_dir": str(src),
                    "obsidian_note_folder": "WorkNotes",
                    "attachment_folder": "Attachments/Work",
                    "state_file": "work_state.json",
                }
            ],
        }
    )
    monkeypatch.setenv("MISTRAL_API_KEY", "test-key")
    monkeypatch.setattr(module, "is_file_stable", lambda *_args, **_kwargs: True)
    monkeypatch.setattr(
        module,
        "convert_note_to_pdf",
        lambda _note, pdf_path: _write_fake_pdf_with_text(pdf_path, "Draft"),
    )
    monkeypatch.setattr(module, "ocr_pdf", lambda *_args, **_kwargs: "## Page 1\n\nSubfolder note\n")

    # Override to a nested subfolder inside VaultA that does not exist yet
    module.save_edit_regions(
        note_file,
        {
            "schema_version": 1,
            "note_path": str(note_file.resolve()),
            "custom_note_name": "Custom Plan",
            "custom_obsidian_folder": "Projects/2026/Plans",
            "pages": [],
        },
    )
    module.scan_once()

    expected_override_md = vault_a / "Projects" / "2026" / "Plans" / "Custom Plan.md"
    assert expected_override_md.exists()
    assert not (vault_a / "WorkNotes" / "Custom Plan.md").exists()

    # Reset destination folder only -> custom_note_name remains, folder returns to WorkNotes
    module.save_edit_regions(
        note_file,
        {
            "schema_version": 1,
            "note_path": str(note_file.resolve()),
            "custom_note_name": "Custom Plan",
            "custom_obsidian_folder": "",
            "pages": [],
        },
    )
    module.scan_once()
    assert (vault_a / "WorkNotes" / "Custom Plan.md").exists()


def test_sync_edit_destination_override_resyncs_already_processed_within_vault(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    import fitz

    src = tmp_path / "Supernote" / "Study"
    vault_a = tmp_path / "VaultA"
    (vault_a / ".obsidian").mkdir(parents=True)
    src.mkdir(parents=True)

    note_file = src / "Mindmap.note"
    note_file.write_bytes(_build_synthetic_supernote_bytes([{"main_bitmap": b"mindmap-strokes"}]))

    def fake_convert(_note: Path, pdf_path: Path) -> None:
        pdf_path.parent.mkdir(parents=True, exist_ok=True)
        doc = fitz.open()
        page = doc.new_page(width=240, height=320)
        page.draw_rect(fitz.Rect(20, 20, 200, 140), color=(0, 0, 0), fill=(0.2, 0.2, 0.2))
        doc.save(pdf_path)
        doc.close()

    module = load_sync_module(
        {
            "vault_dir": str(vault_a),
            "ocr_provider": "gemini",
            "gemini_api_key": "test-gemini-key",
            "local_ollama_skip_blank_pages": False,
            "cloud_skip_blank_pages_locally": False,
            "open_requires_obsidian_running": False,
            "file_stability_wait_seconds": 0,
            "notebooks": [
                {
                    "name": "Study",
                    "source_dir": str(src),
                    "obsidian_note_folder": "Study",
                    "attachment_folder": "Attachments/Study",
                    "state_file": "study_state.json",
                }
            ],
        }
    )
    monkeypatch.setattr(module, "is_file_stable", lambda *_args, **_kwargs: True)
    monkeypatch.setattr(module, "convert_note_to_pdf", fake_convert)
    monkeypatch.setattr(
        module,
        "call_cloud_vlm_ocr_page",
        lambda *_args, **_kwargs: ("Transcribed study content", []),
    )

    # 1. Initial sync writes to VaultA/Study
    module.scan_once()
    old_md = vault_a / "Study" / "Mindmap.md"
    assert old_md.exists()

    # 2. Override destination to another subfolder inside VaultA (and verify already-processed
    #    note re-syncs to the new destination while keeping old_md intact)
    module.save_edit_regions(
        note_file,
        {
            "schema_version": 1,
            "note_path": str(note_file.resolve()),
            "custom_note_name": "",
            "custom_obsidian_folder": "Topics/Psycho",
            "pages": [
                {
                    "page_number": 1,
                    "page_hash": module.render_pdf_page_hashes(
                        vault_a / "Attachments" / "Study" / "Mindmap" / "Mindmap.pdf"
                    )[0],
                    "regions": [
                        {
                            "id": "img-1",
                            "kind": "image",
                            "box_2d": [50, 50, 450, 800],
                            "caption": "Concept sketch",
                        }
                    ],
                }
            ],
        },
    )

    before = module._sync_output_snapshot(module.NOTEBOOKS)
    module.scan_once()
    after = module._sync_output_snapshot(module.NOTEBOOKS)
    assert before != after

    new_md = vault_a / "Topics" / "Psycho" / "Mindmap.md"
    visuals_dir = vault_a / "Attachments" / "Study" / "Mindmap" / "extracted_visuals"
    assert new_md.exists()
    assert visuals_dir.exists() and any(visuals_dir.iterdir())
    md_text = new_md.read_text(encoding="utf-8")
    assert "![[Attachments/Study/Mindmap/Mindmap.pdf]]" in md_text
    assert "![[Attachments/Study/Mindmap/extracted_visuals/" in md_text
    # Old file at former destination must NOT be auto-deleted
    assert old_md.exists()

    # 3. "." explicitly targets the configured vault root
    module.save_edit_regions(
        note_file,
        {
            "schema_version": 1,
            "note_path": str(note_file.resolve()),
            "custom_note_name": "",
            "custom_obsidian_folder": ".",
            "pages": [],
        },
    )
    module.scan_once()
    assert (vault_a / "Mindmap.md").exists()


def test_sync_edit_destination_override_rejects_folder_outside_configured_vault(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    src = tmp_path / "Supernote" / "Study"
    vault_a = tmp_path / "VaultA"
    vault_b = tmp_path / "VaultB"
    (vault_a / ".obsidian").mkdir(parents=True)
    (vault_b / ".obsidian").mkdir(parents=True)
    src.mkdir(parents=True)

    note_file = src / "Boundary.note"
    note_file.write_bytes(_build_synthetic_supernote_bytes([{"main_bitmap": b"boundary"}]))

    module = load_sync_module(
        {
            "vault_dir": str(vault_a),
            "ocr_provider": "mistral",
            "open_requires_obsidian_running": False,
            "file_stability_wait_seconds": 0,
            "notebooks": [
                {
                    "name": "Study",
                    "source_dir": str(src),
                    "obsidian_note_folder": "Study",
                    "attachment_folder": "Attachments/Study",
                    "state_file": "study_state.json",
                }
            ],
        }
    )
    monkeypatch.setenv("MISTRAL_API_KEY", "test-key")
    monkeypatch.setattr(module, "is_file_stable", lambda *_args, **_kwargs: True)
    monkeypatch.setattr(
        module,
        "convert_note_to_pdf",
        lambda _note, pdf_path: _write_fake_pdf_with_text(pdf_path, "Boundary"),
    )
    monkeypatch.setattr(module, "ocr_pdf", lambda *_args, **_kwargs: "## Page 1\n\nStayed inside VaultA\n")

    # Attempt 1: absolute path pointing into external VaultB -> must be ignored
    outside_target = vault_b / "Escape"
    module.save_edit_regions(
        note_file,
        {
            "schema_version": 1,
            "note_path": str(note_file.resolve()),
            "custom_note_name": "",
            "custom_obsidian_folder": str(outside_target),
            "pages": [],
        },
    )
    module.scan_once()
    assert not (outside_target / "Boundary.md").exists()
    assert (vault_a / "Study" / "Boundary.md").exists()

    # Attempt 2: relative traversal escaping configured vault -> must be ignored
    module.save_edit_regions(
        note_file,
        {
            "schema_version": 1,
            "note_path": str(note_file.resolve()),
            "custom_note_name": "BoundaryTraversal",
            "custom_obsidian_folder": "../VaultB/Escape",
            "pages": [],
        },
    )
    module.scan_once()
    assert not (vault_b / "Escape" / "BoundaryTraversal.md").exists()
    assert (vault_a / "Study" / "BoundaryTraversal.md").exists()


def test_notebook_absolute_external_vault_and_relative_backward_compat(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
    capsys: pytest.CaptureFixture[str],
) -> None:
    src_a = tmp_path / "SN_A"
    src_b = tmp_path / "SN_B"
    vault_a = tmp_path / "VaultA"
    vault_b = tmp_path / "VaultB"
    (vault_a / ".obsidian").mkdir(parents=True)
    (vault_b / ".obsidian").mkdir(parents=True)
    src_a.mkdir(parents=True)
    src_b.mkdir(parents=True)

    note_a = src_a / "A.note"
    note_b = src_b / "B.note"
    note_a.write_bytes(b"note-a")
    note_b.write_bytes(b"note-b")

    module = load_sync_module(
        {
            "vault_dir": str(vault_a),
            "ocr_provider": "none",
            "open_requires_obsidian_running": False,
            "file_stability_wait_seconds": 0,
            "notebooks": [
                {
                    "name": "FolderA",
                    "source_dir": str(src_a),
                    "obsidian_note_folder": "RelativeSub",
                    "attachment_folder": "Attachments/FolderA",
                    "state_file": "state_a.json",
                },
                {
                    "name": "FolderB",
                    "source_dir": str(src_b),
                    "obsidian_note_folder": str(vault_b / "ExternalNotes"),
                    "attachment_folder": "Attachments/FolderB",
                    "state_file": "state_b.json",
                },
            ],
        }
    )
    monkeypatch.setattr(module, "is_file_stable", lambda *_args, **_kwargs: True)
    monkeypatch.setattr(
        module,
        "convert_note_to_pdf",
        lambda _note, pdf_path: _write_fake_pdf_with_text(pdf_path, "PDF page"),
    )

    module.scan_once()

    assert (vault_a / "RelativeSub" / "A.md").exists()
    assert (vault_a / "Attachments" / "FolderA" / "A" / "A.pdf").exists()
    assert (vault_b / "ExternalNotes" / "B.md").exists()
    assert (vault_b / "Attachments" / "FolderB" / "B" / "B.pdf").exists()
    b_md_text = (vault_b / "ExternalNotes" / "B.md").read_text(encoding="utf-8")
    assert 'pdf_attachment: "Attachments/FolderB/B/B.pdf"' in b_md_text

    # Also verify diagnose() passes when vault_dir is empty & all notebooks use absolute paths
    pure_abs_module = load_sync_module(
        {
            "vault_dir": "",
            "supernote_tool_path": "/bin/sh",
            "ocr_provider": "none",
            "notebooks": [
                {
                    "name": "AbsOnly",
                    "source_dir": str(src_b),
                    "obsidian_note_folder": str(vault_b / "ExternalNotes"),
                    "attachment_folder": str(vault_b / "Attachments/AbsOnly"),
                    "state_file": "state_abs.json",
                }
            ],
        }
    )
    monkeypatch.setattr(pure_abs_module, "is_obsidian_running", lambda: True)
    capsys.readouterr()
    pure_abs_module.diagnose()
    diag_out = capsys.readouterr().out
    assert "optional (all folders use absolute paths)" in diag_out
    assert "✅ Default Obsidian vault is configured" in diag_out


def test_local_save_and_sync_skips_stability_sleep_and_resyncs_on_edit_regions_change(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
    capsys: pytest.CaptureFixture[str],
) -> None:
    import os
    import time

    src_dir = tmp_path / "Supernote" / "Note"
    src_dir.mkdir(parents=True)
    vault_dir = tmp_path / "Vault"
    (vault_dir / "Notes").mkdir(parents=True)
    (vault_dir / "Attachments").mkdir(parents=True)

    note_file = src_dir / "LocalInstant.note"
    note_file.write_bytes(b"note-bytes-v1")

    module = load_sync_module(
        {
            "vault_dir": str(vault_dir),
            "ocr_provider": "local_ollama",
            "local_ollama_model": "qwen3.5:9b",
            "local_ollama_unload_after_note": False,
            "open_requires_obsidian_running": False,
            "file_stability_wait_seconds": 15,
            "notebooks": [
                {
                    "name": "Note",
                    "source_dir": str(src_dir),
                    "obsidian_note_folder": "Notes",
                    "attachment_folder": "Attachments/Note",
                    "state_file": "state.json",
                }
            ],
        }
    )

    sleep_calls: list[float] = []
    monkeypatch.setattr(module.time, "sleep", lambda sec: sleep_calls.append(sec))

    # 1. Freshly written file (< wait_seconds old) still performs stability wait
    assert module.is_file_stable(note_file, 15) is True
    assert sleep_calls == [15]

    # 2. Already-settled file on disk (>= wait_seconds old) skips time.sleep completely
    sleep_calls.clear()
    settled_ts = time.time() - 60
    os.utime(note_file, (settled_ts, settled_ts))
    assert module.is_file_stable(note_file, 15) is True
    assert sleep_calls == []

    monkeypatch.setattr(
        module,
        "convert_note_to_pdf",
        lambda _note, pdf_path: _write_fake_pdf_with_text(pdf_path, "Project Alpha\nBody line"),
    )
    monkeypatch.setattr(module, "extract_note_native_headings", lambda _note: {})

    ocr_calls = 0

    def fake_ollama(pdf_file, changed_pages, **_kwargs):
        nonlocal ocr_calls
        ocr_calls += 1
        headings = _kwargs.get("native_headings_by_page") or {}
        if headings.get(1) or any(
            r.get("kind") == "heading"
            for r in ((_kwargs.get("edit_regions_by_page") or {}).get(1) or [])
        ):
            return {p: "## Project Alpha\n\nBody line" for p in changed_pages}
        return {p: "Project Alpha\n\nBody line" for p in changed_pages}

    monkeypatch.setattr(module, "ollama_ocr_selected_pdf_pages", fake_ollama)

    # First sync creates Markdown and page cache
    module.scan_once()
    assert ocr_calls == 1
    assert sleep_calls == []
    md_file = vault_dir / "Notes" / "LocalInstant.md"
    assert md_file.exists()
    assert "Project Alpha" in md_file.read_text(encoding="utf-8")

    # Simulate Sync Edit Studio adding a Heading region + Save & Sync (--file --no-stability-wait)
    # without modifying the .note file itself on disk.
    fresh_ts = time.time()
    os.utime(note_file, (fresh_ts, fresh_ts))
    note_hashes = module.render_pdf_page_hashes(vault_dir / "Attachments/Note/LocalInstant/LocalInstant.pdf")
    module.save_edit_regions(
        note_file,
        {
            "schema_version": 1,
            "custom_note_name": "",
            "custom_obsidian_folder": "",
            "pages": [
                {
                    "page_number": 1,
                    "page_hash": note_hashes[0],
                    "regions": [
                        {
                            "id": "heading-1",
                            "kind": "heading",
                            "box_2d": [50, 80, 140, 500],
                            "heading_level": 2,
                        }
                    ],
                }
            ],
        },
    )

    capsys.readouterr()
    module.sync_now_with_summary(
        note_file_filter=[str(note_file)],
        skip_stability_wait=True,
    )
    out = capsys.readouterr().out
    assert sleep_calls == [], "Save & Sync with --no-stability-wait must never sleep"
    assert ocr_calls == 2, "Adding an Edit Studio region must invalidate page cache and re-OCR immediately"
    assert "## Project Alpha" in md_file.read_text(encoding="utf-8")
    assert "✅ Changes found and synced." in out








