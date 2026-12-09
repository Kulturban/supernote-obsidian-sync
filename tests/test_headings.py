"""Unit tests for native Supernote heading extraction, heading prompts, and normalization."""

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
    """Import a fresh backend module using an isolated HOME."""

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


def _build_synthetic_note_with_titles(
    pages: list[dict],
    titles: list[dict],
    apply_equipment: str = "N5",
) -> bytes:
    """
    Build a Supernote X-series `.note` payload compatible with both `supernotelib`
    and `extract_note_native_headings`.
    """
    buf = bytearray()
    buf.extend(b"note")
    buf.extend(b"SN_FILE_VER_20230015")

    def append_block(data: bytes) -> int:
        addr = len(buf)
        buf.extend(len(data).to_bytes(4, "little"))
        buf.extend(data)
        return addr

    header_addr = append_block(f"<FILE_TYPE:NOTE><APPLY_EQUIPMENT:{apply_equipment}>".encode("utf-8"))
    page_addrs: list[int] = []

    for page_spec in pages:
        main_bmp_addr = append_block(page_spec.get("main_bitmap", b"\x01\x02"))
        bg_bmp_addr = append_block(page_spec.get("bg_bitmap", b"\xFF\x00"))
        orientation = page_spec.get("orientation", "1000")

        main_layer_addr = append_block(
            f"<LAYERTYPE:NOTE><LAYERPROTOCOL:RATTA_RLE><LAYERNAME:MAINLAYER><LAYERBITMAP:{main_bmp_addr}>".encode("utf-8")
        )
        bg_layer_addr = append_block(
            f"<LAYERTYPE:NOTE><LAYERPROTOCOL:RATTA_RLE><LAYERNAME:BGLAYER><LAYERBITMAP:{bg_bmp_addr}>".encode("utf-8")
        )

        page_meta = (
            f"<PAGESTYLE:style_white><ORIENTATION:{orientation}>"
            f"<LAYERINFO:[]>"
            f"<MAINLAYER:{main_layer_addr}><LAYER1:0><LAYER2:0><LAYER3:0><BGLAYER:{bg_layer_addr}>"
        ).encode("utf-8")
        page_addrs.append(append_block(page_meta))

    footer_parts = [f"<FILE_FEATURE:{header_addr}>"]
    for idx, addr in enumerate(page_addrs, start=1):
        footer_parts.append(f"<PAGE{idx}:{addr}>")

    for title_spec in titles:
        page_num = int(title_spec["page"])
        bitmap_addr = append_block(b"\x62\x00")
        rect = title_spec.get("rect")
        rect_ori = title_spec.get("rect_ori") or rect or "100,100,400,80"
        top_val = int(rect_ori.split(",")[1])
        left_val = int(rect_ori.split(",")[0])
        pos_id = title_spec.get("pos_id") or f"{top_val:04d}{left_val:04d}"

        meta_parts = [
            f"<TITLEBITMAP:{bitmap_addr}>",
            f"<TITLEPROTOCOL:RATTA_RLE>",
            f"<TITLERECTORI:{rect_ori}>",
        ]
        if rect is not None:
            meta_parts.append(f"<TITLERECT:{rect}>")
        if "style" in title_spec:
            meta_parts.append(f"<TITLESTYLE:{title_spec['style']}>")
        if "level" in title_spec:
            meta_parts.append(f"<TITLELEVEL:{title_spec['level']}>")

        title_meta_addr = append_block("".join(meta_parts).encode("utf-8"))
        footer_parts.append(f"<TITLE_{page_num:04d}{pos_id}:{title_meta_addr}>")

    footer_addr = append_block("".join(footer_parts).encode("utf-8"))
    buf.extend(footer_addr.to_bytes(4, "little"))
    return bytes(buf)


def test_extract_native_headings_portrait_levels_and_supernotelib_parity(
    load_sync_module,
    tmp_path: Path,
) -> None:
    supernotelib = pytest.importorskip("supernotelib")
    module = load_sync_module()

    # A5X2 (1920x2560) with multiple headings on page 1 (out of order in footer) + style fallback on page 2
    note_a5x2 = tmp_path / "Manta.note"
    note_a5x2.write_bytes(
        _build_synthetic_note_with_titles(
            pages=[{"orientation": "1000"}, {"orientation": "1000"}],
            titles=[
                {
                    "page": 1,
                    "rect": "192,1280,960,128",
                    "level": 2,
                    "style": "1224254",
                    "pos_id": "12800192",
                },
                {
                    "page": 1,
                    "rect": "192,256,1152,128",
                    "level": 1,
                    "style": "1000254",
                    "pos_id": "02560192",
                },
                {
                    "page": 2,
                    "rect": "96,512,768,128",
                    "style": "1254000",  # fallback -> level 3 -> ####
                    "pos_id": "05120096",
                },
            ],
            apply_equipment="N5",
        )
    )

    headings = module.extract_note_native_headings(note_a5x2)
    assert set(headings.keys()) == {1, 2}

    # Page 1 sorted top-to-bottom
    assert len(headings[1]) == 2
    assert headings[1][0]["level"] == 1
    assert headings[1][0]["markdown_prefix"] == "#"
    assert headings[1][0]["box_2d"] == [100, 100, 150, 700]
    assert headings[1][1]["level"] == 2
    assert headings[1][1]["markdown_prefix"] == "##"
    assert headings[1][1]["box_2d"] == [500, 100, 550, 600]

    # Page 2 style fallback
    assert headings[2][0]["level"] == 3
    assert headings[2][0]["markdown_prefix"] == "###"
    assert headings[2][0]["box_2d"] == [200, 50, 250, 450]

    # Parity check against supernotelib 0.7.1
    sn_note = supernotelib.load_notebook(str(note_a5x2), policy="loose")
    assert len(sn_note.get_titles()) == 3
    assert sorted(t.get_page_number() + 1 for t in sn_note.get_titles()) == [1, 1, 2]

    # Non-.note returns empty
    pdf_path = tmp_path / "Doc.pdf"
    pdf_path.write_bytes(b"%PDF-1.4\n")
    assert module.extract_note_native_headings(pdf_path) == {}


