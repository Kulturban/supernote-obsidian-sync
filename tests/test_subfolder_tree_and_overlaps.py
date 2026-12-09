"""Unit tests for Obsidian subfolder mirroring, collision-free embeds, Sync Edit parity, and overlapping folder exclusion."""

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


def _write_fake_pdf(pdf_path: Path, text: str = "Page 1") -> None:
    import fitz

    pdf_path.parent.mkdir(parents=True, exist_ok=True)
    doc = fitz.open()
    try:
        page = doc.new_page(width=240, height=320)
        page.insert_text((30, 60), text, fontsize=14)
        doc.save(pdf_path)
    finally:
        doc.close()


def test_subfolder_mirroring_and_unique_attachment_visual_embeds(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    pytest.importorskip("fitz")

    src = tmp_path / "Supernote" / "Note"
    vault = tmp_path / "Vault"
    (vault / ".obsidian").mkdir(parents=True)
    (src / "Dietlimoos").mkdir(parents=True)
    (src / "2025" / "Mathe").mkdir(parents=True)
    (src / "2026" / "Mathe").mkdir(parents=True)

    root_note = src / "Inbox.note"
    picts_note = src / "Dietlimoos" / "PICTS.note"
    test_2025 = src / "2025" / "Mathe" / "Test.note"
    test_2026 = src / "2026" / "Mathe" / "Test.note"

    for p in (root_note, picts_note, test_2025, test_2026):
        p.write_bytes(b"note-bytes")

    module = load_sync_module(
        {
            "vault_dir": str(vault),
            "ocr_provider": "mistral",
            "open_requires_obsidian_running": False,
            "file_stability_wait_seconds": 0,
            "notebooks": [
                {
                    "name": "Note",
                    "source_dir": str(src),
                    "obsidian_note_folder": "Supernote",
                    "attachment_folder": "Attachments/Supernote",
                    "state_file": "note_state.json",
                }
            ],
        }
    )

    monkeypatch.setenv("MISTRAL_API_KEY", "test-key")
    monkeypatch.setattr(module, "is_file_stable", lambda *_args, **_kwargs: True)
    monkeypatch.setattr(module, "convert_note_to_pdf", lambda _n, p: _write_fake_pdf(p))

    def fake_ocr_pdf(_pdf: Path, image_dir: Path, obsidian_image_folder: str) -> str:
        vis_dir = image_dir / "extracted_visuals"
        vis_dir.mkdir(parents=True, exist_ok=True)
        (vis_dir / "page-1-sketch.png").write_bytes(b"png")
        return f"## Page 1\n\n![[{obsidian_image_folder}/extracted_visuals/page-1-sketch.png]]\n"

    monkeypatch.setattr(module, "ocr_pdf", fake_ocr_pdf)

    module.scan_once()

    # Root note stays directly in Supernote/
    root_md = vault / "Supernote" / "Inbox.md"
    assert root_md.exists()
    assert "![[Attachments/Supernote/Inbox/Inbox.pdf]]" in root_md.read_text(encoding="utf-8")

    # Subfolder note uses clean filename inside mirrored subfolder
    picts_md = vault / "Supernote" / "Dietlimoos" / "PICTS.md"
    assert picts_md.exists()
    assert not (vault / "Supernote" / "Dietlimoos - PICTS.md").exists()
    picts_text = picts_md.read_text(encoding="utf-8")
    assert "![[Attachments/Supernote/Dietlimoos/PICTS/PICTS.pdf]]" in picts_text
    assert "![[Attachments/Supernote/Dietlimoos/PICTS/extracted_visuals/page-1-sketch.png]]" in picts_text

    # Identical filenames in nested subfolders do NOT collide in Markdown or attachments
    md_2025 = vault / "Supernote" / "2025" / "Mathe" / "Test.md"
    md_2026 = vault / "Supernote" / "2026" / "Mathe" / "Test.md"
    assert md_2025.exists()
    assert md_2026.exists()
    text_2025 = md_2025.read_text(encoding="utf-8")
    text_2026 = md_2026.read_text(encoding="utf-8")
    assert "![[Attachments/Supernote/2025/Mathe/Test/Test.pdf]]" in text_2025
    assert "![[Attachments/Supernote/2025/Mathe/Test/extracted_visuals/page-1-sketch.png]]" in text_2025
    assert "![[Attachments/Supernote/2026/Mathe/Test/Test.pdf]]" in text_2026
    assert "![[Attachments/Supernote/2026/Mathe/Test/extracted_visuals/page-1-sketch.png]]" in text_2026

    assert (vault / "Attachments" / "Supernote" / "2025" / "Mathe" / "Test" / "Test.pdf").exists()
    assert (vault / "Attachments" / "Supernote" / "2026" / "Mathe" / "Test" / "Test.pdf").exists()


def test_pdf_only_mode_embeds_unique_subfolder_paths(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    pytest.importorskip("fitz")

    src = tmp_path / "Supernote" / "Note"
    vault = tmp_path / "Vault"
    (vault / ".obsidian").mkdir(parents=True)
    (src / "2025" / "Mathe").mkdir(parents=True)
    (src / "2026" / "Mathe").mkdir(parents=True)

    (src / "2025" / "Mathe" / "Test.note").write_bytes(b"n1")
    (src / "2026" / "Mathe" / "Test.note").write_bytes(b"n2")

    module = load_sync_module(
        {
            "vault_dir": str(vault),
            "ocr_provider": "none",
            "open_requires_obsidian_running": False,
            "file_stability_wait_seconds": 0,
            "notebooks": [
                {
                    "name": "Note",
                    "source_dir": str(src),
                    "obsidian_note_folder": "Supernote",
                    "attachment_folder": "Attachments/Supernote",
                    "state_file": "note_none.json",
                }
            ],
        }
    )
    monkeypatch.setattr(module, "is_file_stable", lambda *_args, **_kwargs: True)
    monkeypatch.setattr(module, "convert_note_to_pdf", lambda _n, p: _write_fake_pdf(p))

    module.scan_once()

    t25 = (vault / "Supernote" / "2025" / "Mathe" / "Test.md").read_text(encoding="utf-8")
    t26 = (vault / "Supernote" / "2026" / "Mathe" / "Test.md").read_text(encoding="utf-8")
    assert "![[Attachments/Supernote/2025/Mathe/Test/Test.pdf]]" in t25
    assert "![[Attachments/Supernote/2026/Mathe/Test/Test.pdf]]" in t26


def test_sync_edit_preview_payload_uses_subfolder_defaults_and_respects_override(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    pytest.importorskip("fitz")

    src = tmp_path / "Supernote" / "Note"
    vault = tmp_path / "Vault"
    (vault / ".obsidian").mkdir(parents=True)
    (src / "Dietlimoos").mkdir(parents=True)
    picts = src / "Dietlimoos" / "PICTS.note"
    picts.write_bytes(b"picts")

    module = load_sync_module(
        {
            "vault_dir": str(vault),
            "ocr_provider": "local_ollama",
            "open_requires_obsidian_running": False,
            "notebooks": [
                {
                    "name": "Note",
                    "source_dir": str(src),
                    "obsidian_note_folder": "Supernote",
                    "attachment_folder": "Attachments/Supernote",
                    "state_file": "note_state.json",
                }
            ],
        }
    )
    monkeypatch.setattr(module, "convert_note_to_pdf", lambda _n, p: _write_fake_pdf(p))

    payload = module.prepare_edit_preview_payload(str(picts), folder_name="Note")
    assert payload["default_note_name"] == "PICTS"
    assert payload["note_name"] == "PICTS"
    assert payload["default_obsidian_folder"] == "Supernote/Dietlimoos"
    assert payload["custom_obsidian_folder"] == ""

    # Manual custom_obsidian_folder override takes precedence over subfolder mirroring
    module.save_edit_regions(
        picts,
        {
            "schema_version": 1,
            "note_path": str(picts.resolve()),
            "custom_note_name": "Custom PICTS",
            "custom_obsidian_folder": "Archive/Special",
            "pages": [],
        },
    )
    module.use_notebook(module.NOTEBOOKS[0])
    assert module.resolve_note_markdown_path(picts) == vault / "Archive" / "Special" / "Custom PICTS.md"


@pytest.mark.parametrize("parent_first", [True, False])
def test_overlapping_folder_configs_route_deterministically_in_both_orders(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
    parent_first: bool,
) -> None:
    pytest.importorskip("fitz")

    parent_src = tmp_path / "Supernote" / "Note"
    child_src = parent_src / "Praktikum Dietlimoos"
    sibling_prefix_src = tmp_path / "Supernote" / "NoteArchive"
    vault = tmp_path / "Vault"
    (vault / ".obsidian").mkdir(parents=True)
    (parent_src / "Dietlimoos").mkdir(parents=True)
    child_src.mkdir(parents=True)
    sibling_prefix_src.mkdir(parents=True)

    diet_note = parent_src / "Dietlimoos" / "PICTS.note"
    praktikum_note = child_src / "Tag 5.note"
    archive_note = sibling_prefix_src / "Old.note"
    for p in (diet_note, praktikum_note, archive_note):
        p.write_bytes(b"note")

    nb_parent = {
        "name": "Note",
        "source_dir": str(parent_src),
        "obsidian_note_folder": "GeneralNotes",
        "attachment_folder": "Attachments/General",
        "state_file": "parent_state.json",
    }
    nb_child = {
        "name": "Praktikum",
        "source_dir": str(child_src),
        "obsidian_note_folder": "Studium/Praktikum",
        "attachment_folder": "Attachments/Praktikum",
        "state_file": "child_state.json",
    }
    nb_sibling = {
        "name": "Archive",
        "source_dir": str(sibling_prefix_src),
        "obsidian_note_folder": "ArchiveNotes",
        "attachment_folder": "Attachments/Archive",
        "state_file": "archive_state.json",
    }

    notebooks = [nb_parent, nb_child, nb_sibling] if parent_first else [nb_child, nb_parent, nb_sibling]

    module = load_sync_module(
        {
            "vault_dir": str(vault),
            "ocr_provider": "mistral",
            "open_requires_obsidian_running": False,
            "file_stability_wait_seconds": 0,
            "notebooks": notebooks,
        }
    )

    excluded = module.compute_excluded_child_source_dirs(parent_src, notebooks)
    assert excluded == [child_src.resolve()]

    discovered_parent = module.discover_syncable_files_in_source(parent_src, excluded_dirs=excluded)
    assert discovered_parent == [diet_note]

    processed_calls: list[tuple[str, str]] = []
    monkeypatch.setenv("MISTRAL_API_KEY", "test-key")
    monkeypatch.setattr(module, "is_file_stable", lambda *_args, **_kwargs: True)
    monkeypatch.setattr(module, "convert_note_to_pdf", lambda _n, p: _write_fake_pdf(p))

    def fake_ocr_pdf(_pdf: Path, _image_dir: Path, _obs_folder: str) -> str:
        processed_calls.append((module.ACTIVE_NOTEBOOK["name"], str(module.OBSIDIAN_NOTE_DIR)))
        return "## Page 1\n\nContent\n"

    monkeypatch.setattr(module, "ocr_pdf", fake_ocr_pdf)

    # 1. Multi-file --file batch crossing parent & child notebooks must process each file ONCE in the most specific notebook
    module.scan_once(note_file_filter=[str(diet_note), str(praktikum_note)])
    assert sorted(name for name, _ in processed_calls) == ["Note", "Praktikum"]
    assert (vault / "GeneralNotes" / "Dietlimoos" / "PICTS.md").exists()
    assert (vault / "Studium" / "Praktikum" / "Tag 5.md").exists()
    assert not (vault / "GeneralNotes" / "Praktikum Dietlimoos" / "Tag 5.md").exists()

    # 2. prepare_edit_preview_payload must also resolve Praktikum (not Note) regardless of config order
    payload = module.prepare_edit_preview_payload(str(praktikum_note))
    assert payload["folder_name"] == "Praktikum"
    assert payload["default_obsidian_folder"] == "Studium/Praktikum"
    assert payload["default_note_name"] == "Tag 5"

    # 3. Full scan_once picks up only remaining Archive note, never duplicating Praktikum inside Note
    processed_calls.clear()
    module.scan_once()
    assert [name for name, _ in processed_calls] == ["Archive"]
    assert (vault / "ArchiveNotes" / "Old.md").exists()
