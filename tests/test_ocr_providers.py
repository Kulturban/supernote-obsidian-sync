"""Unit tests for Supsidian's OCR provider helpers.

All imports use a temporary HOME so tests never load or write a user's real
Supsidian configuration, logs, vault, or processed-note state.
"""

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
    """Import a fresh backend module configured entirely below ``tmp_path``."""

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


@pytest.mark.parametrize(
    ("provider", "function_name"),
    [
        ("mistral", "mistral_ocr_pdf"),
        ("local_ollama", "local_ollama_ocr_pdf"),
        ("hybrid_marker_olmocr", "hybrid_marker_olmocr_pdf"),
    ],
)
def test_provider_dispatches_to_selected_provider(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    provider: str,
    function_name: str,
) -> None:
    module = load_sync_module()
    calls: list[tuple[Path, Path, str]] = []

    def fake_provider(pdf_file: Path, image_dir: Path, obsidian_image_folder: str) -> str:
        calls.append((pdf_file, image_dir, obsidian_image_folder))
        return f"{provider} result"

    monkeypatch.setattr(module, function_name, fake_provider)
    monkeypatch.setattr(module, "OCR_PROVIDER", provider)

    assert module.ocr_pdf(Path("note.pdf"), Path("images"), "Attachments/Test") == f"{provider} result"
    assert calls == [(Path("note.pdf"), Path("images"), "Attachments/Test")]


def test_provider_dispatch_rejects_unknown_provider(load_sync_module, monkeypatch: pytest.MonkeyPatch) -> None:
    module = load_sync_module()
    monkeypatch.setattr(module, "OCR_PROVIDER", "unknown_provider")

    with pytest.raises(RuntimeError, match="Unsupported OCR provider 'unknown_provider'"):
        module.ocr_pdf(Path("note.pdf"), Path("images"), "Attachments/Test")


def test_progress_event_emits_machine_readable_json(load_sync_module, capsys: pytest.CaptureFixture[str]) -> None:
    module = load_sync_module()

    event = module.progress_event("ocr", provider="local_ollama", page=2, total_pages=5)

    captured = capsys.readouterr().out.strip()
    assert event == {
        "stage": "ocr",
        "provider": "local_ollama",
        "page": 2,
        "total_pages": 5,
    }
    assert captured.startswith("SUSPIDIAN_PROGRESS:")
    assert '"stage": "ocr"' in captured
    assert '"page": 2' in captured