def test_extract_native_headings_landscape_and_a5x_dimensions(
    load_sync_module,
    tmp_path: Path,
) -> None:
    module = load_sync_module()

    # A5X (1404x1872) landscape page (ORIENTATION=1090 -> display 1872x1404)
    note_landscape = tmp_path / "Landscape.note"
    note_landscape.write_bytes(
        _build_synthetic_note_with_titles(
            pages=[{"orientation": "1090"}, {"orientation": "1090"}],
            titles=[
                {
                    "page": 1,
                    "rect": "187,140,749,141",  # ~10%..50% x, ~10%..20% y on 1872x1404
                    "level": 1,
                    "pos_id": "01400187",
                },
                {
                    "page": 2,
                    "rect": None,
                    "rect_ori": "140,1500,281,200",  # portrait-origin TITLERECTORI exceeding 1404 height
                    "level": 4,
                    "pos_id": "15000140",
                },
            ],
            apply_equipment="A5X",
        )
    )

    headings = module.extract_note_native_headings(note_landscape)
    assert set(headings.keys()) == {1, 2}

    p1 = headings[1][0]
    assert p1["markdown_prefix"] == "#"
    assert p1["box_2d"] == [100, 100, 200, 500]

    p2 = headings[2][0]
    assert p2["markdown_prefix"] == "####"
    ymin, xmin, ymax, xmax = p2["box_2d"]
    assert 0 <= ymin < ymax <= 1000
    assert 0 <= xmin < xmax <= 1000


def test_append_native_heading_hints_and_normalize_page_headings(load_sync_module) -> None:
    module = load_sync_module()

    # Without headings, prompt is returned verbatim
    assert module.append_native_heading_hints_to_prompt("BASE", None) == "BASE"
    assert module.append_native_heading_hints_to_prompt("BASE", []) == "BASE"

    hinted = module.append_native_heading_hints_to_prompt(
        "BASE",
        [{"markdown_prefix": "##", "top_pct": 12.0, "box_2d": [120, 80, 180, 640]}],
    )
    assert hinted.startswith("BASE\n")
    assert "##" in hinted
    assert "[120, 80, 180, 640]" in hinted

    # H1 explicit heading hint uses `#1` so tag-disambiguation keeps it H1
    hinted_h1 = module.append_native_heading_hints_to_prompt(
        "BASE",
        [{"markdown_prefix": "#", "top_pct": 5.0, "box_2d": [50, 80, 110, 540]}],
    )
    assert "Heading 1: prefix `#1` at ~5%" in hinted_h1

    # Normalization expands #1 Titel to H1, turns # Wort into #Wort tag, cleans bold/underline/trailing hashes
    sample = (
        "#1 Das ist ein Test\n"
        "# bla\n"
        "## **Main Topic**\n"
        "### __Sub Topic__ ###\n"
        "#### ***Nested***\n"
        "## **Part A** vs **Part B**\n"
        "Notes with #task and #study tags stay intact.\n"
        "- **Bullet:** normal item\n"
        "```markdown\n"
        "## **Inside Fence**\n"
        "```\n"
    )
    normalized = module.normalize_page_headings(sample)
    assert "# Das ist ein Test\n" in normalized
    assert "#bla\n" in normalized
    assert "# bla" not in normalized
    assert "- [ ] #task" not in normalized
    assert "## Main Topic\n" in normalized
    assert "### Sub Topic\n" in normalized
    assert "#### Nested\n" in normalized
    assert "## **Part A** vs **Part B**\n" in normalized
    assert "Notes with #task and #study tags stay intact.\n" in normalized
    assert "- **Bullet:** normal item\n" in normalized
    assert "## **Inside Fence**\n" in normalized


def test_native_headings_preserve_v015_hashes_and_invalidate_only_edited_page(
    load_sync_module,
    tmp_path: Path,
) -> None:
    module = load_sync_module()

    note_plain = tmp_path / "Plain.note"
    note_plain.write_bytes(
        _build_synthetic_note_with_titles(
            pages=[{"orientation": "1000"}, {"orientation": "1000"}],
            titles=[],
        )
    )
    base_hashes = ["hash-page-1", "hash-page-2"]
    plain_hashes, _ = module.effective_page_hashes_with_edit_regions(base_hashes, note_plain)
    assert plain_hashes == base_hashes

    note_with_title_p2 = tmp_path / "WithTitle.note"
    note_with_title_p2.write_bytes(
        _build_synthetic_note_with_titles(
            pages=[{"orientation": "1000"}, {"orientation": "1000"}],
            titles=[{"page": 2, "rect": "100,200,500,100", "level": 1}],
        )
    )
    titled_hashes, _ = module.effective_page_hashes_with_edit_regions(base_hashes, note_with_title_p2)
    # Page 1 has no native headings -> exact v0.15 hash preserved!
    assert titled_hashes[0] == base_hashes[0]
    # Page 2 has native heading -> targeted cache invalidation for page 2 only
    assert titled_hashes[1] != base_hashes[1]