def test_process_note_non_local_provider_uses_existing_dispatcher(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module()
    note_file = tmp_path / "source" / "Test.note"
    note_file.parent.mkdir(parents=True)
    note_file.write_bytes(b"note")
    monkeypatch.setattr(module, "OCR_PROVIDER", "mistral")
    monkeypatch.setattr(module, "OBSIDIAN_NOTE_DIR", tmp_path / "vault" / "notes")
    monkeypatch.setattr(module, "PDF_DIR", tmp_path / "vault" / "attachments")
    monkeypatch.setattr(module, "ACTIVE_ATTACHMENT_FOLDER", "Attachments/Test")

    calls: list[str] = []

    def fake_convert(_note_file: Path, pdf_file: Path) -> None:
        pdf_file.parent.mkdir(parents=True, exist_ok=True)
        pdf_file.write_bytes(b"pdf")

    def fake_ocr_pdf(_pdf_file: Path, _image_dir: Path, _obsidian_image_folder: str) -> str:
        calls.append("dispatcher")
        return "## Page 1\n\nmistral text\n"

    def fail_incremental(*_args) -> str:
        raise AssertionError("local incremental OCR should not run for non-local providers")

    def fail_hybrid(*_args) -> str:
        raise AssertionError("hybrid OCR should not run for mistral")

    monkeypatch.setattr(module, "convert_note_to_pdf", fake_convert)
    monkeypatch.setattr(module, "ocr_pdf", fake_ocr_pdf)
    monkeypatch.setattr(module, "local_ollama_ocr_pdf_incremental", fail_incremental)
    monkeypatch.setattr(module, "hybrid_marker_olmocr_pdf", fail_hybrid)

    module.process_note(note_file)

    assert calls == ["dispatcher"]
    assert (tmp_path / "vault" / "notes" / "source - Test.md").exists()


@pytest.mark.parametrize(
    ("provider", "provider_function_name"),
    [
        ("local_ollama", "local_ollama_ocr_pdf_incremental"),
        ("hybrid_marker_olmocr", "hybrid_marker_olmocr_pdf"),
    ],
)
def test_process_note_unloads_ollama_once_after_local_provider_success(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
    provider: str,
    provider_function_name: str,
) -> None:
    module = load_sync_module()
    note_file = tmp_path / "source" / "Test.note"
    note_file.parent.mkdir(parents=True)
    note_file.write_bytes(b"note")
    monkeypatch.setattr(module, "OCR_PROVIDER", provider)
    monkeypatch.setattr(module, "OBSIDIAN_NOTE_DIR", tmp_path / "vault" / "notes")
    monkeypatch.setattr(module, "PDF_DIR", tmp_path / "vault" / "attachments")
    monkeypatch.setattr(module, "ACTIVE_ATTACHMENT_FOLDER", "Attachments/Test")

    unload_calls: list[str] = []

    def fake_convert(_note_file: Path, pdf_file: Path) -> None:
        pdf_file.parent.mkdir(parents=True, exist_ok=True)
        pdf_file.write_bytes(b"pdf")

    def fake_provider(*_args) -> str:
        return "## Page 1\n\nlocal text\n"

    monkeypatch.setattr(module, "convert_note_to_pdf", fake_convert)
    monkeypatch.setattr(module, provider_function_name, fake_provider)
    monkeypatch.setattr(module, "unload_local_ollama_model_after_note", lambda: unload_calls.append("unload"))

    module.process_note(note_file)

    assert unload_calls == ["unload"]


def test_process_note_does_not_unload_ollama_for_mistral(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module()
    note_file = tmp_path / "source" / "Test.note"
    note_file.parent.mkdir(parents=True)
    note_file.write_bytes(b"note")
    monkeypatch.setattr(module, "OCR_PROVIDER", "mistral")
    monkeypatch.setattr(module, "OBSIDIAN_NOTE_DIR", tmp_path / "vault" / "notes")
    monkeypatch.setattr(module, "PDF_DIR", tmp_path / "vault" / "attachments")
    monkeypatch.setattr(module, "ACTIVE_ATTACHMENT_FOLDER", "Attachments/Test")

    def fake_convert(_note_file: Path, pdf_file: Path) -> None:
        pdf_file.parent.mkdir(parents=True, exist_ok=True)
        pdf_file.write_bytes(b"pdf")

    monkeypatch.setattr(module, "convert_note_to_pdf", fake_convert)
    monkeypatch.setattr(module, "ocr_pdf", lambda *_args: "## Page 1\n\nmistral text\n")
    monkeypatch.setattr(
        module,
        "unload_local_ollama_model_after_note",
        lambda: (_ for _ in ()).throw(AssertionError("mistral should not unload Ollama")),
    )

    module.process_note(note_file)


def test_process_note_unloads_ollama_if_local_provider_raises_after_start(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module()
    note_file = tmp_path / "source" / "Test.note"
    note_file.parent.mkdir(parents=True)
    note_file.write_bytes(b"note")
    monkeypatch.setattr(module, "OCR_PROVIDER", "local_ollama")
    monkeypatch.setattr(module, "OBSIDIAN_NOTE_DIR", tmp_path / "vault" / "notes")
    monkeypatch.setattr(module, "PDF_DIR", tmp_path / "vault" / "attachments")
    monkeypatch.setattr(module, "ACTIVE_ATTACHMENT_FOLDER", "Attachments/Test")

    unload_calls: list[str] = []

    def fake_convert(_note_file: Path, pdf_file: Path) -> None:
        pdf_file.parent.mkdir(parents=True, exist_ok=True)
        pdf_file.write_bytes(b"pdf")

    def failing_local_provider(*_args) -> str:
        raise RuntimeError("OCR failed after starting")

    monkeypatch.setattr(module, "convert_note_to_pdf", fake_convert)
    monkeypatch.setattr(module, "local_ollama_ocr_pdf_incremental", failing_local_provider)
    monkeypatch.setattr(module, "unload_local_ollama_model_after_note", lambda: unload_calls.append("unload"))

    with pytest.raises(RuntimeError, match="OCR failed after starting"):
        module.process_note(note_file)

    assert unload_calls == ["unload"]


def test_unload_local_ollama_model_runs_ollama_stop_when_enabled(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    module = load_sync_module({"local_ollama_model": "test-model"})
    calls: list[list[str]] = []

    class FakeCompletedProcess:
        returncode = 0
        stdout = "stopped"
        stderr = ""

    def fake_run(args: list[str], **_kwargs) -> FakeCompletedProcess:
        calls.append(args)
        return FakeCompletedProcess()

    monkeypatch.setattr(module.subprocess, "run", fake_run)

    module.unload_local_ollama_model_after_note()

    assert calls == [["ollama", "stop", "test-model"]]


def test_unload_local_ollama_model_does_not_raise_when_stop_fails(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    module = load_sync_module({"local_ollama_model": "test-model"})

    class FakeCompletedProcess:
        returncode = 1
        stdout = ""
        stderr = "not running"

    monkeypatch.setattr(module.subprocess, "run", lambda *_args, **_kwargs: FakeCompletedProcess())

    module.unload_local_ollama_model_after_note()


def test_unload_local_ollama_model_does_nothing_when_disabled(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    module = load_sync_module({"local_ollama_unload_after_note": False})

    monkeypatch.setattr(
        module.subprocess,
        "run",
        lambda *_args, **_kwargs: (_ for _ in ()).throw(AssertionError("ollama stop should not run")),
    )

    module.unload_local_ollama_model_after_note()


def test_unload_local_ollama_model_does_not_raise_when_ollama_missing(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    module = load_sync_module({"local_ollama_model": "test-model"})

    def missing_ollama(*_args, **_kwargs):
        raise FileNotFoundError("ollama")

    monkeypatch.setattr(module.subprocess, "run", missing_ollama)

    module.unload_local_ollama_model_after_note()


@pytest.mark.parametrize("configured_provider", [None, ""])
def test_legacy_or_empty_provider_effectively_defaults_to_mistral(
    load_sync_module,
    configured_provider: str | None,
) -> None:
    config = {} if configured_provider is None else {"ocr_provider": configured_provider}
    module = load_sync_module(config)

    assert module.OCR_PROVIDER == "mistral"


@pytest.mark.parametrize(
    ("config_existed", "raw_config", "expected_provider", "expected_default"),
    [
        (False, {}, "local_ollama", "1"),
        (True, {}, "mistral", "2"),
        (True, {"ocr_provider": "local_ollama"}, "local_ollama", "1"),
        (True, {"ocr_provider": "mistral"}, "mistral", "2"),
        (
            True,
            {"ocr_provider": "hybrid_marker_olmocr"},
            "hybrid_marker_olmocr",
            "3",
        ),
    ],
)
def test_setup_provider_defaults(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    config_existed: bool,
    raw_config: dict,
    expected_provider: str,
    expected_default: str,
) -> None:
    module = load_sync_module()
    prompts: list[tuple[str, str]] = []

    def choose_default(prompt: str, default: str = "") -> str:
        prompts.append((prompt, default))
        return default

    monkeypatch.setattr(module, "ask", choose_default)

    assert module.choose_setup_ocr_provider(config_existed, raw_config) == expected_provider
    assert prompts[-1][1] == expected_default


@pytest.mark.parametrize(
    ("choice", "expected_provider"),
    [
        ("3", "hybrid_marker_olmocr"),
        ("hybrid", "hybrid_marker_olmocr"),
    ],
)
def test_setup_provider_accepts_hybrid_choices(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    choice: str,
    expected_provider: str,
) -> None:
    module = load_sync_module()
    monkeypatch.setattr(module, "ask", lambda _prompt, _default="": choice)

    assert module.choose_setup_ocr_provider(False, {}) == expected_provider


def test_unknown_setup_provider_defaults_to_mistral(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    module = load_sync_module()
    defaults: list[str] = []

    def choose_default(_prompt: str, default: str = "") -> str:
        defaults.append(default)
        return default

    monkeypatch.setattr(module, "ask", choose_default)

    assert module.choose_setup_ocr_provider(True, {"ocr_provider": "unsupported"}) == "mistral"
    assert defaults == ["2"]
    assert "not selectable in setup" in capsys.readouterr().out


def test_hybrid_setup_saves_marker_command_and_reports_missing_marker(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    module = load_sync_module()

    def answer(prompt: str, default: str = "") -> str:
        if prompt.startswith("OCR strategy"):
            return "3"
        if prompt.startswith("Path or command for marker_single"):
            return "/custom/path/marker_single"
        return default

    monkeypatch.setattr(module, "ask", answer)
    monkeypatch.setattr(module, "ask_bool", lambda _prompt, default=False: default)
    monkeypatch.setattr(
        module,
        "local_ollama_diagnostics",
        lambda: (True, "available", True, "reachable", False, "missing"),
    )
    monkeypatch.setattr(module.shutil, "which", lambda _command: None)

    module.setup()

    saved_config = json.loads(module.CONFIG_FILE.read_text(encoding="utf-8"))
    assert saved_config["ocr_provider"] == "hybrid_marker_olmocr"
    assert saved_config["hybrid_marker_command"] == "/custom/path/marker_single"
    assert not module.ENV_FILE.exists()
    output = capsys.readouterr().out
    assert "Experimental provider selected" in output
    assert "absolute hybrid_marker_command path" in output


def test_format_ocr_pages_uses_provider_markdown_contract(load_sync_module) -> None:
    module = load_sync_module()

    assert module.format_ocr_pages(["one", "two"]) == (
        "## Page 1\n\n"
        "one\n\n"
        "---\n\n"
        "## Page 2\n\n"
        "two\n"
    )


def test_missing_marker_command_has_clear_error(load_sync_module, monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    module = load_sync_module()
    monkeypatch.setattr(module.shutil, "which", lambda _: None)

    with pytest.raises(
        RuntimeError,
        match="hybrid_marker_olmocr requires marker_single.*ensure marker_single is on PATH",
    ):
        module.run_hybrid_marker(tmp_path / "note.pdf", tmp_path / "marker-output")


def test_run_hybrid_marker_uses_low_memory_profile_by_default(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module()
    captured: dict[str, list[str]] = {}

    class FakeCompletedProcess:
        returncode = 0
        stdout = ""
        stderr = ""

    def fake_run(args: list[str], **_kwargs) -> FakeCompletedProcess:
        captured["args"] = args
        return FakeCompletedProcess()

    monkeypatch.setattr(module.shutil, "which", lambda _command: "/fake/bin/marker_single")
    monkeypatch.setattr(module.subprocess, "run", fake_run)

    module.run_hybrid_marker(tmp_path / "note.pdf", tmp_path / "marker-output")

    args = captured["args"]
    assert args[:2] == ["/fake/bin/marker_single", str(tmp_path / "note.pdf")]
    assert "--output_dir" in args
    assert str(tmp_path / "marker-output") in args
    assert args[args.index("--output_format") + 1] == "markdown"
    assert "--force_ocr" in args
    assert "--disable_multiprocessing" in args
    assert args[args.index("--layout_batch_size") + 1] == "1"
    assert args[args.index("--detection_batch_size") + 1] == "1"
    assert args[args.index("--recognition_batch_size") + 1] == "1"
    assert args[args.index("--table_rec_batch_size") + 1] == "1"
    assert args[args.index("--lowres_image_dpi") + 1] == "72"
    assert args[args.index("--highres_image_dpi") + 1] == "144"
    assert "--disable_tqdm" in args
    assert "--page_range" not in args


def test_run_hybrid_marker_for_page_uses_zero_based_page_range(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module()
    captured: dict[str, list[str]] = {}

    class FakeCompletedProcess:
        returncode = 0
        stdout = ""
        stderr = ""

    def fake_run(args: list[str], **_kwargs) -> FakeCompletedProcess:
        captured["args"] = args
        return FakeCompletedProcess()

    monkeypatch.setattr(module.shutil, "which", lambda _command: "/fake/bin/marker_single")
    monkeypatch.setattr(module.subprocess, "run", fake_run)

    module.run_hybrid_marker_for_page(
        tmp_path / "note.pdf",
        tmp_path / "marker-output",
        25,
    )

    args = captured["args"]
    assert args[args.index("--page_range") + 1] == "24"


def test_copy_marker_visuals_filters_unsafe_and_unreferenced_assets(load_sync_module, tmp_path: Path) -> None:
    module = load_sync_module()
    marker_dir = tmp_path / "marker-output"
    marker_dir.mkdir()
    crop = marker_dir / "_page_0_Picture_6.jpeg"
    crop.write_bytes(b"cropped visual")
    (marker_dir / "page-001.png").write_bytes(b"full page")
    (marker_dir / "unreferenced.jpeg").write_bytes(b"not linked")
    outside_asset = tmp_path / "outside.jpeg"
    outside_asset.write_bytes(b"outside")
    (marker_dir / "result.md").write_text(
        "\n".join(
            [
                "![](_page_0_Picture_6.jpeg)",
                "![](https://example.com/external.jpeg)",
                "![](../outside.jpeg)",
                "![](missing.jpeg)",
                "![](page-001.png)",
            ]
        ),
        encoding="utf-8",
    )

    extracted_dir = tmp_path / "extracted_visuals"
    visuals = module.copy_marker_visuals(marker_dir, extracted_dir)

    assert len(visuals) == 1
    assert visuals[0]["copied_filename"] == "page-001-visual-001.jpeg"
    assert visuals[0]["assigned_page"] == 1
    assert visuals[0]["marker_page_index"] == 0
    assert (extracted_dir / "page-001-visual-001.jpeg").read_bytes() == b"cropped visual"
    assert not (extracted_dir / "page-001-visual-002.png").exists()
    assert not (extracted_dir / "unreferenced.jpeg").exists()


@pytest.mark.parametrize(
    ("filename", "marker_page_index", "human_page"),
    [
        ("_page_0_Picture_6.jpeg", 0, 1),
        ("_page_1_Picture_6.jpeg", 1, 2),
    ],
)
def test_marker_zero_based_filename_maps_to_human_page(
    load_sync_module,
    filename: str,
    marker_page_index: int,
    human_page: int,
) -> None:
    module = load_sync_module()

    assert module.marker_page_index_from_filename(Path(filename)) == marker_page_index

    marker_dir = Path(module.tempfile.mkdtemp())
    try:
        asset = marker_dir / filename
        asset.write_bytes(b"crop")
        (marker_dir / "result.md").write_text(f"![]({filename})", encoding="utf-8")
        visuals = module.copy_marker_visuals(marker_dir, marker_dir / "copied")
        assert visuals[0]["assigned_page"] == human_page
    finally:
        module.shutil.rmtree(marker_dir)


def test_hybrid_uses_obsidian_embed_for_copied_visual(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module()

    marker_page_ranges: list[str | None] = []

    def fake_marker(_pdf_file: Path, marker_dir: Path, page_range: str | None = None) -> None:
        marker_page_ranges.append(page_range)
        marker_dir.mkdir(parents=True)
        (marker_dir / "_page_0_Picture_6.jpeg").write_bytes(b"crop")
        (marker_dir / "result.md").write_text(
            "Drawing\n\n![](_page_0_Picture_6.jpeg)\n\nList",
            encoding="utf-8",
        )

    monkeypatch.setattr(module, "run_hybrid_marker", fake_marker)
    monkeypatch.setattr(module, "ollama_ocr_pdf_pages", lambda _: ["Drawing\n\nList"])

    markdown = module.hybrid_marker_olmocr_pdf(
        tmp_path / "note.pdf",
        tmp_path / "attachments" / "LocalOCR-Test",
        "Attachments/Supernote/StudyNotes/LocalOCR-Test",
    )

    embed = "![[Attachments/Supernote/StudyNotes/LocalOCR-Test/extracted_visuals/page-001-visual-001.jpeg]]"
    assert embed in markdown
    assert "![](extracted_visuals/" not in markdown
    assert markdown.index(embed) < markdown.index("List")
    assert marker_page_ranges == [None]


def test_marker_order_prefers_unique_following_then_previous_anchor(load_sync_module) -> None:
    module = load_sync_module()
    embed = "![[Attachments/Test/extracted_visuals/page-001-visual-001.jpeg]]"

    following_result, following_placed = module.place_visual_by_marker_order(
        "Drawing\n\nList\n- One",
        {"marker_text_before": "Drawing", "marker_text_after": "List"},
        embed,
    )
    assert following_placed is True
    assert following_result.count(embed) == 1
    assert following_result.index(embed) < following_result.index("List")

    previous_result, previous_placed = module.place_visual_by_marker_order(
        "Drawing\n\nDifferent section",
        {"marker_text_before": "Drawing", "marker_text_after": "Missing"},
        embed,
    )
    assert previous_placed is True
    assert previous_result.count(embed) == 1
    assert previous_result.index(embed) > previous_result.index("Drawing")


def test_marker_order_ambiguous_anchor_uses_page_local_fallback(load_sync_module) -> None:
    module = load_sync_module()
    embed = "![[Attachments/Test/extracted_visuals/page-001-visual-001.jpeg]]"
    page_text = "List\n- One\n\nList\n- Two"

    unchanged, placed = module.place_visual_by_marker_order(
        page_text,
        {"marker_text_before": None, "marker_text_after": "List"},
        embed,
    )
    fallback = module.append_extracted_visuals(unchanged, [embed])

    assert placed is False
    assert fallback.count(embed) == 1
    assert "Extracted visuals" not in fallback
    assert fallback.rstrip().endswith(embed)


def test_visual_fallback_is_silent_and_filters_generated_descriptions(load_sync_module) -> None:
    module = load_sync_module()
    page_text = "\n".join(
        [
            "Real note text",
            "This image shows a diagram of the process.",
            "[drawing visible] simple sketch",
            "More note text",
        ]
    )
    embed = "![[Attachments/Test/extracted_visuals/page-001-visual-001.jpeg]]"

    pages = [page_text]
    placed = module.apply_marker_visuals_to_pages(
        pages,
        [
            {
                "copied_filename": "page-001-visual-001.jpeg",
                "assigned_page": 1,
                "marker_text_before": None,
                "marker_text_after": None,
            }
        ],
        "Attachments/Test",
    )

    assert placed == 0
    assert embed in pages[0]
    assert "Extracted visuals" not in pages[0]
    assert "This image shows" not in pages[0]
    assert "[drawing visible]" not in pages[0]
    assert "Real note text" in pages[0]
    assert "More note text" in pages[0]


def test_task_conversion_does_not_convert_generated_visual_or_markdown_lines(load_sync_module) -> None:
    module = load_sync_module()
    text = "\n".join(
        [
            "## Extracted visuals",
            "# Extracted visuals",
            "### Some heading",
            "![[Attachments/Test/extracted_visuals/page-001-visual-001.jpeg]]",
            "This image shows a diagram.",
            "# Buy milk",
            "#call mum",
        ]
    )

    converted = module.convert_hash_lines_to_tasks(text)

    assert "Extracted visuals" not in converted
    assert "### Some heading" in converted
    assert "- [ ] #task ### Some heading" not in converted
    assert "![[Attachments/Test/extracted_visuals/page-001-visual-001.jpeg]]" in converted
    assert "This image shows" not in converted
    assert "- [ ] #task Buy milk" in converted
    assert "- [ ] #task call mum" in converted


def test_forgiving_html_table_conversion_pads_irregular_rows(load_sync_module) -> None:
    module = load_sync_module()
    html = (
        "<table><tr><th>1</th><th>2</th><th>3</th><th>4</th></tr>"
        "<tr><td>a</td><td><sup>2</sup></td><td></td><td></td><td>yes</td></tr>"
        "<tr><td>b</td><td>value|pipe</td></tr></table>"
    )

    converted, converted_count, unchanged_count = module.convert_html_tables(html, forgiving=True)

    assert converted_count == 1
    assert unchanged_count == 0
    assert "<table" not in converted
    assert "| 1 | 2 | 3 | 4 |  |" in converted
    assert "| --- | --- | --- | --- | --- |" in converted
    assert "| a | ^2 |  |  | yes |" in converted
    assert "| b | value\\|pipe |  |  |  |" in converted


def test_nested_html_table_is_left_unchanged(load_sync_module) -> None:
    module = load_sync_module()
    html = "<table><tr><td>outer <table><tr><td>inner</td></tr></table></td></tr></table>"

    converted, converted_count, unchanged_count = module.convert_html_tables(html, forgiving=True)

    assert converted == html
    assert converted_count == 0
    assert unchanged_count == 1


def test_file_stability_waits_for_ongoing_write_in_first_sync(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module()
    source_dir = tmp_path / "source"
    source_dir.mkdir(parents=True)
    note_file = source_dir / "FreshSync.note"
    note_file.write_bytes(b"partial")

    monkeypatch.setattr(module, "SOURCE_DIR", source_dir)
    monkeypatch.setattr(module, "OBSIDIAN_NOTE_DIR", tmp_path / "vault" / "notes")
    monkeypatch.setattr(module, "PDF_DIR", tmp_path / "vault" / "attachments")
    monkeypatch.setattr(module, "ACTIVE_ATTACHMENT_FOLDER", "Attachments/Test")
    monkeypatch.setattr(module, "STATE_FILE", tmp_path / "state.json")
    monkeypatch.setattr(module, "OPEN_REQUIRES_OBSIDIAN_RUNNING", False)
    monkeypatch.setattr(module, "FILE_STABILITY_WAIT_SECONDS", 1)
    monkeypatch.setattr(module, "OCR_PROVIDER", "none")

    sleep_calls = 0

    def fake_sleep(_seconds: float) -> None:
        nonlocal sleep_calls
        sleep_calls += 1
        if sleep_calls == 1:
            note_file.write_bytes(b"complete-note-payload")

    def fake_convert(_note_file: Path, pdf_file: Path) -> None:
        pdf_file.parent.mkdir(parents=True, exist_ok=True)
        pdf_file.write_bytes(b"pdf-bytes")

    monkeypatch.setattr(module.time, "sleep", fake_sleep)
    monkeypatch.setattr(module, "convert_note_to_pdf", fake_convert)

    module.scan_active_notebook_once()

    md_file = tmp_path / "vault" / "notes" / "FreshSync.md"
    assert sleep_calls == 2
    assert md_file.exists()
    state = json.loads((tmp_path / "state.json").read_text(encoding="utf-8"))
    assert state[str(note_file)] == module.note_state_signature(note_file)


def test_process_note_without_ocr_creates_md_with_frontmatter_and_preserves_manual_edits(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module({"ocr_provider": "none"})
    source_dir = tmp_path / "source"
    source_dir.mkdir(parents=True)
    note_file = source_dir / "Sketch.note"
    note_file.write_bytes(b"note-v1")

    monkeypatch.setattr(module, "SOURCE_DIR", source_dir)
    monkeypatch.setattr(module, "OBSIDIAN_NOTE_DIR", tmp_path / "vault" / "notes")
    monkeypatch.setattr(module, "PDF_DIR", tmp_path / "vault" / "attachments")
    monkeypatch.setattr(module, "ACTIVE_ATTACHMENT_FOLDER", "Attachments/Test")

    def fake_convert(_note_file: Path, pdf_file: Path) -> None:
        pdf_file.parent.mkdir(parents=True, exist_ok=True)
        pdf_file.write_bytes(b"pdf-content")

    monkeypatch.setattr(module, "convert_note_to_pdf", fake_convert)

    module.process_note(note_file)

    md_file = tmp_path / "vault" / "notes" / "Sketch.md"
    pdf_file = tmp_path / "vault" / "attachments" / "Sketch" / "Sketch.pdf"
    assert pdf_file.exists()
    assert md_file.exists()
    content = md_file.read_text(encoding="utf-8")
    assert content.startswith("---\n")
    assert 'title: "Sketch"' in content
    assert "ocr: false" in content
    assert "![[Sketch.pdf]]" in content

    manual_content = content + "\n## Manual user notes\nDo not overwrite me.\n"
    md_file.write_text(manual_content, encoding="utf-8")
    note_file.write_bytes(b"note-v2")

    module.process_note(note_file)

    assert md_file.read_text(encoding="utf-8") == manual_content


def test_process_note_writes_no_intermediate_files_into_vault_during_ocr(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module()
    source_dir = tmp_path / "source"
    source_dir.mkdir(parents=True)
    note_file = source_dir / "CleanVault.note"
    note_file.write_bytes(b"note")

    vault_notes_dir = tmp_path / "vault" / "notes"
    vault_attachments_dir = tmp_path / "vault" / "attachments"
    monkeypatch.setattr(module, "SOURCE_DIR", source_dir)
    monkeypatch.setattr(module, "OBSIDIAN_NOTE_DIR", vault_notes_dir)
    monkeypatch.setattr(module, "PDF_DIR", vault_attachments_dir)
    monkeypatch.setattr(module, "ACTIVE_ATTACHMENT_FOLDER", "Attachments/Test")
    monkeypatch.setattr(module, "OCR_PROVIDER", "mistral")

    vault_files_during_ocr: list[Path] = []

    def fake_convert(_note_file: Path, pdf_file: Path) -> None:
        pdf_file.parent.mkdir(parents=True, exist_ok=True)
        pdf_file.write_bytes(b"pdf")

    def fake_ocr_pdf(_pdf_file: Path, _image_dir: Path, _obsidian_image_folder: str) -> str:
        vault_root = tmp_path / "vault"
        if vault_root.exists():
            vault_files_during_ocr.extend(
                path for path in vault_root.rglob("*") if path.is_file()
            )
        return "## Page 1\n\nRecognized text\n"

    monkeypatch.setattr(module, "convert_note_to_pdf", fake_convert)
    monkeypatch.setattr(module, "ocr_pdf", fake_ocr_pdf)

    module.process_note(note_file)

    assert vault_files_during_ocr == []
    assert not (vault_notes_dir / "CleanVault.note").exists()
    assert (vault_notes_dir / "CleanVault.md").exists()
    assert (vault_attachments_dir / "CleanVault" / "CleanVault.pdf").exists()


def test_scan_once_with_folder_option_scans_only_selected_notebook(
    load_sync_module,
    monkeypatch: pytest.MonkeyPatch,
    tmp_path: Path,
) -> None:
    module = load_sync_module({"open_requires_obsidian_running": False})
    notebooks = [
        {
            "name": "StudyNotes",
            "source_dir": str(tmp_path / "source_a"),
            "obsidian_note_folder": "StudyNotes",
            "attachment_folder": "Attachments/StudyNotes",
            "state_file": "processed_a.json",
        },
        {
            "name": "Didaktik",
            "source_dir": str(tmp_path / "source_b"),
            "obsidian_note_folder": "Didaktik",
            "attachment_folder": "Attachments/Didaktik",
            "state_file": "processed_b.json",
        },
    ]
    monkeypatch.setattr(module, "NOTEBOOKS", notebooks)

    scanned: list[str] = []
    monkeypatch.setattr(
        module,
        "scan_active_notebook_once",
        lambda: scanned.append(module.ACTIVE_NOTEBOOK["name"]),
    )

    module.scan_once(folder_name="didaktik")
    assert scanned == ["Didaktik"]

    with pytest.raises(SystemExit, match="Configured folder not found"):
        module.scan_once(folder_name="NonExistentFolder")