def test_hybrid_marker_normalizes_headings_in_incremental_and_full_pdf_modes(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    fitz = pytest.importorskip("fitz")
    vault_dir = tmp_path / "Vault"
    vault_dir.mkdir()

    module = load_sync_module(
        {
            "vault_dir": str(vault_dir),
            "obsidian_note_folder": "Notes",
            "attachment_folder": "Attachments",
            "ocr_provider": "hybrid_marker_olmocr",
            "local_ollama_model": "qwen3.5:9b",
            "local_ollama_unload_after_note": False,
            "hybrid_qwen_visual_fallback": False,
        }
    )

    pdf_file = tmp_path / "HybridHeadings.pdf"
    doc = fitz.open()
    try:
        page = doc.new_page(width=240, height=240)
        page.insert_text((30, 60), "Heading test", fontsize=14)
        doc.save(pdf_file)
    finally:
        doc.close()

    monkeypatch.setattr(module, "ollama_ocr_pdf_pages", lambda _pdf: ["## **Full Mode Heading**\n\nBody"])
    monkeypatch.setattr(module, "run_hybrid_marker", lambda *_args, **_kwargs: None)
    monkeypatch.setattr(module, "copy_marker_visuals", lambda *_args, **_kwargs: [])

    full_result = module.hybrid_marker_olmocr_pdf(
        pdf_file,
        tmp_path / "att",
        "Attachments",
        note_file=None,
    )
    assert "## Full Mode Heading" in full_result
    assert "## **Full Mode Heading**" not in full_result

    note_file = tmp_path / "HybridHeadings.note"
    note_file.write_bytes(
        _build_synthetic_note_with_titles(
            pages=[{"orientation": "1000"}],
            titles=[],
        )
    )
    monkeypatch.setattr(
        module,
        "ollama_ocr_selected_pdf_pages",
        lambda *_args, **_kwargs: {1: "### __Incremental Heading__\n\n# Follow up"},
    )
    monkeypatch.setattr(module, "run_hybrid_marker_for_page", lambda *_args, **_kwargs: None)

    inc_result = module.hybrid_marker_olmocr_pdf(
        pdf_file,
        tmp_path / "att_inc",
        "Attachments",
        note_file=note_file,
    )
    assert "### Incremental Heading" in inc_result
    assert "### __Incremental Heading__" not in inc_result
    assert "# Follow up" in inc_result
    assert "**Page 1**" in inc_result
    assert "- [ ] #task" not in inc_result


def test_strip_outer_markdown_code_fence_variants_and_inner_snippets(
    load_sync_module,
) -> None:
    module = load_sync_module()
    strip_fence = module.strip_outer_markdown_code_fence

    # 1. Outer ```markdown wrapper with tables, LaTeX, and Obsidian image embeds
    wrapped_md = (
        "\n\n```markdown\n"
        "#1 Das ist ein Test\n\n"
        "| Spalte A | Spalte B |\n"
        "| --- | --- |\n"
        "| 1 | 2 |\n\n"
        "$$E = mc^2$$\n\n"
        "![[Attachments/Test/page-001.png]]\n"
        "```\n\n"
    )
    unwrapped = strip_fence(wrapped_md)
    assert not unwrapped.startswith("```")
    assert not unwrapped.endswith("```")
    assert "| Spalte A | Spalte B |" in unwrapped
    assert "$$E = mc^2$$" in unwrapped
    assert "![[Attachments/Test/page-001.png]]" in unwrapped
    normalized = module.normalize_page_headings(unwrapped)
    assert normalized.startswith("# Das ist ein Test")
    assert "- [ ] #task" not in normalized

    # 2. Outer ```md and bare ``` wrappers
    assert strip_fence("```md\n## Hello\n```") == "## Hello"
    assert strip_fence("```\n## Bare Hello\n```") == "## Bare Hello"

    # 3. Incomplete/truncated closing fence at EOF when opening fence is markdown
    assert strip_fence("```markdown\n## Cut off line\n``") == "## Cut off line"
    assert strip_fence("```markdown\n## No closing fence") == "## No closing fence"
    assert strip_fence("```\n## Partial bare close\n`") == "## Partial bare close"

    # 4. Outer ```markdown wrapping a page that ALSO contains an inner code snippet
    nested = (
        "```markdown\n"
        "## Code Sample\n\n"
        "```python\n"
        "print('hello')\n"
        "```\n\n"
        "Closing note.\n"
        "```"
    )
    unwrapped_nested = strip_fence(nested)
    assert unwrapped_nested.startswith("## Code Sample")
    assert "```python\nprint('hello')\n```" in unwrapped_nested
    assert unwrapped_nested.endswith("Closing note.")

    # 5. Genuine inner code blocks in normal notes MUST stay untouched
    normal_note_with_snippet = (
        "## Lecture Notes\n\n"
        "```python\n"
        "x = 42\n"
        "```\n\n"
        "End of page."
    )
    assert strip_fence(normal_note_with_snippet) == normal_note_with_snippet

    leading_python_block = "```python\nx = 42\n```\n\nSome text"
    assert strip_fence(leading_python_block) == leading_python_block

    two_bare_blocks = "```\nfirst\n```\n\nMiddle prose\n\n```\nsecond\n```"
    assert strip_fence(two_bare_blocks) == two_bare_blocks


def test_vlm_pipelines_strip_outer_fences_and_preserve_headings(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    module = load_sync_module(
        {
            "ocr_provider": "local_ollama",
            "local_ollama_model": "qwen3.5:9b",
        }
    )

    class DummyOllamaResponse:
        ok = True
        status_code = 200
        text = ""

        def json(self) -> dict:
            return {
                "message": {
                    "content": (
                        "```markdown\n"
                        "#1 Das ist ein Test\n\n"
                        "# bla\n\n"
                        "| A | B |\n| --- | --- |\n| 1 | 2 |\n\n"
                        "$$a^2 + b^2 = c^2$$\n"
                        "```"
                    )
                },
                "done_reason": "stop",
                "prompt_eval_count": 100,
                "eval_count": 40,
            }

    monkeypatch.setattr(module.requests, "post", lambda *_args, **_kwargs: DummyOllamaResponse())
    cleaned, *_ = module._post_ollama_ocr_request(
        "qwen3.5:9b",
        "prompt",
        "ZmFrZQ==",
        {},
        1,
        1,
        "",
        100,
        100,
        100,
        100,
    )
    assert not cleaned.startswith("```")
    assert "| A | B |" in cleaned
    normalized_ollama = module.normalize_page_headings(cleaned)
    assert normalized_ollama.startswith("# Das ist ein Test")
    assert "#bla" in normalized_ollama

    # Cloud VLM JSON response also unwraps outer markdown fences
    cloud_md, visuals = module.parse_cloud_vlm_json_response(
        '{"markdown": "```markdown\\n#1 Cloud Heading\\n\\n# test\\n```", "visuals": []}',
        "openai",
        1,
    )
    assert visuals == []
    assert cloud_md == "#1 Cloud Heading\n\n# test"
    assert module.normalize_page_headings(cloud_md) == "# Cloud Heading\n\n#test"


def test_standard_4_3_page_is_not_split_while_truly_tall_page_splits(
    load_sync_module,
) -> None:
    from PIL import Image
    import io

    module = load_sync_module()

    for width, height in ((1404, 1872), (1260, 1680), (1200, 1700)):
        img = Image.new("RGB", (width, height), (255, 255, 255))
        for y in range(200, height - 200, 200):
            for x in range(100, width - 100, 50):
                img.putpixel((x, y), (20, 20, 20))
        buf = io.BytesIO()
        img.save(buf, format="PNG")
        raw = buf.getvalue()
        strips = module.split_tall_page_image_into_strips(raw, min_height_px=1150)
        assert len(strips) == 1, f"4:3 / A4 page {width}x{height} must NOT be split"
        assert strips[0] == raw

    # Truly tall scrolling page (height / width = 1400 / 600 = 2.33 > 1.8) splits into 2 strips
    tall = Image.new("RGB", (600, 1400), (255, 255, 255))
    for y in range(80, 580, 20):
        for x in range(40, 560):
            tall.putpixel((x, y), (20, 20, 20))
    for y in range(780, 1300, 20):
        for x in range(40, 560):
            tall.putpixel((x, y), (20, 20, 20))
    tall_buf = io.BytesIO()
    tall.save(tall_buf, format="PNG")
    tall_strips = module.split_tall_page_image_into_strips(tall_buf.getvalue(), min_height_px=1150)
    assert len(tall_strips) == 2


def test_normalize_headings_strips_duplicate_hashes_and_protects_bullets(
    load_sync_module,
) -> None:
    module = load_sync_module()

    sample = (
        "### ### Project Alpha\n"
        "## **### Sub Heading**\n"
        "#1 ### Top Heading\n"
        "## - Test 2\n"
        "### * Test x²\n"
        "- Normal bullet\n"
    )
    normalized = module.normalize_page_headings(sample)
    lines = normalized.splitlines()

    assert lines[0] == "### Project Alpha"
    assert lines[1] == "## Sub Heading"
    assert lines[2] == "# Top Heading"
    assert lines[3] == "- Test 2"
    assert lines[4] == "* Test x²"
    assert lines[5] == "- Normal bullet"


def test_placeholder_based_visual_placement_and_y_fallback(
    load_sync_module,
    tmp_path: Path,
) -> None:
    from PIL import Image, ImageDraw
    import io

    module = load_sync_module()

    # 1. Hybrid Marker + Qwen fallback: [[VISUAL_1]] places sketch strictly BELOW bullet list
    pages = [
        "### Project Alpha\n\n- Test 1\n- Test 2\n- Test x²\n\n[[VISUAL_1]]\n\n[[VISUAL_2]]\n\nClosing remarks"
    ]
    visuals = [
        {
            "id": "VISUAL_1",
            "copied_filename": "page-001-visual-001.jpeg",
            "assigned_page": 1,
            "box_2d": [550, 150, 750, 650],
            "marker_text_before": "- Test x²",
            "marker_text_after": "Closing remarks",
        },
        # Omitted placeholder & non-matching anchors -> Y-position fallback puts visual near top
        {
            "id": "VISUAL_3",
            "copied_filename": "page-001-visual-003.jpeg",
            "assigned_page": 1,
            "box_2d": [50, 100, 140, 400],
            "marker_text_before": "Missing anchor",
            "marker_text_after": "Another missing anchor",
        },
    ]
    placed_count = module.apply_marker_visuals_to_pages(pages, visuals, "Attachments/Test")
    assert placed_count == 2
    cleaned_hybrid = module.strip_unplaced_visual_placeholders(pages[0])
    assert "[[VISUAL_1]]" not in cleaned_hybrid
    assert "[[VISUAL_2]]" not in cleaned_hybrid
    assert cleaned_hybrid.index("page-001-visual-003.jpeg") < cleaned_hybrid.index("### Project Alpha")
    assert (
        cleaned_hybrid.index("- Test x²")
        < cleaned_hybrid.index("page-001-visual-001.jpeg")
        < cleaned_hybrid.index("Closing remarks")
    )

    # 2. Manual Sync Edit Mode regions: placeholder wins over coarse Y guess
    manual_md = "### Top\n\n- Test 1\n- Test 2\n\n[[VISUAL_1]]\n\nFooter"
    regions = [
        {"id": "img-1", "kind": "image", "box_2d": [80, 100, 220, 400]},
    ]
    manual_placed = module.insert_manual_images_by_vertical_position(
        manual_md,
        regions,
        ["![[Attachments/Test/extracted_visuals/page-001-manual-001.jpeg]]"],
    )
    assert (
        manual_placed.index("- Test 2")
        < manual_placed.index("page-001-manual-001.jpeg")
        < manual_placed.index("Footer")
    )

    # 3. Cloud VLM: omitted placeholder uses box_2d Y-position instead of bottom append
    image = Image.new("RGB", (800, 1000), (255, 255, 255))
    draw = ImageDraw.Draw(image)
    draw.rectangle((100, 400, 400, 560), outline=(20, 20, 20), width=4)
    buf = io.BytesIO()
    image.save(buf, format="PNG")
    cloud_md, cloud_files = module.apply_cloud_visuals_to_page_markdown(
        "Intro paragraph\n\nBody paragraph\n\nOutro paragraph",
        buf.getvalue(),
        [{"id": "VISUAL_1", "box_2d": [400, 100, 560, 400]}],
        page_number=1,
        extracted_visual_dir=tmp_path / "cloud_vis",
        obsidian_image_folder="Attachments/Cloud",
    )
    assert cloud_files == ["page-001-visual-001.jpeg"]
    assert (
        cloud_md.index("Intro paragraph")
        < cloud_md.index("page-001-visual-001.jpeg")
        < cloud_md.index("Outro paragraph")
    )

    # 4. Ink-span-normalized + line-weighted Y-fallback puts sketch AFTER multi-line bullets on upper half
    sparse_page = Image.new("RGB", (800, 1000), (255, 255, 255))
    s_draw = ImageDraw.Draw(sparse_page)
    s_draw.rectangle((60, 60, 500, 80), fill=(10, 10, 10))    # text top (ymin=60)
    s_draw.rectangle((80, 320, 450, 460), fill=(10, 10, 10))   # sketch bottom (ymax=460)
    s_buf = io.BytesIO()
    sparse_page.save(s_buf, format="PNG")
    ink_span = module.compute_page_ink_vertical_span(s_buf.getvalue())
    assert ink_span is not None
    note_md = "Das ist ein wunderbarer Test\n\n- Test 1\n- Test 2\n- Test x²"
    img_regions = [{"id": "img-1", "kind": "image", "box_2d": [320, 80, 460, 450]}]
    placed_below = module.insert_manual_images_by_vertical_position(
        note_md,
        img_regions,
        ["![[Attachments/Test/page-001-manual-001.jpeg]]"],
        ink_vertical_span=ink_span,
    )
    assert placed_below.index("- Test x²") < placed_below.index("page-001-manual-001.jpeg")


def test_normalize_page_checkboxes_converts_unicode_and_numbered_boxes(
    load_sync_module,
) -> None:
    module = load_sync_module()

    sample = (
        "☑ Yes\n"
        "☒ Oh no\n"
        "☐ Lucky!\n"
        "3) ☑ Yes\n"
        "3) - [x] Numbered checked\n"
        "2. - [ ] Numbered open\n"
        "  ☐ Nested open\n"
        "- ✓ Bullet checked\n"
        "[ ] Bare unchecked\n"
        "[X] Bare checked\n"
        "Result = 42 ✓\n"
        "```text\n"
        "☐ Inside fenced code\n"
        "```\n"
    )
    normalized = module.normalize_page_checkboxes(sample)
    lines = normalized.splitlines()

    assert lines[0] == "- [x] Yes"
    assert lines[1] == "- [x] Oh no"
    assert lines[2] == "- [ ] Lucky!"
    assert lines[3] == "- [x] Yes"
    assert lines[4] == "- [x] Numbered checked"
    assert lines[5] == "- [ ] Numbered open"
    assert lines[6] == "  - [ ] Nested open"
    assert lines[7] == "- [x] Bullet checked"
    assert lines[8] == "- [ ] Bare unchecked"
    assert lines[9] == "- [x] Bare checked"
    assert lines[10] == "Result = 42 ✓"
    assert lines[12] == "☐ Inside fenced code"


def test_gray_title_box_whitening_crop_remapping_and_zero_duplication_rescue(
    load_sync_module,
) -> None:
    from PIL import Image, ImageDraw
    import io

    module = load_sync_module()

    # Create 1000x1000 white page with gray shaded Supernote Title box at [100, 100, 180, 600]
    page = Image.new("RGB", (1000, 1000), (255, 255, 255))
    draw = ImageDraw.Draw(page)
    draw.rectangle((100, 100, 600, 180), fill=(195, 195, 195))  # gray Title box background
    draw.rectangle((140, 125, 340, 155), fill=(15, 15, 15))     # black stroke inside box
    draw.rectangle((100, 500, 500, 520), fill=(15, 15, 15))     # lower body stroke (ink bottom)
    buf = io.BytesIO()
    page.save(buf, format="PNG")

    processed_bytes, _size, orig_size, crop_box = module.preprocess_local_ollama_page_image_bytes(
        buf.getvalue(),
        heading_boxes=[[100, 100, 180, 600]],
        return_crop_box=True,
    )
    assert orig_size == (1000, 1000)

    remapped = module.remap_box_2d_for_crop([100, 100, 180, 600], orig_size, crop_box)
    assert remapped is not None
    assert remapped[0] < remapped[2]

    # Verify gray background pixels inside the box were lifted to white while dark strokes stayed dark
    with Image.open(io.BytesIO(processed_bytes)) as proc_img:
        gray = proc_img.convert("L")
        c_left, c_top, _c_right, _c_bottom = crop_box
        # Gray background spot at (550, 140) on original image -> white (~255)
        assert gray.getpixel((550 - c_left, 140 - c_top)) >= 245
        # Dark stroke spot at (200, 140) on original image -> still very dark
        assert gray.getpixel((200 - c_left, 140 - c_top)) <= 40

    # Rescue tests: ZERO duplication across all 3 scenarios
    # a) Swallowed completely -> inserted cleanly at top as # Project Alpha
    swallowed_md = "Date: 2026-12-09\n\n- Test 1\n- Test 2"
    explicit = [{"level": 1, "markdown_prefix": "#", "box_2d": [100, 100, 180, 600]}]
    rescued = module.enforce_explicit_page_headings_for_ollama(
        swallowed_md,
        buf.getvalue(),
        explicit,
        ink_vertical_span=(100.0, 520.0),
        page_number=1,
        crop_ocr_fn=lambda _bytes, _pno: "Project Alpha",
    )
    assert rescued.startswith("# Project Alpha\n\nDate: 2026-12-09")
    assert rescued.count("Project Alpha") == 1

    # b) Already transcribed as unformatted bold -> upgraded in-place, NEVER duplicated
    bold_md = "Date: 2026-12-09\n**Project Alpha**\n\n- Test 1"
    upgraded = module.apply_explicit_heading_to_markdown(
        bold_md, "Project Alpha", "##", [100, 100, 180, 600], ink_vertical_span=(100.0, 520.0)
    )
    assert "## Project Alpha" in upgraded
    assert upgraded.count("Project Alpha") == 1

    # c) Glued onto same line with another sentence -> split cleanly, ZERO duplication
    glued_md = "Date: 2026-12-09 Project Alpha - Test 1"
    split = module.apply_explicit_heading_to_markdown(
        glued_md, "Project Alpha", "##", [100, 100, 180, 600], ink_vertical_span=(100.0, 520.0)
    )
    assert "## Project Alpha" in split
    assert split.count("Project Alpha") == 1


def test_strict_heading_prompts_edit_studio_heading_regions_and_outline_format(
    load_sync_module,
    tmp_path: Path,
) -> None:
    module = load_sync_module()

    # 1. Standard OCR prompts forbid guessing headings from size/underline
    for prompt in (
        module.LOCAL_OLLAMA_PROMPT,
        module.QWEN3_VL_OCR_PROMPT,
        module.CLOUD_VLM_OCR_PROMPT,
    ):
        assert "Do NOT guess or invent Markdown headings" in prompt
        assert "noticeably larger handwriting" not in prompt

    # 2. Edit Studio `heading` regions H1..H4: never masked out, invalidate page hash when level changes
    note_file = tmp_path / "HeadingsTest.note"
    note_file.write_bytes(
        _build_synthetic_note_with_titles(pages=[{"orientation": "1000"}], titles=[])
    )
    base_hashes = ["base-p1"]
    module.save_edit_regions(
        note_file,
        {
            "schema_version": 1,
            "pages": [
                {
                    "page_number": 1,
                    "page_hash": "base-p1",
                    "regions": [
                        {"id": "h-1", "kind": "heading", "box_2d": [100, 100, 160, 500], "heading_level": 1},
                        {"id": "img-1", "kind": "image", "box_2d": [500, 100, 700, 500]},
                    ],
                }
            ],
        },
    )
    hashes_h1, regions_h1 = module.effective_page_hashes_with_edit_regions(base_hashes, note_file)
    assert len(regions_h1[1]) == 2
    assert regions_h1[1][0]["kind"] == "heading"
    assert regions_h1[1][0]["heading_level"] == 1

    # Masking removes `img-1` (with 1% padding) but keeps `h-1` unmasked!
    from PIL import Image, ImageDraw
    import io

    img = Image.new("RGB", (500, 500), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    draw.rectangle((60, 60, 200, 75), fill=(10, 10, 10))    # inside heading [100..160, 100..500]
    draw.rectangle((60, 290, 200, 320), fill=(10, 10, 10))  # inside image [500..700, 100..500]
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    masked_bytes = module.mask_page_image_bytes_for_ocr(buf.getvalue(), regions_h1[1])
    with Image.open(io.BytesIO(masked_bytes)) as m_img:
        assert m_img.getpixel((100, 65)) != (255, 255, 255)  # heading preserved
        assert m_img.getpixel((100, 305)) == (255, 255, 255) # image masked

    # Changing H1 -> H3 changes page hash cleanly
    module.save_edit_regions(
        note_file,
        {
            "schema_version": 1,
            "pages": [
                {
                    "page_number": 1,
                    "page_hash": "base-p1",
                    "regions": [
                        {"id": "h-1", "kind": "heading", "box_2d": [100, 100, 160, 500], "heading_level": 3},
                        {"id": "img-1", "kind": "image", "box_2d": [500, 100, 700, 500]},
                    ],
                }
            ],
        },
    )
    hashes_h3, _ = module.effective_page_hashes_with_edit_regions(base_hashes, note_file)
    assert hashes_h3[0] != hashes_h1[0]

    # 3. Obsidian Outline: H1 presence switches page markers to **Page N** and round-trips cleanly
    formatted_h1 = module.format_ocr_pages(["# Top Title\n\nBody", "## Second Page"])
    assert "**Page 1**" in formatted_h1
    assert "**Page 2**" in formatted_h1
    assert "## Page 1" not in formatted_h1

    md_path = tmp_path / "OutlineTest.md"
    md_path.write_text(f"OCR by: Local Ollama\n\n{formatted_h1}", encoding="utf-8")
    _preamble, parsed_pages = module.parse_existing_markdown_note(md_path)
    assert parsed_pages == {1: "# Top Title\n\nBody", 2: "## Second Page"}


def test_single_hash_tags_and_shorthand_h1_to_h4_rules(
    load_sync_module,
) -> None:
    module = load_sync_module()

    raw = (
        "# bla\n"
        "# test mit Notiz\n"
        "  # indented tag\n"
        "#2026\n"
        "#1 Titel Eins\n"
        "#2 Titel Zwei\n"
        "#3 Titel Drei\n"
        "#4 Titel Vier\n"
        "## Klassisch\n"
        "### Unterkapitel\n"
        "#### Detail\n"
        "```bash\n"
        "# comment in bash\n"
        "#1 stay literal in fence\n"
        "```\n"
    )
    normalized = module.normalize_page_headings(raw)
    lines = normalized.splitlines()

    assert lines[0] == "#bla"
    assert lines[1] == "#test mit Notiz"
    assert lines[2] == "  #indented tag"
    assert lines[3] == "#2026"
    assert lines[4] == "# Titel Eins"
    assert lines[5] == "## Titel Zwei"
    assert lines[6] == "### Titel Drei"
    assert lines[7] == "#### Titel Vier"
    assert lines[8] == "## Klassisch"
    assert lines[9] == "### Unterkapitel"
    assert lines[10] == "#### Detail"
    assert lines[12] == "# comment in bash"
    assert lines[13] == "#1 stay literal in fence"

    # Prompt wording covers #1..#4 and #tag disambiguation
    for prompt in (
        module.LOCAL_OLLAMA_PROMPT,
        module.QWEN3_VL_OCR_PROMPT,
        module.CLOUD_VLM_OCR_PROMPT,
    ):
        assert "#1, #2, #3, #4" in prompt
        assert "#tag" in prompt

    # Downstream preservation + Edit Studio / native H1 rescue after tag normalization
    from PIL import Image
    import io

    blank_png = io.BytesIO()
    Image.new("RGB", (400, 400), (255, 255, 255)).save(blank_png, format="PNG")

    page_md = module.normalize_page_headings("# bla\n\nBody text", convert_single_hash_to_tag=True)
    assert page_md == "#bla\n\nBody text"

    rescued = module.enforce_explicit_page_headings_for_ollama(
        page_md,
        blank_png.getvalue(),
        [{"markdown_prefix": "#", "box_2d": [50, 80, 110, 500]}],
        ink_vertical_span=(50.0, 350.0),
        page_number=1,
        crop_ocr_fn=lambda _b, _p: "Project Alpha",
    )
    assert rescued.startswith("# Project Alpha\n")
    assert "#bla" in rescued

    final_page = module.normalize_page_headings(rescued, convert_single_hash_to_tag=False)
    assert final_page.startswith("# Project Alpha\n")
    assert "#bla" in final_page
    formatted = module.format_ocr_pages([final_page])
    assert "**Page 1**" in formatted
    assert "## Page 1" not in formatted


def test_manual_image_placeholder_anchor_and_flow_fallback_positions(
    load_sync_module,
) -> None:
    from PIL import Image, ImageDraw
    import io

    module = load_sync_module()

    # 1. Build synthetic page mimicking Supernote page with light-gray template lines (RGB 210),
    # top ink, middle sketch (image region), lower body text, and bottom ignore strokes.
    img = Image.new("RGB", (800, 1000), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    # Full-height light-gray template grid lines (should NOT count as dark handwriting ink)
    for y_tpl in range(40, 980, 40):
        draw.line((40, y_tpl, 760, y_tpl), fill=(210, 210, 210), width=1)
    # Actual dark handwriting strokes: y=120..360 (top text), y=400..560 (sketch), y=620..760 (closing text), y=880..950 (ignored doodle)
    draw.rectangle((100, 120, 480, 360), fill=(15, 15, 15))
    draw.rectangle((120, 400, 480, 560), fill=(20, 20, 20))
    draw.rectangle((100, 620, 480, 760), fill=(15, 15, 15))
    draw.rectangle((80, 880, 500, 950), fill=(15, 15, 15))

    buf = io.BytesIO()
    img.save(buf, format="PNG")
    raw_bytes = buf.getvalue()

    regions = [
        {"id": "img-1", "kind": "image", "box_2d": [395, 110, 570, 640]},
        {"id": "ign-1", "kind": "ignore", "box_2d": [860, 80, 960, 650]},
    ]

    # 2. Pure white mask default vs visual-anchor mask with draw_image_placeholders=True
    pure_masked = module.mask_page_image_bytes_for_ocr(raw_bytes, regions)
    with Image.open(io.BytesIO(pure_masked)) as pm:
        assert pm.getpixel((375, 480)) == (255, 255, 255)
        assert pm.getpixel((375, 910)) == (255, 255, 255)

    anchored_masked = module.mask_page_image_bytes_for_ocr(
        raw_bytes, regions, draw_image_placeholders=True
    )
    with Image.open(io.BytesIO(anchored_masked)) as am:
        # Ignore box stays completely pure white
        assert am.getpixel((375, 910)) == (255, 255, 255)
        # Inside image box there are dark placeholder label/border pixels drawn for the VLM
        crop_box = am.crop((110, 395, 640, 570)).convert("L")
        min_luma, max_luma = crop_box.getextrema()
        assert min_luma <= 120 and max_luma == 255

    # 3. compute_page_ink_vertical_span ignores template lines AND excluded `ignore` regions
    ink_span = module.compute_page_ink_vertical_span(
        raw_bytes,
        exclude_regions=[r for r in regions if r.get("kind") == "ignore"],
    )
    assert ink_span is not None
    assert 115.0 <= ink_span[0] <= 125.0
    assert 755.0 <= ink_span[1] <= 765.0

    # 4. Page 1 layout: sketch in middle ABOVE checkboxes and subsection heading (placeholder + Y-fallback)
    embed = "![[Attachments/Note/extracted_visuals/page-001-manual-001.jpeg]]"
    page1_md_with_single_bracket = (
        "# Project Alpha\n"
        "- Test 1\n"
        "- Test 2\n"
        "[VISUAL_1]\n"
        "- [x] Yes\n"
        "- [x] Oh no\n"
        "### Unter - Überschrift"
    )
    placed_anchor = module.insert_manual_images_by_vertical_position(
        page1_md_with_single_bracket, regions, [embed], ink_vertical_span=ink_span
    )
    assert placed_anchor.index(embed) > placed_anchor.index("- Test 2")
    assert placed_anchor.index(embed) < placed_anchor.index("- [x] Yes")
    assert placed_anchor.index(embed) < placed_anchor.index("### Unter - Überschrift")

    page1_md_no_anchor = (
        "# Project Alpha\n"
        "Das ist ein wunderbarer Test\n"
        "- Test 1\n"
        "- Test 2\n"
        "- [x] Yes\n"
        "- [x] Oh no\n"
        "- [ ] Lucky!\n"
        "### Unter - Überschrift"
    )
    placed_fallback_p1 = module.insert_manual_images_by_vertical_position(
        page1_md_no_anchor, regions, [embed], ink_vertical_span=ink_span
    )
    assert placed_fallback_p1.index(embed) < placed_fallback_p1.index("### Unter - Überschrift")

    # 5. Page 3 layout: Smiley (`img-1` ~y=650) ABOVE closing line `Das nicht:` on single-newline output
    page3_regions = [
        {"id": "img-1", "kind": "image", "box_2d": [560, 120, 740, 500]},
        {"id": "ign-1", "kind": "ignore", "box_2d": [860, 80, 960, 650]},
    ]
    page3_md_no_anchor = (
        "**WAS PASSIERT?**\n"
        "# Nun, ich bin ready\n"
        "- Punkt 1\n"
        "- Punkt 2\n"
        "Das nicht:"
    )
    placed_fallback_p3 = module.insert_manual_images_by_vertical_position(
        page3_md_no_anchor,
        page3_regions,
        [embed],
        ink_vertical_span=(100.0, 830.0),
    )
    assert placed_fallback_p3.index(embed) < placed_fallback_p3.index("Das nicht:")


def test_edit_studio_h1_enforced_even_with_existing_h1_and_no_false_positive_prompts(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    fitz = pytest.importorskip("fitz")
    from PIL import Image
    import io

    module = load_sync_module({"ocr_provider": "local_ollama", "local_ollama_model": "qwen3.5:9b"})

    # 1. Verify enforce_explicit_page_headings_for_ollama does NOT short-circuit when another H1 exists
    blank_png = io.BytesIO()
    Image.new("RGB", (600, 800), (255, 255, 255)).save(blank_png, format="PNG")

    existing_md_with_other_h1 = (
        "# Existing Heading\n\n"
        "Nun, ich bin ready\n\n"
        "Das nicht:"
    )
    enforced = module.enforce_explicit_page_headings_for_ollama(
        existing_md_with_other_h1,
        blank_png.getvalue(),
        [{"level": 1, "markdown_prefix": "#", "box_2d": [320, 80, 400, 500]}],
        ink_vertical_span=(100.0, 750.0),
        page_number=3,
        crop_ocr_fn=lambda _bytes, _pno: "Nun ich bin ready",
    )
    # Preserves punctuation ("Nun, ich bin ready") and upgrades cleanly to H1
    assert "# Nun, ich bin ready" in enforced
    assert enforced.count("Nun") == 1
    assert "#Nun" not in enforced

    # 2. Full ollama_ocr_selected_pdf_pages test with image + ignore + H1 heading:
    # must NOT leak Explicit Heading Regions into whole-page Ollama prompt, MUST enforce H1.
    pdf_file = tmp_path / "Page3Combo.pdf"
    doc = fitz.open()
    try:
        p = doc.new_page(width=400, height=550)
        p.insert_text((40, 80), "WAS PASSIERT?", fontsize=14)
        p.insert_text((40, 180), "Nun, ich bin ready", fontsize=14)
        p.insert_text((40, 420), "Das nicht:", fontsize=14)
        doc.save(pdf_file)
    finally:
        doc.close()

    prompts_seen: list[str] = []

    def fake_ollama_req(_model, prompt_text, *_args, **_kwargs):
        prompts_seen.append(prompt_text)
        if "[heading-crop]" in " ".join(str(a) for a in _args):
            return ("Nun, ich bin ready", "stop", 10, 5)
        return (
            "WAS PASSIERT?\n\nNun, ich bin ready\n\n[[VISUAL_1]]\n\nDas nicht:",
            "stop",
            100,
            40,
        )

    monkeypatch.setattr(module, "_post_ollama_ocr_request", fake_ollama_req)
    edit_regions_by_page = {
        1: [
            {"id": "img-1", "kind": "image", "box_2d": [460, 80, 680, 420]},
            {"id": "ign-1", "kind": "ignore", "box_2d": [820, 80, 940, 420]},
            {"id": "hd-1", "kind": "heading", "box_2d": [280, 70, 380, 520], "heading_level": 1},
        ]
    }
    pages = module.ollama_ocr_selected_pdf_pages(
        pdf_file,
        [1],
        edit_regions_by_page=edit_regions_by_page,
    )
    assert "Explicit Heading Regions" not in prompts_seen[0]
    assert "# Nun, ich bin ready" in pages[1]
    assert "# WAS PASSIERT?" not in pages[1]

    # 3. Verify strict prompts & unchanged plain titles (Neuer Test, Tabelle, WAS PASSIERT?, Test 4.)
    for prompt in (
        module.LOCAL_OLLAMA_PROMPT,
        module.QWEN3_VL_OCR_PROMPT,
        module.CLOUD_VLM_OCR_PROMPT,
    ):
        assert "NEVER invent or add #, ##, ###, ####, #1, #2, #3, or #4" in prompt
        assert "ANY mark inside or crossing the box" in prompt
        assert "open circles" in prompt

    plain_titles = "Neuer Test\n\nTabelle\n\n**WAS PASSIERT?**\n\nTest 4.\n"
    assert module.normalize_page_headings(plain_titles) == plain_titles


def test_normalize_page_bullets_handles_unicode_dashes_empty_dashes_and_open_circle_lists(
    load_sync_module,
) -> None:
    module = load_sync_module()

    sample = (
        "Ursachen\n"
        "– Gene\n"
        "– Gehirn / Botenstoffe\n"
        "  — Sub-Punkt\n"
        "• Punkt mit Bullet\n"
        "–\n"
        "-\n"
        "---\n"
        "o Liste 1\n"
        "o Liste 2\n"
        "○ Liste 3\n"
        "\n"
        "o single isolated line stays literal\n"
        "```markdown\n"
        "– keep inside fence\n"
        "o Liste inside fence\n"
        "```\n"
    )
    normalized = module.normalize_page_bullets(sample)
    lines = normalized.splitlines()

    assert "- Gene" in lines
    assert "- Gehirn / Botenstoffe" in lines
    assert "  - Sub-Punkt" in lines
    assert "- Punkt mit Bullet" in lines
    assert "–" not in lines
    assert "-" not in lines
    assert "---" in lines
    assert "- Liste 1" in lines
    assert "- Liste 2" in lines
    assert "- Liste 3" in lines
    assert "o single isolated line stays literal" in lines
    assert "– keep inside fence" in lines
    assert "o Liste inside fence" in lines
