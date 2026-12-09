import argparse
import base64
import hashlib
import io
import json
import logging
import math
import os
import re
import shutil
import subprocess
import tempfile
import time
from datetime import datetime, timezone
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlsplit, urlunsplit

import requests
from dotenv import load_dotenv


# ------------------------------------------------------------
# SETTINGS PATHS
# ------------------------------------------------------------

APP_VERSION = "0.15.0"


def get_cli_version() -> str:
    try:
        from importlib.metadata import version as pkg_version

        resolved = str(pkg_version("supernote-obsidian-sync")).strip()
        if resolved:
            return resolved
    except Exception:
        pass
    return APP_VERSION


APP_SUPPORT_DIR = (
    Path.home()
    / "Library"
    / "Application Support"
    / "Supernote Obsidian Sync"
)

CONFIG_FILE = APP_SUPPORT_DIR / "config.json"
ENV_FILE = APP_SUPPORT_DIR / ".env"
LOG_FILE = APP_SUPPORT_DIR / "supernote_obsidian_sync.log"
PAGE_CACHE_SCHEMA_VERSION = 1
PAGE_CACHE_CODE_VERSION = "page-cache-v1"
PAGE_CACHE_DIR = APP_SUPPORT_DIR / "page_cache"
PAGE_HASH_DPI = 200
PAGE_HASH_ALPHA = False
PAGE_HASH_VERSION = "rendered-page-hash-v1"
NOTE_PAGE_FINGERPRINT_VERSION = "note-layer-sha256-v1"

LAUNCH_AGENT_LABEL = "com.kulturban.supernote-obsidian-sync"
LAUNCH_AGENTS_DIR = Path.home() / "Library" / "LaunchAgents"
LAUNCH_AGENT_FILE = LAUNCH_AGENTS_DIR / f"{LAUNCH_AGENT_LABEL}.plist"
HOMEBREW_CLI_PATH = "/opt/homebrew/bin/supernote-obsidian-sync"
LAUNCH_AGENT_OUT_LOG = APP_SUPPORT_DIR / "launchagent.out.log"
LAUNCH_AGENT_ERR_LOG = APP_SUPPORT_DIR / "launchagent.err.log"

DEFAULT_CONFIG = {
    "source_dir": "",
    "vault_dir": "",
    "obsidian_note_folder": "Supernote",
    "attachment_folder": "Attachments/Supernote",
    "state_file": "processed_notes.json",
    "check_interval_seconds": 60,
    "file_stability_wait_seconds": 10,
    "supernote_tool_path": "",
    "task_marker": "#",
    "task_tag": "#task",
    "custom_ocr_instructions": [],
    "open_requires_obsidian_running": True,
    "ocr_provider": "mistral",
    "ocr_model": "",
    "ocr_reasoning_effort": "low",
    "gemini_api_key": "",
    "anthropic_api_key": "",
    "openai_api_key": "",
    "local_ollama_url": "http://localhost:11434/api/generate",
    "local_ollama_model": "qwen3.5:9b",
    "local_ollama_fallback_model": "",
    "local_ollama_num_ctx": 16384,
    "local_ollama_num_predict": 2048,
    "local_ollama_repeat_penalty": 1.08,
    "local_ollama_max_image_edge_px": 1680,
    "local_ollama_page_timeout_seconds": 180,
    "local_ollama_unload_after_note": True,
    "local_ollama_preprocess_image": True,
    "local_ollama_skip_blank_pages": True,
    "local_ollama_split_tall_pages": True,
    "local_ollama_split_height_px": 1150,
    "hybrid_marker_command": "marker_single",
    "hybrid_marker_disable_multiprocessing": True,
    "hybrid_marker_layout_batch_size": 1,
    "hybrid_marker_detection_batch_size": 1,
    "hybrid_marker_recognition_batch_size": 1,
    "hybrid_marker_table_rec_batch_size": 1,
    "hybrid_marker_lowres_image_dpi": 72,
    "hybrid_marker_highres_image_dpi": 144,
    "hybrid_marker_disable_tqdm": True,
    "hybrid_qwen_visual_fallback": True,
    "annotated_pdf_pages_mode": "annotated_only",
    "annotated_pdf_color_mode": "color",
}

APP_SUPPORT_DIR.mkdir(parents=True, exist_ok=True)

logging.basicConfig(
    filename=LOG_FILE,
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
)


def log(message: str) -> None:
    print(message)
    logging.info(message)


def progress_event(stage: str, **fields: object) -> dict:
    event = {"stage": stage, **fields}
    print(f"SUSPIDIAN_PROGRESS:{json.dumps(event, sort_keys=True)}", flush=True)
    return event


# ------------------------------------------------------------
# CONFIG
# ------------------------------------------------------------

def expand_path(path_string: str) -> Path:
    """
    Expand ~ and return an absolute Path.
    """
    return Path(path_string).expanduser().resolve()


def load_config() -> dict:
    """
    Load user settings from the macOS Application Support folder.

    If config.json does not exist yet, return DEFAULT_CONFIG so that
    --setup can still run on a fresh installation.
    """
    if not CONFIG_FILE.exists():
        return DEFAULT_CONFIG.copy()

    try:
        loaded_config = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise SystemExit(
            f"Config file is invalid JSON:\n{CONFIG_FILE}\n\n{exc}"
        ) from exc

    config = DEFAULT_CONFIG.copy()
    config.update(loaded_config)
    return config


config = load_config()


def positive_int_or_default(value: object, default: int) -> int:
    try:
        parsed = int(value)
    except (TypeError, ValueError):
        return default
    return parsed if parsed > 0 else default


def slugify(value: str) -> str:
    """
    Create a safe lowercase name for generated state files.
    """
    safe = "".join(
        c.lower() if c.isalnum() else "_"
        for c in value.strip()
    )
    safe = "_".join(part for part in safe.split("_") if part)
    return safe or "notebook"


def is_placeholder_path(value: str) -> bool:
    """
    Detect example/template paths that should not be treated as real config.
    """
    if not value:
        return True

    placeholders = [
        "YOUR_USERNAME",
        "YOUR_SUPERNOTE_ID",
        "YOUR_NOTEBOOK_OR_FOLDER",
        "/path/to/",
        "CHANGE_ME",
    ]

    return any(token in value for token in placeholders)


def normalize_notebooks(raw_config: dict) -> list[dict]:
    """
    Normalize notebook configuration.

    Supports the new multi-folder format and the old single-folder format,
    but ignores empty/example placeholder paths so first-time users do not
    get fake diagnostic errors.
    """
    normalized: list[dict] = []

    configured_notebooks = raw_config.get("notebooks", [])

    if isinstance(configured_notebooks, list):
        for item in configured_notebooks:
            if not isinstance(item, dict):
                continue

            source_dir = str(item.get("source_dir", "")).strip()

            if is_placeholder_path(source_dir):
                continue

            name = str(item.get("name", "")).strip() or Path(source_dir).name or "Supernote"
            slug = slugify(name)

            normalized.append(
                {
                    "name": name,
                    "source_dir": source_dir,
                    "obsidian_note_folder": str(
                        item.get("obsidian_note_folder", name)
                    ).strip() or name,
                    "attachment_folder": str(
                        item.get("attachment_folder", f"Attachments/Supernote/{name}")
                    ).strip() or f"Attachments/Supernote/{name}",
                    "state_file": str(
                        item.get("state_file", f"processed_{slug}.json")
                    ).strip() or f"processed_{slug}.json",
                }
            )

    legacy_source_dir = str(raw_config.get("source_dir", "")).strip()

    if not normalized and not is_placeholder_path(legacy_source_dir):
        name = Path(legacy_source_dir).name or "Supernote"
        slug = slugify(name)

        normalized.append(
            {
                "name": name,
                "source_dir": legacy_source_dir,
                "obsidian_note_folder": str(
                    raw_config.get("obsidian_note_folder", name)
                ).strip() or name,
                "attachment_folder": str(
                    raw_config.get("attachment_folder", f"Attachments/Supernote/{name}")
                ).strip() or f"Attachments/Supernote/{name}",
                "state_file": str(
                    raw_config.get("state_file", f"processed_{slug}.json")
                ).strip() or f"processed_{slug}.json",
            }
        )

    return normalized


NOTEBOOKS = normalize_notebooks(config)

CHECK_INTERVAL_SECONDS = int(config.get("check_interval_seconds", 60))
FILE_STABILITY_WAIT_SECONDS = int(config.get("file_stability_wait_seconds", 10))

SUPERNOTE_TOOL_PATH = expand_path(config["supernote_tool_path"])

TASK_MARKER = config.get("task_marker", "#")
TASK_TAG = config.get("task_tag", "#task")

OPEN_REQUIRES_OBSIDIAN_RUNNING = bool(config.get("open_requires_obsidian_running", True))
CUSTOM_OCR_INSTRUCTION = str(config.get("custom_ocr_instruction", "")).strip()


def normalize_custom_ocr_instructions(raw_config: dict) -> list[dict]:
    raw_items = raw_config.get("custom_ocr_instructions")
    if not isinstance(raw_items, list):
        return []

    normalized: list[dict] = []
    for index, item in enumerate(raw_items, start=1):
        if not isinstance(item, dict):
            continue
        instruction = str(item.get("instruction", "")).strip()
        name = str(item.get("name", "")).strip() or f"Instruction {index}"
        item_id = str(item.get("id", "")).strip() or f"{slugify(name)}-{index}"
        enabled = bool(item.get("enabled", True))
        normalized.append(
            {
                "id": item_id,
                "name": name,
                "enabled": enabled,
                "instruction": instruction,
            }
        )
    return normalized


CUSTOM_OCR_INSTRUCTIONS = normalize_custom_ocr_instructions(config)


def compose_custom_ocr_instruction(
    instructions: list[dict] | None = None,
    legacy_instruction: str | None = None,
) -> str:
    """
    Combine all enabled custom OCR instruction tabs (plus optional legacy
    custom_ocr_instruction) into a single instruction block applied to every
    OCR provider.
    """
    items = CUSTOM_OCR_INSTRUCTIONS if instructions is None else instructions
    legacy = CUSTOM_OCR_INSTRUCTION if legacy_instruction is None else str(legacy_instruction).strip()

    parts: list[str] = []
    seen_texts: set[str] = set()
    for item in items:
        if not isinstance(item, dict) or not item.get("enabled", True):
            continue
        text = str(item.get("instruction", "")).strip()
        if not text:
            continue
        name = str(item.get("name", "")).strip()
        seen_texts.add(text)
        parts.append(f"- {name}: {text}" if name else f"- {text}")

    if legacy and legacy not in seen_texts:
        parts.append(legacy)

    return "\n".join(parts).strip()


def should_run_hash_task_conversion() -> bool:
    """
    Run deterministic hash-line task conversion unless the user explicitly
    disabled the 'Task Conversion' instruction tab.
    """
    for item in CUSTOM_OCR_INSTRUCTIONS:
        if not isinstance(item, dict):
            continue
        item_id = str(item.get("id", "")).strip().lower()
        name = str(item.get("name", "")).strip().lower()
        if item_id == "task-conversion" or name == "task conversion":
            return bool(item.get("enabled", True))
    return True


OCR_PROVIDER = str(config.get("ocr_provider", "mistral")).strip().lower() or "mistral"
OCR_MODEL = str(config.get("ocr_model", "")).strip()
OCR_REASONING_EFFORT_OPTIONS = ("minimal", "low", "medium", "high")


def normalize_ocr_reasoning_effort(value: object) -> str:
    cleaned = str(value or "").strip().lower()
    if cleaned in OCR_REASONING_EFFORT_OPTIONS:
        return cleaned
    return "low"


OCR_REASONING_EFFORT = normalize_ocr_reasoning_effort(config.get("ocr_reasoning_effort", "low"))
GEMINI_API_KEY = str(config.get("gemini_api_key", "")).strip()
ANTHROPIC_API_KEY = str(config.get("anthropic_api_key", "")).strip()
OPENAI_API_KEY = str(config.get("openai_api_key", "")).strip()

CLOUD_VLM_OCR_PROVIDERS = (
    "gemini",
    "claude",
    "openai",
)
CLOUD_OCR_DEFAULT_MODELS = {
    "gemini": "gemini-4-hydrogen",
    "claude": "claude-sonnet-5-5",
    "openai": "gpt-6.1-terra",
}
CLOUD_OCR_API_KEY_CONFIG_KEYS = {
    "gemini": "gemini_api_key",
    "claude": "anthropic_api_key",
    "openai": "openai_api_key",
}
CLOUD_OCR_API_KEY_ENV_VARS = {
    "gemini": "GEMINI_API_KEY",
    "claude": "ANTHROPIC_API_KEY",
    "openai": "OPENAI_API_KEY",
}
CLOUD_VISUAL_EXTRACTION_VERSION = "bbox-pillow-crop-v1"
CLOUD_VISUAL_PADDING_RATIO = 0.035
CLOUD_VISUAL_TRIM_MARGIN_PX = 8
CLOUD_VISUAL_WHITE_THRESHOLD = 248
CLOUD_OCR_MAX_IMAGE_EDGE_PX = positive_int_or_default(
    config.get("cloud_ocr_max_image_edge_px"), 1800
)
CLOUD_SKIP_BLANK_PAGES_LOCALLY = bool(config.get("cloud_skip_blank_pages_locally", True))
LOCAL_OLLAMA_URL = (
    str(config.get("local_ollama_url", "http://localhost:11434/api/generate")).strip()
    or "http://localhost:11434/api/generate"
)
LOCAL_OLLAMA_MODEL = (
    str(config.get("local_ollama_model", "qwen3.5:9b")).strip()
    or "qwen3.5:9b"
)
LOCAL_OLLAMA_FALLBACK_MODEL = str(config.get("local_ollama_fallback_model", "")).strip()
LOCAL_OLLAMA_NUM_CTX = positive_int_or_default(config.get("local_ollama_num_ctx"), 16384)
LOCAL_OLLAMA_NUM_PREDICT = positive_int_or_default(config.get("local_ollama_num_predict"), 2048)
try:
    _parsed_repeat_penalty = float(config.get("local_ollama_repeat_penalty", 1.08))
    LOCAL_OLLAMA_REPEAT_PENALTY = _parsed_repeat_penalty if _parsed_repeat_penalty > 0 else 1.08
except (TypeError, ValueError):
    LOCAL_OLLAMA_REPEAT_PENALTY = 1.08
LOCAL_OLLAMA_MAX_IMAGE_EDGE_PX = positive_int_or_default(
    config.get("local_ollama_max_image_edge_px"), 1680
)
LOCAL_OLLAMA_PAGE_TIMEOUT_SECONDS = positive_int_or_default(
    config.get("local_ollama_page_timeout_seconds"), 180
)
LOCAL_OLLAMA_UNLOAD_AFTER_NOTE = bool(config.get("local_ollama_unload_after_note", True))
LOCAL_OLLAMA_PREPROCESS_IMAGE = bool(config.get("local_ollama_preprocess_image", True))
LOCAL_OLLAMA_SKIP_BLANK_PAGES = bool(config.get("local_ollama_skip_blank_pages", True))
LOCAL_OLLAMA_SPLIT_TALL_PAGES = bool(config.get("local_ollama_split_tall_pages", True))
LOCAL_OLLAMA_SPLIT_HEIGHT_PX = positive_int_or_default(
    config.get("local_ollama_split_height_px"), 1150
)
_BATCH_OLLAMA_UNLOAD_DEFERRED = False
_BATCH_OLLAMA_USED = False
HYBRID_MARKER_COMMAND = (
    str(config.get("hybrid_marker_command", "marker_single")).strip() or "marker_single"
)
HYBRID_MARKER_DISABLE_MULTIPROCESSING = bool(
    config.get("hybrid_marker_disable_multiprocessing", True)
)
HYBRID_MARKER_LAYOUT_BATCH_SIZE = positive_int_or_default(
    config.get("hybrid_marker_layout_batch_size"), 1
)
HYBRID_MARKER_DETECTION_BATCH_SIZE = positive_int_or_default(
    config.get("hybrid_marker_detection_batch_size"), 1
)
HYBRID_MARKER_RECOGNITION_BATCH_SIZE = positive_int_or_default(
    config.get("hybrid_marker_recognition_batch_size"), 1
)
HYBRID_MARKER_TABLE_REC_BATCH_SIZE = positive_int_or_default(
    config.get("hybrid_marker_table_rec_batch_size"), 1
)
HYBRID_MARKER_LOWRES_IMAGE_DPI = positive_int_or_default(
    config.get("hybrid_marker_lowres_image_dpi"), 72
)
HYBRID_MARKER_HIGHRES_IMAGE_DPI = positive_int_or_default(
    config.get("hybrid_marker_highres_image_dpi"), 144
)
HYBRID_MARKER_DISABLE_TQDM = bool(config.get("hybrid_marker_disable_tqdm", True))
HYBRID_QWEN_VISUAL_FALLBACK = bool(config.get("hybrid_qwen_visual_fallback", True))

ANNOTATED_PDF_PAGES_MODE_OPTIONS = ("annotated_only", "all_pages")
ANNOTATED_PDF_COLOR_MODE_OPTIONS = ("color", "bw")


def normalize_annotated_pdf_pages_mode(value: object) -> str:
    cleaned = str(value or "").strip().lower()
    if cleaned in {"all", "all_pages"}:
        return "all_pages"
    return "annotated_only"


def normalize_annotated_pdf_color_mode(value: object) -> str:
    cleaned = str(value or "").strip().lower()
    if cleaned in {"bw", "grayscale", "black_and_white", "monochrome", "sw"}:
        return "bw"
    return "color"


ANNOTATED_PDF_PAGES_MODE = normalize_annotated_pdf_pages_mode(
    config.get("annotated_pdf_pages_mode", "annotated_only")
)
ANNOTATED_PDF_COLOR_MODE = normalize_annotated_pdf_color_mode(
    config.get("annotated_pdf_color_mode", "color")
)
LOCAL_OLLAMA_PIPELINE_VERSION = "ollama-pipeline-v2"
MARKER_VISUAL_MIN_WIDTH_PX = 24
MARKER_VISUAL_MIN_HEIGHT_PX = 24
MARKER_VISUAL_MIN_INK_RATIO = 0.002
MARKER_VISUAL_TRIM_MARGIN_PX = 10
QWEN_FALLBACK_PADDING_RATIO = 0.045
DISABLED_OCR_PROVIDERS = (
    "none",
    "disabled",
    "no_ocr",
    "off",
    "pdf_only",
)
SUPPORTED_OCR_PROVIDERS = (
    "mistral",
    "gemini",
    "claude",
    "openai",
    "local_ollama",
    "hybrid_marker_olmocr",
    "none",
)

ACTIVE_NOTEBOOK = {}
ACTIVE_ATTACHMENT_FOLDER = ""

SOURCE_DIR = Path.home()
VAULT_DIR = expand_path(config["vault_dir"])
OBSIDIAN_NOTE_DIR = VAULT_DIR
PDF_DIR = VAULT_DIR
STATE_FILE = APP_SUPPORT_DIR / "processed_notes.json"


def _is_explicit_absolute_or_tilde(raw_path: str) -> bool:
    cleaned = str(raw_path or "").strip()
    return cleaned.startswith("/") or cleaned.startswith("~")


def _clean_relative_subpath(raw_path: str) -> str:
    parts = [p for p in Path(str(raw_path or "").strip()).parts if p not in ("", ".", "..", "/")]
    return "/".join(parts)


def resolve_obsidian_target_dir(
    raw_folder: str,
    default_vault: Path | None = None,
) -> Path:
    base_vault = default_vault if default_vault is not None else VAULT_DIR
    cleaned = str(raw_folder or "").strip()
    if not cleaned or cleaned == ".":
        return base_vault
    if _is_explicit_absolute_or_tilde(cleaned):
        return Path(cleaned).expanduser().resolve()
    rel = _clean_relative_subpath(cleaned)
    return (base_vault / rel) if rel else base_vault


def resolve_vault_root_for_dir(
    target_dir: Path,
    fallback_vault: Path | None = None,
) -> Path:
    try:
        current = target_dir.expanduser().resolve()
    except OSError:
        current = target_dir.expanduser()

    for candidate in (current, *current.parents):
        if (candidate / ".obsidian").exists():
            return candidate

    configured_vault_raw = str(config.get("vault_dir", "")).strip()
    if fallback_vault is not None and configured_vault_raw and not is_placeholder_path(configured_vault_raw):
        try:
            fallback_resolved = fallback_vault.expanduser().resolve()
        except OSError:
            fallback_resolved = fallback_vault.expanduser()
        if current == fallback_resolved or fallback_resolved in current.parents:
            return fallback_resolved

    return current


def resolve_attachment_dir_and_rel(
    raw_attachment_folder: str,
    effective_vault_root: Path,
) -> tuple[Path, str]:
    cleaned = str(raw_attachment_folder or "").strip()
    if not cleaned or cleaned == ".":
        base_dir = effective_vault_root
    elif _is_explicit_absolute_or_tilde(cleaned):
        base_dir = Path(cleaned).expanduser().resolve()
    else:
        rel = _clean_relative_subpath(cleaned)
        base_dir = (effective_vault_root / rel) if rel else effective_vault_root

    try:
        rel_posix = base_dir.relative_to(effective_vault_root).as_posix()
        if rel_posix == ".":
            rel_posix = ""
    except ValueError:
        rel_posix = _clean_relative_subpath(cleaned) if not _is_explicit_absolute_or_tilde(cleaned) else base_dir.name

    return base_dir, rel_posix


def use_notebook(notebook: dict) -> None:
    """
    Set active paths for the notebook currently being scanned.
    This keeps the existing processing functions simple while allowing
    multiple Supernote source folders and external Obsidian vaults.
    """
    global ACTIVE_NOTEBOOK
    global ACTIVE_ATTACHMENT_FOLDER
    global SOURCE_DIR
    global OBSIDIAN_NOTE_DIR
    global PDF_DIR
    global STATE_FILE

    ACTIVE_NOTEBOOK = notebook

    SOURCE_DIR = expand_path(notebook["source_dir"])
    OBSIDIAN_NOTE_DIR = resolve_obsidian_target_dir(
        str(notebook.get("obsidian_note_folder", "")),
        VAULT_DIR,
    )
    effective_vault = resolve_vault_root_for_dir(OBSIDIAN_NOTE_DIR, VAULT_DIR)
    PDF_DIR, ACTIVE_ATTACHMENT_FOLDER = resolve_attachment_dir_and_rel(
        str(notebook.get("attachment_folder", "")),
        effective_vault,
    )

    state_file_path = Path(notebook["state_file"]).expanduser()

    if state_file_path.is_absolute():
        STATE_FILE = state_file_path
    else:
        STATE_FILE = APP_SUPPORT_DIR / state_file_path


if NOTEBOOKS:
    use_notebook(NOTEBOOKS[0])

load_dotenv(ENV_FILE)


# ------------------------------------------------------------
# APP CHECKS
# ------------------------------------------------------------

def is_obsidian_running() -> bool:
    result = subprocess.run(
        ["pgrep", "-x", "Obsidian"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    return result.returncode == 0


# ------------------------------------------------------------
# STATE
# ------------------------------------------------------------

def load_state() -> dict:
    if not STATE_FILE.exists():
        return {}

    try:
        return json.loads(STATE_FILE.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise SystemExit(
            f"State file is invalid JSON:\n{STATE_FILE}\n\n{exc}"
        ) from exc


def save_state(state: dict) -> None:
    STATE_FILE.parent.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(json.dumps(state, indent=2), encoding="utf-8")


# ------------------------------------------------------------
# HELPERS
# ------------------------------------------------------------

def _file_stability_snapshot(path: Path) -> tuple[int, int, str] | None:
    try:
        stat = path.stat()
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
    except OSError:
        return None
    return (stat.st_size, stat.st_mtime_ns, digest)


def resolve_annotated_pdf_pair(path: Path) -> tuple[Path, Path | None]:
    """
    Given either a `.pdf` path or a `.pdf.mark` / `.mark` path, return
    `(pdf_path, mark_path_if_exists)`.
    """
    lower_name = path.name.lower()
    if lower_name.endswith(".pdf.mark"):
        pdf_path = path.with_name(path.name[:-5])
        mark_path = path
    elif lower_name.endswith(".mark"):
        pdf_path = path.with_suffix(".pdf")
        mark_path = path
    else:
        pdf_path = path
        candidate_pdf_mark = path.with_name(f"{path.name}.mark")
        candidate_stem_mark = path.with_suffix(".mark")
        if candidate_pdf_mark.exists():
            mark_path = candidate_pdf_mark
        elif candidate_stem_mark.exists():
            mark_path = candidate_stem_mark
        else:
            mark_path = None
    return pdf_path, mark_path if (mark_path is not None and mark_path.exists()) else None


def is_annotated_pdf_source(path: Path) -> bool:
    return path.suffix.lower() in {".pdf", ".mark"}


def is_file_stable(path: Path, wait_seconds: int, max_attempts: int = 5) -> bool:
    targets = [path]
    if is_annotated_pdf_source(path):
        pdf_path, mark_path = resolve_annotated_pdf_pair(path)
        targets = []
        if pdf_path.exists():
            targets.append(pdf_path)
        if mark_path is not None and mark_path.exists():
            targets.append(mark_path)
        if not targets:
            return False

    previous = [_file_stability_snapshot(t) for t in targets]
    if any(snap is None for snap in previous):
        return False

    attempts = max(1, int(max_attempts))
    for _ in range(attempts):
        time.sleep(max(0, wait_seconds))
        current = [_file_stability_snapshot(t) for t in targets]
        if any(snap is None for snap in current):
            return False
        if current == previous:
            return True
        previous = current

    return False


def note_state_signature(note_file: Path) -> str:
    if is_annotated_pdf_source(note_file):
        pdf_path, mark_path = resolve_annotated_pdf_pair(note_file)
        pages_mode = normalize_annotated_pdf_pages_mode(ANNOTATED_PDF_PAGES_MODE)
        color_mode = normalize_annotated_pdf_color_mode(ANNOTATED_PDF_COLOR_MODE)
        if pdf_path.exists() and mark_path is not None and mark_path.exists():
            pdf_stat = pdf_path.stat()
            mark_stat = mark_path.stat()
            return (
                f"{mark_stat.st_mtime_ns}:{mark_stat.st_size}:"
                f"{pdf_stat.st_mtime_ns}:{pdf_stat.st_size}:"
                f"{pages_mode}:{color_mode}"
            )
        if mark_path is not None and mark_path.exists():
            mark_stat = mark_path.stat()
            return f"{mark_stat.st_mtime_ns}:{mark_stat.st_size}:{pages_mode}:{color_mode}"
        pdf_stat = pdf_path.stat()
        return f"{pdf_stat.st_mtime_ns}:{pdf_stat.st_size}:{pages_mode}:{color_mode}"

    stat = note_file.stat()
    return f"{stat.st_mtime_ns}:{stat.st_size}"


def write_text_atomically(destination: Path, content: str) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    fd, temp_path_str = tempfile.mkstemp(
        prefix=".supsidian-tmp-",
        suffix=".tmp",
        dir=str(destination.parent),
    )
    temp_path = Path(temp_path_str)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temp_path, destination)
    except Exception:
        temp_path.unlink(missing_ok=True)
        raise


def replace_file_atomically(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    fd, temp_path_str = tempfile.mkstemp(
        prefix=".supsidian-tmp-",
        suffix=".tmp",
        dir=str(destination.parent),
    )
    os.close(fd)
    temp_path = Path(temp_path_str)
    try:
        shutil.copy2(source, temp_path)
        os.replace(temp_path, destination)
    except Exception:
        temp_path.unlink(missing_ok=True)
        raise


def sanitize_note_filename_stem(raw_name: str) -> str:
    cleaned = str(raw_name or "").strip()
    if cleaned.lower().endswith(".md"):
        cleaned = cleaned[:-3].strip()
    elif cleaned.lower().endswith(".note"):
        cleaned = cleaned[:-5].strip()
    elif cleaned.lower().endswith(".pdf.mark"):
        cleaned = cleaned[:-9].strip()
    elif cleaned.lower().endswith(".pdf"):
        cleaned = cleaned[:-4].strip()
    cleaned = "".join(c for c in cleaned if c not in r'\/:*?"<>|').strip()
    return cleaned


def default_safe_name(note_file: Path) -> str:
    target = resolve_annotated_pdf_pair(note_file)[0] if is_annotated_pdf_source(note_file) else note_file
    folder_name = target.parent.name
    file_name = target.stem

    if folder_name == SOURCE_DIR.name:
        name = file_name
    else:
        name = f"{folder_name} - {file_name}"

    return sanitize_note_filename_stem(name) or "Untitled Supernote"


def safe_name(note_file: Path) -> str:
    edit_data = load_edit_regions(note_file)
    if isinstance(edit_data, dict):
        custom_name = sanitize_note_filename_stem(str(edit_data.get("custom_note_name", "")))
        if custom_name:
            return custom_name
    return default_safe_name(note_file)


def _resolve_custom_folder_within_vault(raw_value: str, vault_root: Path) -> str | None:
    cleaned = str(raw_value or "").strip()
    if not cleaned:
        return None
    if cleaned == ".":
        return "."

    try:
        vault_resolved = vault_root.expanduser().resolve()
    except OSError:
        vault_resolved = vault_root.expanduser()

    if _is_explicit_absolute_or_tilde(cleaned):
        try:
            candidate = Path(cleaned).expanduser().resolve()
        except OSError:
            candidate = Path(cleaned).expanduser()
        if candidate == vault_resolved:
            return "."
        try:
            return candidate.relative_to(vault_resolved).as_posix()
        except ValueError:
            log(
                f"Ignoring custom_obsidian_folder outside configured vault '{vault_resolved}': "
                f"{cleaned}"
            )
            return None

    if ".." in Path(cleaned).parts:
        log(
            f"Ignoring custom_obsidian_folder traversal outside configured vault '{vault_resolved}': "
            f"{cleaned}"
        )
        return None

    rel = _clean_relative_subpath(cleaned)
    return rel if rel else "."


def _clean_custom_obsidian_folder(note_file: Path) -> str | None:
    edit_data = load_edit_regions(note_file)
    if not isinstance(edit_data, dict):
        return None
    if "custom_obsidian_folder" not in edit_data:
        return None
    raw_value = str(edit_data.get("custom_obsidian_folder", "")).strip()
    if not raw_value:
        return None
    notebook_vault = resolve_vault_root_for_dir(OBSIDIAN_NOTE_DIR, VAULT_DIR)
    return _resolve_custom_folder_within_vault(raw_value, notebook_vault)


def resolve_note_obsidian_folder_rel(note_file: Path) -> str:
    custom = _clean_custom_obsidian_folder(note_file)
    if custom is not None:
        return custom
    return str(ACTIVE_NOTEBOOK.get("obsidian_note_folder", "")).strip()


def resolve_note_obsidian_dir(note_file: Path) -> Path:
    custom = _clean_custom_obsidian_folder(note_file)
    if custom is not None:
        notebook_vault = resolve_vault_root_for_dir(OBSIDIAN_NOTE_DIR, VAULT_DIR)
        return resolve_obsidian_target_dir(custom, notebook_vault)
    return OBSIDIAN_NOTE_DIR


def resolve_note_attachment_targets(note_file: Path, name: str) -> tuple[Path, str]:
    custom = _clean_custom_obsidian_folder(note_file)
    if custom is None:
        obsidian_image_folder = (
            f"{ACTIVE_ATTACHMENT_FOLDER}/{name}" if ACTIVE_ATTACHMENT_FOLDER else name
        )
        return PDF_DIR / name, obsidian_image_folder

    note_dir = resolve_note_obsidian_dir(note_file)
    override_vault = resolve_vault_root_for_dir(note_dir, VAULT_DIR)
    notebook_vault = resolve_vault_root_for_dir(OBSIDIAN_NOTE_DIR, VAULT_DIR)
    if override_vault == notebook_vault:
        obsidian_image_folder = (
            f"{ACTIVE_ATTACHMENT_FOLDER}/{name}" if ACTIVE_ATTACHMENT_FOLDER else name
        )
        return PDF_DIR / name, obsidian_image_folder

    raw_attachment_folder = str(ACTIVE_NOTEBOOK.get("attachment_folder", "")).strip()
    att_base_dir, att_rel = resolve_attachment_dir_and_rel(raw_attachment_folder, override_vault)
    note_attachment_dir = att_base_dir / name
    obsidian_image_folder = f"{att_rel}/{name}" if att_rel else name
    return note_attachment_dir, obsidian_image_folder


def resolve_note_markdown_path(note_file: Path) -> Path:
    return resolve_note_obsidian_dir(note_file) / f"{safe_name(note_file)}.md"


def extract_mark_page_overlays(mark_file: Path, color_mode: str = "color") -> dict[int, bytes]:
    """
    Extract transparent PNG overlays from a Supernote `.pdf.mark` file, keyed by
    1-based PDF page number. Only pages with non-empty visible strokes are returned.
    """
    try:
        import supernotelib
        from supernotelib import color as sn_color
        from supernotelib import converter as sn_converter
    except ImportError as exc:
        raise RuntimeError(
            "Annotated PDF (.mark) support requires supernotelib in the active Supsidian Python environment."
        ) from exc

    normalized_color = normalize_annotated_pdf_color_mode(color_mode)
    if normalized_color == "color":
        # High-contrast color ink palette (black/navy, royal blue, red-orange accent, white)
        palette = sn_color.ColorPalette(
            sn_color.MODE_RGB,
            (0x0B3D91, 0x1A5FB4, 0xD12C1F, 0xFEFEFE),
            (0x1A5FB4, 0xD12C1F),
        )
    else:
        palette = sn_color.DEFAULT_RGB_COLORPALETTE

    notebook = supernotelib.load_notebook(str(mark_file), policy="loose")
    image_converter = sn_converter.ImageConverter(notebook, palette=palette)
    vo_no_bg = sn_converter.build_visibility_overlay(
        background=sn_converter.VisibilityOverlay.INVISIBLE
    )

    footer = notebook.get_metadata().footer if notebook.get_metadata() is not None else {}
    page_keys = [key for key in (footer or {}).keys() if str(key).startswith("PAGE")]

    overlays: dict[int, bytes] = {}
    total_pages = notebook.get_total_pages()
    for mark_index in range(total_pages):
        pdf_page_number = mark_index + 1
        if mark_index < len(page_keys):
            raw_suffix = str(page_keys[mark_index])[4:]
            if raw_suffix.isdigit() and int(raw_suffix) >= 1:
                pdf_page_number = int(raw_suffix)

        rgba_image = image_converter.convert(mark_index, visibility_overlay=vo_no_bg).convert("RGBA")
        alpha_channel = rgba_image.getchannel("A")
        if alpha_channel.getbbox() is None:
            continue
        non_transparent_pixels = sum(alpha_channel.histogram()[1:])
        if non_transparent_pixels < 12:
            continue

        buf = io.BytesIO()
        rgba_image.save(buf, format="PNG")
        overlays[pdf_page_number] = buf.getvalue()

    return overlays


def convert_annotated_pdf_to_pdf(
    source_path: Path,
    destination_pdf_file: Path,
    pages_mode: str | None = None,
    color_mode: str | None = None,
) -> list[int]:
    """
    Build the Obsidian attachment PDF from an annotated Supernote PDF (`.pdf` + optional `.pdf.mark`),
    applying `pages_mode` ('annotated_only' vs 'all_pages') and `color_mode` ('color' vs 'bw').
    Returns the 1-based original PDF page numbers included in `destination_pdf_file`.
    """
    try:
        import fitz  # PyMuPDF
    except ImportError as exc:
        raise RuntimeError(
            "Annotated PDF processing requires PyMuPDF. Install it in the active Supsidian Python environment."
        ) from exc

    effective_pages_mode = normalize_annotated_pdf_pages_mode(
        ANNOTATED_PDF_PAGES_MODE if pages_mode is None else pages_mode
    )
    effective_color_mode = normalize_annotated_pdf_color_mode(
        ANNOTATED_PDF_COLOR_MODE if color_mode is None else color_mode
    )

    pdf_path, mark_path = resolve_annotated_pdf_pair(source_path)
    destination_pdf_file.parent.mkdir(parents=True, exist_ok=True)

    overlays: dict[int, bytes] = {}
    if mark_path is not None and mark_path.exists():
        overlays = extract_mark_page_overlays(mark_path, color_mode=effective_color_mode)

    if not pdf_path.exists():
        if not overlays:
            raise FileNotFoundError(
                f"Source PDF not found ({pdf_path.name}). Please download the base PDF in Supernote Partner first."
            )
        log(
            f"Base PDF '{pdf_path.name}' is not downloaded locally yet; "
            f"building annotated PDF from {mark_path.name} ({len(overlays)} annotated page(s))."
        )
        from PIL import Image
        out_doc = fitz.open()
        try:
            selected_page_numbers = sorted(overlays.keys())
            for page_num in selected_page_numbers:
                png_bytes = overlays[page_num]
                with Image.open(io.BytesIO(png_bytes)) as rgba_img:
                    white_bg = Image.new("RGB", rgba_img.size, (255, 255, 255))
                    white_bg.paste(rgba_img, mask=rgba_img.split()[3])
                    if effective_color_mode == "bw":
                        white_bg = white_bg.convert("L")
                    page_buf = io.BytesIO()
                    white_bg.save(page_buf, format="PNG")
                    w, h = white_bg.size
                out_page = out_doc.new_page(width=float(w) * 72.0 / 200.0, height=float(h) * 72.0 / 200.0)
                out_page.insert_image(out_page.rect, stream=page_buf.getvalue())
            out_doc.save(destination_pdf_file, garbage=3, deflate=True)
        finally:
            out_doc.close()
        return selected_page_numbers

    log(
        f"Processing annotated PDF: {pdf_path} "
        f"(mark={mark_path.name if mark_path else 'none'}, "
        f"pages_mode={effective_pages_mode}, color_mode={effective_color_mode})"
    )

    src_doc = fitz.open(pdf_path)
    try:
        total_pdf_pages = len(src_doc)
        if total_pdf_pages == 0:
            raise RuntimeError(f"Annotated PDF has 0 pages: {pdf_path}")

        annotated_page_numbers: list[int] = []
        for page_num in range(1, total_pdf_pages + 1):
            has_mark = page_num in overlays
            has_pdf_annot = src_doc[page_num - 1].first_annot is not None
            if has_mark or has_pdf_annot:
                annotated_page_numbers.append(page_num)

        if effective_pages_mode == "annotated_only" and annotated_page_numbers:
            selected_page_numbers = annotated_page_numbers
        else:
            selected_page_numbers = list(range(1, total_pdf_pages + 1))

        out_doc = fitz.open()
        try:
            render_scale = 200.0 / 72.0
            for page_num in selected_page_numbers:
                if effective_color_mode == "color":
                    out_doc.insert_pdf(src_doc, from_page=page_num - 1, to_page=page_num - 1)
                    out_page = out_doc[-1]
                    if page_num in overlays:
                        out_page.insert_image(
                            out_page.rect,
                            stream=overlays[page_num],
                            overlay=True,
                        )
                else:
                    temp_doc = fitz.open()
                    try:
                        temp_doc.insert_pdf(src_doc, from_page=page_num - 1, to_page=page_num - 1)
                        temp_page = temp_doc[0]
                        if page_num in overlays:
                            temp_page.insert_image(
                                temp_page.rect,
                                stream=overlays[page_num],
                                overlay=True,
                            )
                        gray_pix = temp_page.get_pixmap(
                            matrix=fitz.Matrix(render_scale, render_scale),
                            colorspace=fitz.csGRAY,
                            alpha=False,
                        )
                        out_page = out_doc.new_page(
                            width=temp_page.rect.width,
                            height=temp_page.rect.height,
                        )
                        out_page.insert_image(
                            out_page.rect,
                            stream=gray_pix.tobytes("png"),
                        )
                    finally:
                        temp_doc.close()

            out_doc.save(destination_pdf_file)
        finally:
            out_doc.close()
    finally:
        src_doc.close()

    log(
        f"Annotated PDF created: {destination_pdf_file} "
        f"(pages {selected_page_numbers} of {total_pdf_pages})"
    )
    return selected_page_numbers


def convert_note_to_pdf(note_file: Path, pdf_file: Path) -> None:
    if is_annotated_pdf_source(note_file):
        convert_annotated_pdf_to_pdf(note_file, pdf_file)
        return

    pdf_file.parent.mkdir(parents=True, exist_ok=True)

    if not SUPERNOTE_TOOL_PATH.exists():
        raise FileNotFoundError(f"supernote-tool not found: {SUPERNOTE_TOOL_PATH}")

    log(f"Converting note to PDF: {note_file}")

    subprocess.run(
        [
            str(SUPERNOTE_TOOL_PATH),
            "convert",
            "-t",
            "pdf",
            "-a",
            str(note_file),
            str(pdf_file),
        ],
        check=True,
    )

    log(f"PDF created: {pdf_file}")


# ------------------------------------------------------------
# PAGE OCR CACHE CORE
# ------------------------------------------------------------

def note_page_cache_id(note_file: Path) -> str:
    """
    Return a stable, filesystem-safe cache id for a note path.

    The visible stem keeps cache folders recognizable, while the hash prevents
    collisions between same-named notes in different source folders.
    """
    normalized_path = str(note_file.expanduser().resolve())
    path_hash = hashlib.sha256(normalized_path.encode("utf-8")).hexdigest()[:12]
    return f"{slugify(note_file.stem)}-{path_hash}"


def page_cache_path(note_file: Path) -> Path:
    return PAGE_CACHE_DIR / note_page_cache_id(note_file) / "cache.json"


def ocr_settings_fingerprint(provider: str | None = None) -> str:
    """
    Fingerprint OCR settings that can materially change cached page text.
    """
    selected_provider = (provider or OCR_PROVIDER).strip().lower() or "mistral"
    fingerprint_data: dict[str, object] = {
        "schema_version": PAGE_CACHE_SCHEMA_VERSION,
        "code_version": PAGE_CACHE_CODE_VERSION,
        "provider": selected_provider,
    }

    if selected_provider == "mistral":
        fingerprint_data["mistral"] = {
            "model": "mistral-ocr-latest",
            "hash_task_conversion": should_run_hash_task_conversion(),
        }
    elif selected_provider in CLOUD_VLM_OCR_PROVIDERS:
        fingerprint_data["cloud_vlm"] = {
            "ocr_provider": selected_provider,
            "ocr_model": resolve_cloud_ocr_model(selected_provider),
            "ocr_reasoning_effort": resolve_ocr_reasoning_effort(),
            "visual_extraction": CLOUD_VISUAL_EXTRACTION_VERSION,
            "skip_blank_pages": CLOUD_SKIP_BLANK_PAGES_LOCALLY,
            "custom_ocr_instruction": compose_custom_ocr_instruction(),
            "prompt": build_cloud_vlm_ocr_prompt(),
            "rendering": {
                "dpi": PAGE_HASH_DPI,
                "alpha": PAGE_HASH_ALPHA,
            },
        }
    elif selected_provider == "local_ollama":
        fingerprint_data["local_ollama"] = {
            "model": LOCAL_OLLAMA_MODEL,
            "fallback_model": LOCAL_OLLAMA_FALLBACK_MODEL,
            "num_ctx": LOCAL_OLLAMA_NUM_CTX,
            "pipeline_version": LOCAL_OLLAMA_PIPELINE_VERSION,
            "skip_blank_pages": LOCAL_OLLAMA_SKIP_BLANK_PAGES,
            "qwen3_vl_chat_nothink": is_modern_ollama_vlm_model(LOCAL_OLLAMA_MODEL),
            "prompt": resolve_local_ollama_prompt(LOCAL_OLLAMA_MODEL),
            "rendering": {
                "dpi": 200,
                "alpha": False,
            },
        }
    elif selected_provider == "hybrid_marker_olmocr":
        fingerprint_data["hybrid_marker_olmocr"] = {
            "model": LOCAL_OLLAMA_MODEL,
            "fallback_model": LOCAL_OLLAMA_FALLBACK_MODEL,
            "num_ctx": LOCAL_OLLAMA_NUM_CTX,
            "pipeline_version": LOCAL_OLLAMA_PIPELINE_VERSION,
            "skip_blank_pages": LOCAL_OLLAMA_SKIP_BLANK_PAGES,
            "qwen3_vl_chat_nothink": is_modern_ollama_vlm_model(LOCAL_OLLAMA_MODEL),
            "prompt": resolve_local_ollama_prompt(LOCAL_OLLAMA_MODEL),
            "marker_command": HYBRID_MARKER_COMMAND,
            "marker_low_memory_profile": {
                "disable_multiprocessing": HYBRID_MARKER_DISABLE_MULTIPROCESSING,
                "layout_batch_size": HYBRID_MARKER_LAYOUT_BATCH_SIZE,
                "detection_batch_size": HYBRID_MARKER_DETECTION_BATCH_SIZE,
                "recognition_batch_size": HYBRID_MARKER_RECOGNITION_BATCH_SIZE,
                "table_rec_batch_size": HYBRID_MARKER_TABLE_REC_BATCH_SIZE,
                "lowres_image_dpi": HYBRID_MARKER_LOWRES_IMAGE_DPI,
                "highres_image_dpi": HYBRID_MARKER_HIGHRES_IMAGE_DPI,
                "disable_tqdm": HYBRID_MARKER_DISABLE_TQDM,
            },
            "table_conversion": "forgiving-html-v1",
            "visual_placement": "marker-order-v2",
            "qwen_visual_fallback": should_run_qwen_visual_fallback(),
            "rendering": {
                "dpi": 200,
                "alpha": False,
            },
        }
    else:
        fingerprint_data["unsupported_provider"] = selected_provider

    serialized = json.dumps(fingerprint_data, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(serialized.encode("utf-8")).hexdigest()


def _cached_page_is_reusable(page: dict) -> bool:
    return bool(page.get("page_hash")) and isinstance(page.get("markdown"), str)


def reconcile_page_cache(
    current_page_hashes: list[str],
    cached_pages: list[dict],
    fingerprint: str,
    cached_fingerprint: str | None = None,
) -> dict:
    """
    Match current rendered page hashes against cached OCR pages.

    Same-position matches are preferred, then remaining pages are matched by
    hash so inserted/deleted pages can still reuse shifted cached OCR.
    """
    if cached_fingerprint is not None and cached_fingerprint != fingerprint:
        ordered_pages = [
            {
                "page_number": page_number,
                "page_hash": page_hash,
                "markdown": None,
                "reused": False,
            }
            for page_number, page_hash in enumerate(current_page_hashes, start=1)
        ]
        return {
            "ordered_pages": ordered_pages,
            "changed_pages": [page["page_number"] for page in ordered_pages],
            "reused_pages_count": 0,
            "pages_to_ocr_count": len(ordered_pages),
            "deleted_pages_count": max(0, len(cached_pages) - len(current_page_hashes)),
        }

    ordered_pages: list[dict] = []
    used_cached_indexes: set[int] = set()

    for current_index, page_hash in enumerate(current_page_hashes):
        cached_page = cached_pages[current_index] if current_index < len(cached_pages) else None
        if (
            isinstance(cached_page, dict)
            and _cached_page_is_reusable(cached_page)
            and cached_page.get("page_hash") == page_hash
        ):
            used_cached_indexes.add(current_index)
            ordered_pages.append(
                {
                    "page_number": current_index + 1,
                    "page_hash": page_hash,
                    "markdown": cached_page["markdown"],
                    "reused": True,
                }
            )
        else:
            ordered_pages.append(
                {
                    "page_number": current_index + 1,
                    "page_hash": page_hash,
                    "markdown": None,
                    "reused": False,
                }
            )

    cached_pages_by_hash: dict[str, list[tuple[int, dict]]] = {}
    for cached_index, cached_page in enumerate(cached_pages):
        if cached_index in used_cached_indexes:
            continue
        if not isinstance(cached_page, dict) or not _cached_page_is_reusable(cached_page):
            continue
        cached_pages_by_hash.setdefault(str(cached_page["page_hash"]), []).append(
            (cached_index, cached_page)
        )

    for ordered_page in ordered_pages:
        if ordered_page["reused"]:
            continue
        candidates = cached_pages_by_hash.get(ordered_page["page_hash"], [])
        while candidates and candidates[0][0] in used_cached_indexes:
            candidates.pop(0)
        if not candidates:
            continue
        cached_index, cached_page = candidates.pop(0)
        used_cached_indexes.add(cached_index)
        ordered_page["markdown"] = cached_page["markdown"]
        ordered_page["reused"] = True

    changed_pages = [
        page["page_number"]
        for page in ordered_pages
        if not page["reused"]
    ]
    return {
        "ordered_pages": ordered_pages,
        "changed_pages": changed_pages,
        "reused_pages_count": len(ordered_pages) - len(changed_pages),
        "pages_to_ocr_count": len(changed_pages),
        "deleted_pages_count": max(0, len(cached_pages) - len(current_page_hashes)),
    }


def load_page_cache(note_file: Path) -> dict | None:
    cache_file = page_cache_path(note_file)
    if not cache_file.exists():
        return None

    try:
        loaded_cache = json.loads(cache_file.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None

    return loaded_cache if isinstance(loaded_cache, dict) else None


def save_page_cache(note_file: Path, cache: dict) -> None:
    cache_file = page_cache_path(note_file)
    cache_file.parent.mkdir(parents=True, exist_ok=True)
    cache_file.write_text(json.dumps(cache, indent=2), encoding="utf-8")


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


_SN_LAYER_KEYS = ("MAINLAYER", "LAYER1", "LAYER2", "LAYER3", "BGLAYER")


def _read_sn_raw_block(fobj, address: int, file_size: int) -> bytes:
    if address <= 0 or address + 4 > file_size:
        return b""
    fobj.seek(address, os.SEEK_SET)
    length_bytes = fobj.read(4)
    if len(length_bytes) != 4:
        return b""
    block_length = int.from_bytes(length_bytes, "little")
    if block_length < 0 or address + 4 + block_length > file_size:
        return b""
    return fobj.read(block_length)


def _extract_sn_metadata_params(raw_bytes: bytes) -> dict[str, str | list[str]]:
    if not raw_bytes:
        return {}
    text = raw_bytes.decode("utf-8", errors="replace")
    params: dict[str, str | list[str]] = {}
    cursor = 0
    length = len(text)
    while cursor < length:
        start = text.find("<", cursor)
        if start < 0:
            break
        newline_pos = text.find("\n", start + 1)
        cr_pos = text.find("\r", start + 1)
        end = text.find(">", start + 1)
        if end < 0:
            break
        if (newline_pos >= 0 and newline_pos < end) or (cr_pos >= 0 and cr_pos < end):
            cursor = start + 1
            continue
        inner = text[start + 1 : end]
        colon = inner.find(":")
        if colon <= 0:
            cursor = start + 1
            continue
        key = inner[:colon]
        if "<" in key or ">" in key:
            cursor = start + 1
            continue
        value = inner[colon + 1 :]
        existing = params.get(key)
        if existing is None:
            params[key] = value
        elif isinstance(existing, list):
            existing.append(value)
        else:
            params[key] = [existing, value]
        cursor = end + 1
    return params


def _parse_sn_metadata_block(fobj, address: int, file_size: int) -> dict[str, str | list[str]]:
    return _extract_sn_metadata_params(_read_sn_raw_block(fobj, address, file_size))


def _first_sn_param(params: dict[str, str | list[str]], key: str) -> str:
    value = params.get(key)
    if value is None:
        return ""
    if isinstance(value, list):
        return value[0] if value else ""
    return value


def _parse_sn_int(value: str | list[str] | None) -> int:
    if value is None:
        return 0
    raw = value[0] if isinstance(value, list) else value
    try:
        return int(str(raw).strip())
    except (TypeError, ValueError):
        return 0


def compute_note_page_fingerprints(note_file: Path | None) -> list[str]:
    """
    Compute content-based SHA-256 fingerprints for each page of a `.note` file.

    Only canonical page attributes (`PAGESTYLE`, `ORIENTATION`, `LAYERINFO`) and
    raw layer/data block contents (`MAINLAYER`, `LAYER1..3`, `BGLAYER` or `DATA`)
    are hashed—never file offsets—so repacking a `.note` without changing page
    content produces identical fingerprints.
    """
    if note_file is None or note_file.suffix.lower() != ".note" or not note_file.is_file():
        return []

    try:
        file_size = note_file.stat().st_size
        if file_size < 8:
            return []

        with note_file.open("rb") as fobj:
            fobj.seek(file_size - 4, os.SEEK_SET)
            footer_addr_bytes = fobj.read(4)
            if len(footer_addr_bytes) != 4:
                return []
            footer_address = int.from_bytes(footer_addr_bytes, "little")
            footer = _parse_sn_metadata_block(fobj, footer_address, file_size)
            if not footer:
                return []

            numbered_page_keys: list[tuple[int, str]] = []
            for key in footer.keys():
                if key.startswith("PAGE") and len(key) > 4 and key[4:].isdigit():
                    numbered_page_keys.append((int(key[4:]), key))

            page_addresses: list[int] = []
            if numbered_page_keys:
                for _, key in sorted(numbered_page_keys, key=lambda item: item[0]):
                    addr = _parse_sn_int(footer.get(key))
                    if addr > 0:
                        page_addresses.append(addr)
            elif "PAGE" in footer:
                raw_pages = footer["PAGE"]
                items = raw_pages if isinstance(raw_pages, list) else [raw_pages]
                for item in items:
                    addr = _parse_sn_int(item)
                    if addr > 0:
                        page_addresses.append(addr)

            if not page_addresses:
                return []

            fingerprints: list[str] = []
            for page_address in page_addresses:
                page_meta = _parse_sn_metadata_block(fobj, page_address, file_size)
                if not page_meta:
                    return []

                style = _first_sn_param(page_meta, "PAGESTYLE")
                orientation = _first_sn_param(page_meta, "ORIENTATION")
                layer_info = _first_sn_param(page_meta, "LAYERINFO")

                hasher = hashlib.sha256()
                hasher.update(f"{NOTE_PAGE_FINGERPRINT_VERSION}\n".encode("utf-8"))
                hasher.update(
                    f"PAGESTYLE={style}\nORIENTATION={orientation}\nLAYERINFO={layer_info}\n".encode("utf-8")
                )

                has_layers = any(layer_key in page_meta for layer_key in _SN_LAYER_KEYS)
                if has_layers:
                    for layer_key in _SN_LAYER_KEYS:
                        layer_addr = _parse_sn_int(page_meta.get(layer_key))
                        if layer_addr > 0:
                            layer_meta = _parse_sn_metadata_block(fobj, layer_addr, file_size)
                            protocol = _first_sn_param(layer_meta, "LAYERPROTOCOL")
                            bitmap_addr = _parse_sn_int(layer_meta.get("LAYERBITMAP"))
                            bitmap_bytes = (
                                _read_sn_raw_block(fobj, bitmap_addr, file_size)
                                if bitmap_addr > 0
                                else b""
                            )
                            hasher.update(
                                f"LAYER:{layer_key}:{protocol}:{len(bitmap_bytes)}\n".encode("utf-8")
                            )
                            hasher.update(bitmap_bytes)
                            hasher.update(b"\n")
                        else:
                            hasher.update(f"LAYER:{layer_key}:EMPTY\n".encode("utf-8"))
                else:
                    data_addr = _parse_sn_int(page_meta.get("DATA"))
                    data_bytes = (
                        _read_sn_raw_block(fobj, data_addr, file_size)
                        if data_addr > 0
                        else b""
                    )
                    hasher.update(f"DATA:{len(data_bytes)}\n".encode("utf-8"))
                    hasher.update(data_bytes)
                    hasher.update(b"\n")

                fingerprints.append(hasher.hexdigest())

            return fingerprints
    except Exception:
        return []


def hash_pixmap_for_cache(pixmap) -> str:
    """
    Hash stable visual pixmap data for page-level OCR cache matching.
    """
    colorspace = getattr(pixmap, "colorspace", None)
    colorspace_name = getattr(colorspace, "name", "") if colorspace is not None else ""
    hash_parts = [
        PAGE_HASH_VERSION,
        f"width={getattr(pixmap, 'width', '')}",
        f"height={getattr(pixmap, 'height', '')}",
        f"n={getattr(pixmap, 'n', '')}",
        f"alpha={getattr(pixmap, 'alpha', '')}",
        f"stride={getattr(pixmap, 'stride', '')}",
        f"colorspace={colorspace_name}",
    ]

    hasher = hashlib.sha256()
    hasher.update("\n".join(hash_parts).encode("utf-8"))
    hasher.update(b"\n")
    hasher.update(bytes(pixmap.samples))
    return hasher.hexdigest()


def render_pdf_page_hashes(pdf_file: Path) -> list[str]:
    """
    Render a PDF at fixed settings and return stable visual hashes per page.
    """
    try:
        import fitz  # PyMuPDF
    except ImportError as exc:
        raise RuntimeError(
            "Page cache hashing requires PyMuPDF. Install it in the active Supsidian Python environment."
        ) from exc

    render_scale = PAGE_HASH_DPI / 72

    try:
        document = fitz.open(pdf_file)
    except Exception as exc:
        raise RuntimeError(f"Could not open PDF for page cache hashing: {pdf_file}: {exc}") from exc

    try:
        page_hashes = []
        for page_number, page in enumerate(document, start=1):
            try:
                pixmap = page.get_pixmap(
                    matrix=fitz.Matrix(render_scale, render_scale),
                    alpha=PAGE_HASH_ALPHA,
                )
            except Exception as exc:
                raise RuntimeError(
                    f"Could not render page {page_number} for page cache hashing: {pdf_file}: {exc}"
                ) from exc
            page_hashes.append(hash_pixmap_for_cache(pixmap))
    finally:
        document.close()

    return page_hashes


# ------------------------------------------------------------
# SYNC EDIT MODE — MANUAL IMAGE & IGNORE REGIONS
# ------------------------------------------------------------

def edit_regions_path(note_file: Path) -> Path:
    return PAGE_CACHE_DIR / note_page_cache_id(note_file) / "edit_regions.json"


def load_edit_regions(note_file: Path) -> dict | None:
    path = edit_regions_path(note_file)
    if not path.exists():
        return None
    try:
        loaded = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    return loaded if isinstance(loaded, dict) else None


def save_edit_regions(note_file: Path, data: dict) -> None:
    path = edit_regions_path(note_file)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2), encoding="utf-8")


def normalize_edit_regions_list(raw_regions: object) -> list[dict]:
    if not isinstance(raw_regions, list):
        return []
    normalized: list[dict] = []
    for index, entry in enumerate(raw_regions, start=1):
        if not isinstance(entry, dict):
            continue
        kind = str(entry.get("kind", "")).strip().lower()
        if kind not in {"image", "ignore"}:
            continue
        box = normalize_visual_box_2d(entry.get("box_2d"))
        if box is None:
            continue
        region_id = str(entry.get("id", "")).strip() or f"{kind}-{index}"
        caption = str(entry.get("caption", "")).strip()
        item: dict[str, object] = {
            "id": region_id,
            "kind": kind,
            "box_2d": [int(round(v)) for v in box],
        }
        if caption:
            item["caption"] = caption
        normalized.append(item)
    return normalized


def resolve_valid_edit_regions_by_page(
    note_file: Path | None,
    current_page_hashes: list[str],
) -> dict[int, list[dict]]:
    """
    Return manual Sync Edit Mode regions `{page_number: [region_dict, ...]}` for
    each page whose stored `page_hash` still matches `current_page_hashes`.
    If a page with saved regions was modified on the Supernote, its old regions
    are automatically ignored.
    """
    if note_file is None:
        return {}
    data = load_edit_regions(note_file)
    if not data:
        return {}
    raw_pages = data.get("pages")
    if not isinstance(raw_pages, list):
        return {}

    valid_by_page: dict[int, list[dict]] = {}
    for page_entry in raw_pages:
        if not isinstance(page_entry, dict):
            continue
        try:
            page_number = int(page_entry.get("page_number", 0))
        except (TypeError, ValueError):
            continue
        if page_number < 1 or page_number > len(current_page_hashes):
            continue
        stored_hash = page_entry.get("page_hash")
        current_hash = current_page_hashes[page_number - 1]
        if isinstance(stored_hash, str) and stored_hash and stored_hash != current_hash:
            log(
                f"Sync Edit Mode: page {page_number} changed since regions were saved; "
                "resetting manual regions for this page."
            )
            continue
        regions = normalize_edit_regions_list(page_entry.get("regions"))
        if regions:
            valid_by_page[page_number] = regions
    return valid_by_page


def effective_page_hashes_with_edit_regions(
    base_page_hashes: list[str],
    note_file: Path | None,
) -> tuple[list[str], dict[int, list[dict]]]:
    """
    Combine each page's visual hash with its active Sync Edit Mode regions so
    saving or updating regions in Sync Edit Mode invalidates only that page's cache.
    """
    regions_by_page = resolve_valid_edit_regions_by_page(note_file, base_page_hashes)
    if not regions_by_page:
        return list(base_page_hashes), {}

    effective_hashes: list[str] = []
    for page_number, base_hash in enumerate(base_page_hashes, start=1):
        regions = regions_by_page.get(page_number)
        if not regions:
            effective_hashes.append(base_hash)
        else:
            canonical = json.dumps(
                [
                    {
                        "kind": r["kind"],
                        "box_2d": r["box_2d"],
                        "caption": r.get("caption", ""),
                    }
                    for r in regions
                ],
                sort_keys=True,
                separators=(",", ":"),
            )
            combined = hashlib.sha256(f"{base_hash}|edit_regions:{canonical}".encode("utf-8")).hexdigest()
            effective_hashes.append(combined)
    return effective_hashes, regions_by_page


def mask_page_image_bytes_for_ocr(
    page_image_bytes: bytes,
    regions: list[dict],
) -> bytes:
    """
    White out all manual `image` and `ignore` rectangles on `page_image_bytes`
    so the OCR model only sees and transcribes the remaining unselected area.
    """
    if not regions:
        return page_image_bytes
    try:
        from PIL import Image, ImageDraw
    except ImportError:
        return page_image_bytes

    with Image.open(io.BytesIO(page_image_bytes)) as raw_image:
        masked = raw_image.convert("RGB")
        width, height = masked.size
        if width <= 0 or height <= 0:
            return page_image_bytes
        draw = ImageDraw.Draw(masked)
        for region in regions:
            box = normalize_visual_box_2d(region.get("box_2d"))
            if box is None:
                continue
            ymin, xmin, ymax, xmax = box
            left = max(0, int(math.floor((xmin / 1000.0) * width)))
            top = max(0, int(math.floor((ymin / 1000.0) * height)))
            right = min(width, int(math.ceil((xmax / 1000.0) * width)))
            bottom = min(height, int(math.ceil((ymax / 1000.0) * height)))
            if right > left and bottom > top:
                draw.rectangle([left, top, right, bottom], fill=(255, 255, 255))
        buf = io.BytesIO()
        masked.save(buf, format="PNG")
        return buf.getvalue()


def extract_manual_image_regions_for_page(
    page_image_bytes: bytes,
    regions: list[dict],
    page_number: int,
    extracted_visual_dir: Path,
    obsidian_image_folder: str,
) -> tuple[list[str], list[str]]:
    """
    Crop all manual `image` regions from `page_image_bytes` (in top-to-bottom order),
    save them to `extracted_visual_dir`, and return `(markdown_embeds, saved_filenames)`.
    """
    image_regions = [r for r in regions if r.get("kind") == "image"]
    if not image_regions:
        return [], []

    try:
        from PIL import Image
    except ImportError:
        return [], []

    image_regions.sort(
        key=lambda r: (
            r["box_2d"][0] if isinstance(r.get("box_2d"), list) and len(r["box_2d"]) == 4 else 0,
            r["box_2d"][1] if isinstance(r.get("box_2d"), list) and len(r["box_2d"]) == 4 else 0,
        )
    )

    extracted_visual_dir.mkdir(parents=True, exist_ok=True)
    embeds: list[str] = []
    saved_filenames: list[str] = []
    visual_index = 0

    with Image.open(io.BytesIO(page_image_bytes)) as raw_image:
        page_image = raw_image.convert("RGB")
        for region in image_regions:
            candidate_index = visual_index + 1
            filename = f"page-{page_number:03d}-manual-{candidate_index:03d}.jpeg"
            destination_path = extracted_visual_dir / filename
            saved = crop_and_save_visual_box(
                page_image,
                region.get("box_2d"),
                destination_path,
                padding_ratio=0.01,
                trim_margin_px=4,
            )
            if not saved:
                continue
            visual_index = candidate_index
            saved_filenames.append(filename)
            if obsidian_image_folder:
                embed_line = f"![[{obsidian_image_folder}/extracted_visuals/{filename}]]"
            else:
                embed_line = f"![[{filename}]]"
            caption = str(region.get("caption", "")).strip()
            if caption:
                embed_line = f"{embed_line}\n*{caption}*"
            embeds.append(embed_line)

    return embeds, saved_filenames


def insert_manual_images_by_vertical_position(
    page_markdown: str,
    image_regions: list[dict],
    embeds: list[str],
) -> str:
    """
    Insert manually selected Sync Edit Mode image embeds into `page_markdown` at
    their approximate vertical reading position (based on each region's center Y
    in 0..1000) instead of always appending them at the bottom of the page.
    """
    if not embeds:
        return page_markdown

    clean_md = page_markdown.strip()
    if not clean_md:
        return "\n\n".join(embeds)

    sorted_regions = sorted(
        [r for r in image_regions if r.get("kind") == "image"],
        key=lambda r: (
            r["box_2d"][0] if isinstance(r.get("box_2d"), list) and len(r["box_2d"]) == 4 else 0,
            r["box_2d"][1] if isinstance(r.get("box_2d"), list) and len(r["box_2d"]) == 4 else 0,
        ),
    )
    if len(sorted_regions) != len(embeds):
        return append_extracted_visuals(clean_md, embeds)

    paragraphs = [p.strip() for p in re.split(r"\n{2,}", clean_md) if p.strip()]
    if not paragraphs:
        return "\n\n".join(embeds)

    # Map each image's vertical center (0.0 .. 1.0) to a slot index in 0..len(paragraphs)
    buckets: dict[int, list[str]] = {}
    for region, embed in zip(sorted_regions, embeds):
        box = region.get("box_2d") or [1000, 0, 1000, 1000]
        center_ratio = ((float(box[0]) + float(box[2])) / 2.0) / 1000.0
        if center_ratio <= 0.14:
            slot = 0
        elif center_ratio >= 0.84:
            slot = len(paragraphs)
        else:
            slot = max(0, min(len(paragraphs), int(round(center_ratio * len(paragraphs)))))
        buckets.setdefault(slot, []).append(embed)

    assembled: list[str] = []
    for idx in range(len(paragraphs) + 1):
        if idx in buckets:
            assembled.extend(buckets[idx])
        if idx < len(paragraphs):
            assembled.append(paragraphs[idx])

    return "\n\n".join(assembled).strip()


def prepare_edit_preview_payload(
    note_file_filter: str,
    folder_name: str | None = None,
) -> dict:
    """
    Convert the target `.note` / annotated `.pdf` into a temporary PDF, render each
    page to PNG at `PAGE_HASH_DPI`, compute `page_hash`, and return a JSON payload
    for the macOS Sync Edit Mode window including any still-valid saved regions.
    """
    notebooks = select_notebooks(folder_name)
    target_note: Path | None = None
    target_notebook: dict | None = None

    for notebook in notebooks:
        use_notebook(notebook)
        if not SOURCE_DIR.exists():
            continue
        matches = select_note_files_in_source(SOURCE_DIR, note_file_filter)
        if matches:
            target_note = matches[0]
            target_notebook = notebook
            break

    if target_note is None:
        candidate = Path(note_file_filter).expanduser()
        if candidate.exists():
            target_note = candidate.resolve()

    if target_note is None:
        raise RuntimeError(f"Note file not found for Sync Edit Mode: {note_file_filter}")

    try:
        import fitz  # PyMuPDF
    except ImportError as exc:
        raise RuntimeError("Sync Edit Mode requires PyMuPDF.") from exc

    cache_dir = PAGE_CACHE_DIR / note_page_cache_id(target_note)
    preview_dir = cache_dir / "edit_preview"
    preview_dir.mkdir(parents=True, exist_ok=True)
    preview_pdf = preview_dir / "preview.pdf"

    convert_note_to_pdf(target_note, preview_pdf)
    base_hashes = render_pdf_page_hashes(preview_pdf)
    valid_regions = resolve_valid_edit_regions_by_page(target_note, base_hashes)

    render_scale = PAGE_HASH_DPI / 72.0
    pages_payload: list[dict] = []
    doc = fitz.open(preview_pdf)
    try:
        for page_number, page in enumerate(doc, start=1):
            pixmap = page.get_pixmap(
                matrix=fitz.Matrix(render_scale, render_scale),
                alpha=PAGE_HASH_ALPHA,
            )
            image_path = preview_dir / f"page-{page_number:03d}.png"
            pixmap.save(image_path)
            pages_payload.append(
                {
                    "page_number": page_number,
                    "page_hash": base_hashes[page_number - 1],
                    "image_path": str(image_path),
                    "width": pixmap.width,
                    "height": pixmap.height,
                    "regions": valid_regions.get(page_number, []),
                }
            )
    finally:
        doc.close()

    edit_data = load_edit_regions(target_note) or {}
    saved_custom_name = sanitize_note_filename_stem(str(edit_data.get("custom_note_name", "")))

    raw_vault_cfg = str(config.get("vault_dir", "")).strip()
    has_default_vault = bool(raw_vault_cfg and not is_placeholder_path(raw_vault_cfg))

    if target_notebook is not None:
        effective_vault = resolve_vault_root_for_dir(OBSIDIAN_NOTE_DIR, VAULT_DIR)
        exposed_vault_dir = str(effective_vault)
        try:
            rel_default = OBSIDIAN_NOTE_DIR.expanduser().resolve().relative_to(effective_vault).as_posix()
            default_obsidian_folder = "." if rel_default == "." else rel_default
        except ValueError:
            default_obsidian_folder = str(target_notebook.get("obsidian_note_folder", "")).strip()
    else:
        effective_vault = VAULT_DIR if has_default_vault else Path.home()
        exposed_vault_dir = str(VAULT_DIR) if has_default_vault else ""
        default_obsidian_folder = ""

    raw_saved_folder = str(edit_data.get("custom_obsidian_folder", "")).strip()
    saved_custom_folder = (
        _resolve_custom_folder_within_vault(raw_saved_folder, effective_vault) or ""
        if raw_saved_folder
        else ""
    )

    default_name = default_safe_name(target_note) if target_notebook else target_note.stem

    return {
        "note_path": str(target_note.expanduser().resolve()),
        "note_name": safe_name(target_note) if target_notebook else (saved_custom_name or target_note.stem),
        "default_note_name": default_name,
        "custom_note_name": saved_custom_name,
        "default_obsidian_folder": default_obsidian_folder,
        "custom_obsidian_folder": saved_custom_folder,
        "vault_dir": exposed_vault_dir,
        "folder_name": str(target_notebook.get("name", "")) if target_notebook else (folder_name or ""),
        "edit_regions_path": str(edit_regions_path(target_note)),
        "pages": pages_payload,
    }


# ------------------------------------------------------------
# MISTRAL OCR
# ------------------------------------------------------------

LOCAL_OLLAMA_PROMPT = """You are doing OCR on handwritten school notes.
Preserve the handwriting as exactly as possible.
Do not correct spelling, grammar, wording, or mathematical notation.
Keep line breaks where they help readability.

Tables:
If there is a table, convert it to a Markdown table.
Do not use HTML tables.
Do not use <table>, <tr>, <td>, or <th>.
If a table cell is empty, leave the Markdown cell empty.
If the table structure is unclear, write [unclear table] and then transcribe visible text line by line.

Math:
Only write mathematical notation when it is completely clear.
Use plain text math where possible, for example x^2, sqrt(3), 7/3.
Do not use LaTeX unless the handwriting clearly contains LaTeX.
If a formula, symbol, exponent, fraction, root, or variable is uncertain, write [unclear formula].
Do not guess.

Drawings:
If there is a drawing, write [drawing visible] and a short neutral label if obvious.
Do not invent details.

If the page is blank or contains only empty template lines/grids with no handwritten text, return an empty response.
Do not invent missing content.
Do not summarize.
Return only the transcription."""

def mistral_ocr_pdf(pdf_file: Path, image_dir: Path, obsidian_image_folder: str) -> str:
    api_key = os.environ.get("MISTRAL_API_KEY")

    if not api_key:
        raise RuntimeError(
            f"MISTRAL_API_KEY not found. Check your env file: {ENV_FILE}"
        )

    image_dir.mkdir(parents=True, exist_ok=True)

    log(f"Starting Mistral OCR: {pdf_file}")

    encoded_pdf = base64.b64encode(pdf_file.read_bytes()).decode("utf-8")

    payload = {
        "model": "mistral-ocr-latest",
        "document": {
            "type": "document_url",
            "document_url": f"data:application/pdf;base64,{encoded_pdf}",
        },
        "include_image_base64": True,
    }

    response = requests.post(
        "https://api.mistral.ai/v1/ocr",
        headers={
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json",
        },
        json=payload,
        timeout=120,
    )

    try:
        response.raise_for_status()
    except requests.HTTPError as exc:
        raise RuntimeError(
            f"Mistral OCR request failed: {response.status_code} {response.text}"
        ) from exc

    data = response.json()
    markdown_parts = []

    for page in data.get("pages", []):
        page_number = int(page.get("index", 0)) + 1
        page_markdown = page.get("markdown", "")

        for image in page.get("images", []) or []:
            image_id = image.get("id")
            image_base64 = image.get("image_base64")

            if not image_id or not image_base64:
                continue

            if "," in image_base64:
                image_base64 = image_base64.split(",", 1)[1]

            image_bytes = base64.b64decode(image_base64)
            image_filename = f"page-{page_number}-{image_id}.png"
            image_path = image_dir / image_filename
            image_path.write_bytes(image_bytes)

            page_markdown = page_markdown.replace(
                f"![{image_id}]({image_id})",
                f"![[{obsidian_image_folder}/{image_filename}]]",
            )
            page_markdown = page_markdown.replace(
                f"![{image_id}]({image_id}.png)",
                f"![[{obsidian_image_folder}/{image_filename}]]",
            )
            page_markdown = page_markdown.replace(
                f"![{image_id}]({image_id}.jpg)",
                f"![[{obsidian_image_folder}/{image_filename}]]",
            )
            page_markdown = page_markdown.replace(
                f"![{image_id}]({image_id}.jpeg)",
                f"![[{obsidian_image_folder}/{image_filename}]]",
            )

        if page_number == 1:
            markdown_parts.append(f"## Page {page_number}\n\n")
        else:
            markdown_parts.append(f"\n\n---\n\n## Page {page_number}\n\n")

        markdown_parts.append(page_markdown)

    log(f"Mistral OCR finished: {pdf_file}")

    return "".join(markdown_parts).strip() + "\n"


QWEN3_VL_OCR_PROMPT = """Transcribe the handwritten notes on this page into clean Markdown.
Rules:
- Keep the original language, spelling, wording, headings, bullet lists, and meaningful line breaks exactly as written.
- Convert tables to Markdown tables (never use HTML tables).
- Transcribe clear mathematical notation accurately without guessing.
- If the page is blank or contains only empty template lines/grids with no handwritten text, return an empty response. Never invent or fabricate content.
- Do not add any introduction, explanation, commentary, or summary.
- Return ONLY the transcribed Markdown text."""

QWEN3_VL_VISUAL_FALLBACK_PROMPT = """Inspect this handwritten note page for genuine hand-drawn sketches, diagrams, charts, or graphical tables.
Do NOT include normal body text, headings, bullet lists, or single underlines.
For each genuine drawing/diagram, return its tight bounding box `box_2d` as [ymin, xmin, ymax, xmax] in normalized integer coordinates from 0 to 1000 relative to page height and width, plus optional `anchor_before` and `anchor_after` (short exact text lines immediately above or below the drawing).
If there are no genuine drawings or diagrams on this page, return {"visuals": []}.
Return ONLY valid JSON:
{"visuals": [{"id": "VISUAL_1", "box_2d": [ymin, xmin, ymax, xmax], "anchor_before": "", "anchor_after": ""}]}"""

THINK_BLOCK_PATTERN = re.compile(r"<think\b[^>]*>.*?</think\s*>", re.IGNORECASE | re.DOTALL)
MODERN_OLLAMA_VLM_PREFIXES = ("qwen3.5", "qwen3-vl", "gemma4", "gemma-4")


def is_qwen3_vl_model(model_name: str | None = None) -> bool:
    candidate = (model_name if model_name is not None else LOCAL_OLLAMA_MODEL).strip().lower()
    return "qwen3-vl" in candidate


def is_modern_ollama_vlm_model(model_name: str | None = None) -> bool:
    """
    Return True for modern native-vision Ollama VLMs (e.g. qwen3.5:9b, qwen3-vl:8b-instruct,
    gemma4:12b) that should use /api/chat with `"think": False` and the clean Markdown prompt.
    """
    candidate = (model_name if model_name is not None else LOCAL_OLLAMA_MODEL).strip().lower()
    return any(token in candidate for token in MODERN_OLLAMA_VLM_PREFIXES)


def is_qwen3_vl_thinking_model(model_name: str | None = None) -> bool:
    candidate = (model_name if model_name is not None else LOCAL_OLLAMA_MODEL).strip().lower()
    return "qwen3-vl" in candidate and "-instruct" not in candidate


def should_run_qwen_visual_fallback(model_name: str | None = None) -> bool:
    return bool(HYBRID_QWEN_VISUAL_FALLBACK) and is_modern_ollama_vlm_model(model_name)


def resolve_local_ollama_prompt(model_name: str | None = None) -> str:
    base_prompt = (
        QWEN3_VL_OCR_PROMPT if is_modern_ollama_vlm_model(model_name) else LOCAL_OLLAMA_PROMPT
    )
    effective_custom_instruction = compose_custom_ocr_instruction()
    if effective_custom_instruction:
        return f"{base_prompt}\n\nAdditional user instructions:\n{effective_custom_instruction}"
    return base_prompt


def detect_ocr_repetition_loop(text: str, done_reason: str | None = None) -> str | None:
    """
    Detect likely VLM repetition loops or token-limit truncation so Supsidian can
    retry a problematic page with an optional fallback Ollama model (e.g. gemma4:12b).
    """
    if str(done_reason or "").strip().lower() == "length":
        return "hit token limit (done_reason=length)"

    cleaned = text.strip()
    if not cleaned:
        return None

    non_empty_lines = [line.strip() for line in cleaned.splitlines() if line.strip()]
    consecutive_repeats = 1
    for idx in range(1, len(non_empty_lines)):
        current = non_empty_lines[idx]
        if len(current) >= 4 and current == non_empty_lines[idx - 1]:
            consecutive_repeats += 1
            if consecutive_repeats >= 4:
                return "consecutive repeated line loop"
        else:
            consecutive_repeats = 1

    if len(non_empty_lines) >= 12:
        unique_ratio = len(set(non_empty_lines)) / len(non_empty_lines)
        if unique_ratio < 0.35:
            return "high line repetition ratio"

    if len(cleaned) >= 60:
        tail = cleaned[-500:]
        match = re.search(r"(.{10,80}?)\1{4,}", tail, flags=re.DOTALL)
        if match and match.group(1).strip():
            return "repeating tail loop"

    return None


def local_ollama_chat_url(url: str | None = None) -> str:
    target = (url or LOCAL_OLLAMA_URL).strip() or "http://localhost:11434/api/generate"
    parsed = urlsplit(target)
    if not parsed.scheme or not parsed.netloc:
        raise ValueError(f"Invalid local_ollama_url: {target}")
    path = parsed.path.rstrip("/")
    if path.endswith("/api/generate"):
        chat_path = path[: -len("/api/generate")] + "/api/chat"
    elif path.endswith("/api/chat"):
        chat_path = path
    else:
        chat_path = "/api/chat"
    return urlunsplit((parsed.scheme, parsed.netloc, chat_path, "", ""))


def strip_thinking_blocks(text: str) -> str:
    return THINK_BLOCK_PATTERN.sub("", text).strip()


def render_ollama_page_pixmap(
    page,
    dpi: int = 200,
    max_long_edge_px: int | None = None,
):
    """
    Render a PDF page for local Ollama vision models, capping the longest edge
    to keep vision token counts bounded on 16 GB Macs while preserving legibility.
    """
    import fitz  # PyMuPDF

    render_scale = dpi / 72.0
    cap = LOCAL_OLLAMA_MAX_IMAGE_EDGE_PX if max_long_edge_px is None else int(max_long_edge_px)
    rect = getattr(page, "rect", None)
    if cap > 0 and rect is not None:
        long_edge_pt = max(float(getattr(rect, "width", 0.0)), float(getattr(rect, "height", 0.0)))
        if long_edge_pt > 0 and long_edge_pt * render_scale > cap:
            render_scale = cap / long_edge_pt

    return page.get_pixmap(
        matrix=fitz.Matrix(render_scale, render_scale),
        alpha=False,
    )


def preprocess_local_ollama_page_image_bytes(
    page_image_bytes: bytes,
    trim_margin_px: int = 28,
    white_threshold: int = 244,
) -> tuple[bytes, tuple[int, int]]:
    """
    100% local in-memory image preprocessing using Pillow (zero external/OS calls):
    - Trims unused whitespace borders around handwritten strokes so the local VLM
      encodes only active content patches (cutting vision tokens by 30-60% on
      partially filled pages).
    - Cleans faint background/template noise and boosts handwriting contrast &
      sharpness for clearer recognition of fine strokes, umlauts, and math symbols.
    Returns `(processed_png_bytes, (width, height))`.
    """
    try:
        from PIL import Image, ImageEnhance, ImageOps
    except ImportError:
        return page_image_bytes, (0, 0)

    try:
        with Image.open(io.BytesIO(page_image_bytes)) as raw_image:
            rgb = raw_image.convert("RGB")
            orig_w, orig_h = rgb.size
            if orig_w <= 0 or orig_h <= 0:
                return page_image_bytes, (orig_w, orig_h)

            if not LOCAL_OLLAMA_PREPROCESS_IMAGE:
                return page_image_bytes, (orig_w, orig_h)

            gray = rgb.convert("L")
            non_white_mask = gray.point(lambda p: 255 if p < white_threshold else 0)
            bbox = non_white_mask.getbbox()
            if bbox is not None:
                c_left, c_top, c_right, c_bottom = bbox
                margin = max(8, int(trim_margin_px))
                crop_box = (
                    max(0, c_left - margin),
                    max(0, c_top - margin),
                    min(orig_w, c_right + margin),
                    min(orig_h, c_bottom + margin),
                )
                if (crop_box[2] - crop_box[0]) >= 32 and (crop_box[3] - crop_box[1]) >= 32:
                    gray = gray.crop(crop_box)

            # Pull faint gray template/paper noise (>= 238) to pure white BEFORE
            # autocontrast so light background noise is never stretched to black,
            # then boost contrast + sharpness on handwriting strokes.
            cleaned = gray.point(lambda p: 255 if p >= 238 else p)
            cleaned = ImageOps.autocontrast(cleaned, cutoff=0)
            cleaned = cleaned.point(lambda p: 255 if p >= 238 else p)
            cleaned = ImageEnhance.Contrast(cleaned).enhance(1.22)
            cleaned = ImageEnhance.Sharpness(cleaned).enhance(1.35)

            final_rgb = cleaned.convert("RGB")
            out = io.BytesIO()
            final_rgb.save(out, format="PNG", optimize=True)
            return out.getvalue(), final_rgb.size
    except Exception:
        return page_image_bytes, (0, 0)


def split_tall_page_image_into_strips(
    page_image_bytes: bytes,
    min_height_px: int | None = None,
    white_threshold: int = 240,
) -> list[bytes]:
    """
    100% local Pillow horizontal band-splitting for densely filled tall pages.
    If the cropped page height exceeds `min_height_px`, finds the cleanest horizontal
    whitespace gap near the middle (35%..65% of height) and splits into 2 strips
    so small local VLMs (e.g. Qwen3-VL 8B) never drop lines at the bottom of dense pages.
    """
    if not LOCAL_OLLAMA_SPLIT_TALL_PAGES:
        return [page_image_bytes]

    threshold_h = LOCAL_OLLAMA_SPLIT_HEIGHT_PX if min_height_px is None else int(min_height_px)
    if threshold_h <= 0:
        return [page_image_bytes]

    try:
        from PIL import Image
    except ImportError:
        return [page_image_bytes]

    try:
        with Image.open(io.BytesIO(page_image_bytes)) as raw_image:
            rgb = raw_image.convert("RGB")
            width, height = rgb.size
            if height <= threshold_h or width < 64:
                return [page_image_bytes]

            gray = rgb.convert("L")
            pixels = gray.load()
            y_start = max(1, int(height * 0.35))
            y_end = min(height - 2, int(height * 0.65))
            if y_end <= y_start:
                return [page_image_bytes]

            # Sample every 2nd pixel across width for speed
            best_y = (y_start + y_end) // 2
            best_ink = width + 1
            for y in range(y_start, y_end + 1):
                ink = 0
                for x in range(0, width, 2):
                    if pixels[x, y] < white_threshold:
                        ink += 1
                if ink < best_ink:
                    best_ink = ink
                    best_y = y
                    if ink == 0:
                        break

            # Require a reasonable split balance (each half >= 200px)
            if best_y < 200 or (height - best_y) < 200:
                return [page_image_bytes]

            pad = 10
            top_crop = rgb.crop((0, 0, width, min(height, best_y + pad)))
            bottom_crop = rgb.crop((0, max(0, best_y - pad), width, height))

            strips: list[bytes] = []
            for crop in (top_crop, bottom_crop):
                buf = io.BytesIO()
                crop.save(buf, format="PNG", optimize=True)
                strips.append(buf.getvalue())
            return strips
    except Exception:
        return [page_image_bytes]


def build_local_ollama_prompt_with_pdf_text_hint(
    base_prompt: str,
    embedded_pdf_text: str,
) -> str:
    """
    When an annotated PDF already contains a digital text layer, supply it as a
    100% local reference hint so the local VLM preserves printed terms/names
    accurately while still transcribing all handwritten annotations on top.
    """
    cleaned = embedded_pdf_text.strip()
    if len(cleaned) < 25:
        return base_prompt
    # Keep hint bounded so it never bloats local context
    if len(cleaned) > 2500:
        cleaned = cleaned[:2500] + "\n...[truncated]"
    return (
        f"{base_prompt}\n\n"
        "Reference printed text extracted locally from the underlying PDF page "
        "(use this to verify printed spelling/names, and also transcribe all handwritten "
        "annotations/notes visible in the image):\n"
        f"---\n{cleaned}\n---"
    )


def unload_local_ollama_model_via_api(model_name: str | None = None) -> bool:
    target_model = (model_name or LOCAL_OLLAMA_MODEL).strip()
    if not target_model:
        return False

    try:
        if is_modern_ollama_vlm_model(target_model):
            endpoint = local_ollama_chat_url(LOCAL_OLLAMA_URL)
            payload: dict[str, object] = {
                "model": target_model,
                "messages": [],
                "stream": False,
                "keep_alive": 0,
            }
        else:
            endpoint = LOCAL_OLLAMA_URL
            payload = {
                "model": target_model,
                "prompt": "",
                "stream": False,
                "keep_alive": 0,
            }

        started = time.monotonic()
        response = requests.post(
            endpoint,
            headers={"Connection": "close"},
            json=payload,
            timeout=(10, 30),
        )
        elapsed = time.monotonic() - started
        if response.ok:
            log(f"Unloaded Ollama model via keep_alive=0 in {elapsed:.1f}s: {target_model}")
            return True

        detail = response.text.strip().replace("\n", " ")[:300]
        log(
            f"Could not unload Ollama model via keep_alive=0 "
            f"({target_model}, HTTP {response.status_code}): {detail}"
        )
        return False
    except Exception as exc:
        log(f"Could not unload Ollama model via keep_alive=0 ({target_model}): {exc}")
        return False


def _post_ollama_ocr_request(
    model_name: str,
    prompt_text: str,
    encoded_image: str,
    ollama_options: dict[str, object],
    page_number: int,
    total_pages: int,
    strip_tag: str,
    img_w: int,
    img_h: int,
    orig_w: int,
    orig_h: int,
) -> tuple[str, object, object, object]:
    """
    Send a single page/strip OCR request to Ollama and return
    `(cleaned_markdown, done_reason, prompt_eval_count, eval_count)`.
    Modern VLMs (qwen3.5, qwen3-vl, gemma4) use `/api/chat` with `"think": False`.
    """
    use_modern_chat = is_modern_ollama_vlm_model(model_name)
    if use_modern_chat:
        request_url = local_ollama_chat_url(LOCAL_OLLAMA_URL)
        payload: dict[str, object] = {
            "model": model_name,
            "messages": [
                {
                    "role": "user",
                    "content": prompt_text,
                    "images": [encoded_image],
                }
            ],
            "stream": False,
            "think": False,
            "options": ollama_options,
        }
    else:
        request_url = LOCAL_OLLAMA_URL
        payload = {
            "model": model_name,
            "prompt": prompt_text,
            "stream": False,
            "images": [encoded_image],
            "options": ollama_options,
        }

    page_started = time.monotonic()
    try:
        response = requests.post(
            request_url,
            headers={"Connection": "close"},
            json=payload,
            timeout=(10, LOCAL_OLLAMA_PAGE_TIMEOUT_SECONDS),
        )
    except requests.Timeout as exc:
        raise RuntimeError(
            f"Ollama timed out after {LOCAL_OLLAMA_PAGE_TIMEOUT_SECONDS}s "
            f"on page {page_number} (model='{model_name}')."
        ) from exc
    except requests.ConnectionError as exc:
        raise RuntimeError(
            f"Could not connect to Ollama at {request_url}. "
            "Start Ollama, then ensure the model is installed with: "
            f"ollama pull {model_name}"
        ) from exc
    except requests.RequestException as exc:
        raise RuntimeError(
            f"Ollama request failed for page {page_number}: {exc}"
        ) from exc
    page_elapsed = time.monotonic() - page_started

    if not response.ok:
        detail = response.text.strip()
        lower_detail = detail.lower()
        if response.status_code == 400 and "context" in lower_detail:
            raise RuntimeError(
                f"Ollama context overflow on page {page_number}: {detail}. "
                "Increase local_ollama_num_ctx."
            )
        if response.status_code == 404 or (
            "model" in lower_detail
            and any(
                message in lower_detail
                for message in ("not found", "unavailable", "does not exist", "unknown")
            )
        ):
            raise RuntimeError(
                f"Ollama model '{model_name}' is missing or unavailable. "
                f"Run: ollama pull {model_name}"
            )
        raise RuntimeError(
            f"Ollama returned HTTP {response.status_code} for page {page_number}: {detail}"
        )

    try:
        response_data = response.json()
    except ValueError as exc:
        raise RuntimeError(
            f"Ollama returned invalid JSON for page {page_number}: {response.text}"
        ) from exc

    prompt_eval_count = response_data.get("prompt_eval_count")
    eval_count = response_data.get("eval_count")
    done_reason = response_data.get("done_reason")
    log(
        f"Ollama OCR page {page_number}/{total_pages}{strip_tag} finished in {page_elapsed:.1f}s "
        f"(model={model_name}, prompt_eval_count={prompt_eval_count}, "
        f"eval_count={eval_count}, done_reason={done_reason}, "
        f"image={img_w}x{img_h} [orig={orig_w}x{orig_h}])"
    )

    message_obj = response_data.get("message") if use_modern_chat else None
    if use_modern_chat:
        page_markdown = (
            message_obj.get("content")
            if isinstance(message_obj, dict)
            else response_data.get("response")
        )
    else:
        page_markdown = response_data.get("response")

    if not isinstance(page_markdown, str):
        raise RuntimeError(
            f"Ollama did not return OCR text for page {page_number}: "
            f"{json.dumps(response_data)}"
        )

    cleaned_markdown = strip_thinking_blocks(page_markdown)
    if not cleaned_markdown:
        thinking_text = (
            message_obj.get("thinking")
            if isinstance(message_obj, dict)
            else response_data.get("thinking")
        )
        has_thinking = isinstance(thinking_text, str) and bool(thinking_text.strip())
        eval_count_int = eval_count if isinstance(eval_count, int) else 0
        hit_length = str(done_reason or "").strip().lower() == "length"
        if eval_count_int > 0 or has_thinking or hit_length:
            suggestion = (
                " Use 'qwen3.5:9b' or 'qwen3-vl:8b-instruct' instead of 'qwen3-vl:8b' to avoid thinking-only output."
                if is_qwen3_vl_thinking_model(model_name)
                else " Use a non-thinking instruct model or increase local_ollama_num_predict."
            )
            raise RuntimeError(
                f"Ollama returned empty OCR content on page {page_number} after generating "
                f"{eval_count_int} token(s) (done_reason={done_reason}, model='{model_name}'). "
                f"The model spent its output tokens in thinking mode.{suggestion}"
            )

    return cleaned_markdown, done_reason, prompt_eval_count, eval_count


def ollama_ocr_selected_pdf_pages(
    pdf_file: Path,
    page_numbers: list[int],
    edit_regions_by_page: dict[int, list[dict]] | None = None,
    blank_pages: set[int] | None = None,
) -> dict[int, str]:
    if not page_numbers:
        return {}

    try:
        import fitz  # PyMuPDF
    except ImportError as exc:
        raise RuntimeError(
            "local_ollama requires PyMuPDF. Install it in the active Supsidian Python environment."
        ) from exc

    render_scale = 200 / 72
    selected_pages = sorted(set(page_numbers))
    known_blank_pages = set(blank_pages or ())
    page_transcriptions: dict[int, str] = {}

    try:
        document = fitz.open(pdf_file)
    except Exception as exc:
        raise RuntimeError(f"Could not open PDF for local_ollama OCR: {pdf_file}: {exc}") from exc

    try:
        if len(document) == 0:
            raise RuntimeError(f"PDF has no pages for local_ollama OCR: {pdf_file}")
        invalid_pages = [
            page_number
            for page_number in selected_pages
            if page_number < 1 or page_number > len(document)
        ]
        if invalid_pages:
            raise RuntimeError(
                f"Invalid local_ollama OCR page number(s) for {pdf_file}: {invalid_pages}"
            )

        with tempfile.TemporaryDirectory(prefix="supsidian-local-ocr-") as temporary_directory:
            temporary_dir = Path(temporary_directory)
            changed_index = 0

            for page_number, page in enumerate(document, start=1):
                if page_number not in selected_pages:
                    continue

                changed_index += 1
                progress_event(
                    "ocr",
                    provider=OCR_PROVIDER,
                    page=page_number,
                    total_pages=len(document),
                    changed_index=changed_index,
                    changed_count=len(selected_pages),
                )
                page_path = temporary_dir / f"page-{page_number:03d}.png"
                pixmap = render_ollama_page_pixmap(page, dpi=200)
                pixmap.save(page_path)

                raw_page_bytes = page_path.read_bytes()
                page_regions = (edit_regions_by_page or {}).get(page_number, [])
                if page_regions:
                    raw_page_bytes = mask_page_image_bytes_for_ocr(raw_page_bytes, page_regions)

                if LOCAL_OLLAMA_SKIP_BLANK_PAGES and (
                    page_number in known_blank_pages or is_page_blank_locally(raw_page_bytes)
                ):
                    reason = " (no strokes on note layer)" if page_number in known_blank_pages else ""
                    log(f"Local Ollama OCR: skipped blank page {page_number} locally{reason}.")
                    page_transcriptions[page_number] = ""
                    continue

                processed_page_bytes, processed_size = preprocess_local_ollama_page_image_bytes(
                    raw_page_bytes
                )
                if LOCAL_OLLAMA_SKIP_BLANK_PAGES and is_page_blank_locally(processed_page_bytes):
                    log(f"Local Ollama OCR: skipped blank page {page_number} locally after preprocessing.")
                    page_transcriptions[page_number] = ""
                    continue
                img_w = processed_size[0] or pixmap.width
                img_h = processed_size[1] or pixmap.height

                # Point 1: Extract embedded digital PDF text locally (0ms, 100% offline)
                embedded_pdf_text = ""
                try:
                    extracted_text = page.get_text("text")
                    if isinstance(extracted_text, str) and len(extracted_text.strip()) >= 25:
                        embedded_pdf_text = extracted_text.strip()
                except Exception:
                    embedded_pdf_text = ""

                # Point 4: Split densely filled tall pages into 2 horizontal strips
                image_strips = split_tall_page_image_into_strips(processed_page_bytes)
                if len(image_strips) > 1:
                    log(
                        f"Local Ollama OCR page {page_number}/{len(document)}: "
                        f"splitting tall page ({img_w}x{img_h}) into {len(image_strips)} horizontal strips."
                    )

                base_prompt = resolve_local_ollama_prompt(LOCAL_OLLAMA_MODEL)
                effective_prompt = (
                    build_local_ollama_prompt_with_pdf_text_hint(base_prompt, embedded_pdf_text)
                    if embedded_pdf_text and len(image_strips) == 1
                    else base_prompt
                )
                ollama_options: dict[str, object] = {
                    "num_ctx": LOCAL_OLLAMA_NUM_CTX,
                    "num_predict": LOCAL_OLLAMA_NUM_PREDICT,
                    "repeat_penalty": LOCAL_OLLAMA_REPEAT_PENALTY,
                    "temperature": 0.0,
                }
                fallback_model = (
                    LOCAL_OLLAMA_FALLBACK_MODEL.strip()
                    if LOCAL_OLLAMA_FALLBACK_MODEL
                    and LOCAL_OLLAMA_FALLBACK_MODEL.strip() != LOCAL_OLLAMA_MODEL
                    else ""
                )

                strip_outputs: list[str] = []
                for strip_index, strip_bytes in enumerate(image_strips, start=1):
                    if (
                        len(image_strips) > 1
                        and LOCAL_OLLAMA_SKIP_BLANK_PAGES
                        and is_page_blank_locally(strip_bytes)
                    ):
                        log(
                            f"Local Ollama OCR page {page_number}/{len(document)} "
                            f"strip {strip_index}/{len(image_strips)}: skipped blank strip locally."
                        )
                        continue
                    encoded_image = base64.b64encode(strip_bytes).decode("ascii")
                    strip_prompt = effective_prompt
                    if len(image_strips) > 1 and embedded_pdf_text:
                        strip_prompt = build_local_ollama_prompt_with_pdf_text_hint(
                            base_prompt, embedded_pdf_text
                        )
                    strip_tag = (
                        f" strip {strip_index}/{len(image_strips)}"
                        if len(image_strips) > 1
                        else ""
                    )

                    cleaned_markdown, done_reason, _prompt_eval, _eval = _post_ollama_ocr_request(
                        LOCAL_OLLAMA_MODEL,
                        strip_prompt,
                        encoded_image,
                        ollama_options,
                        page_number,
                        len(document),
                        strip_tag,
                        img_w,
                        img_h,
                        pixmap.width,
                        pixmap.height,
                    )

                    if fallback_model:
                        loop_reason = detect_ocr_repetition_loop(cleaned_markdown, done_reason)
                        if loop_reason is not None:
                            log(
                                f"Ollama OCR page {page_number}/{len(document)}{strip_tag}: "
                                f"detected {loop_reason} with '{LOCAL_OLLAMA_MODEL}'; "
                                f"unloading primary model and retrying with fallback '{fallback_model}'."
                            )
                            unload_local_ollama_model_via_api(LOCAL_OLLAMA_MODEL)
                            fallback_base_prompt = resolve_local_ollama_prompt(fallback_model)
                            fallback_prompt = (
                                build_local_ollama_prompt_with_pdf_text_hint(
                                    fallback_base_prompt, embedded_pdf_text
                                )
                                if embedded_pdf_text
                                else fallback_base_prompt
                            )
                            try:
                                fallback_markdown, _fb_done, _fb_pe, _fb_ev = _post_ollama_ocr_request(
                                    fallback_model,
                                    fallback_prompt,
                                    encoded_image,
                                    ollama_options,
                                    page_number,
                                    len(document),
                                    strip_tag,
                                    img_w,
                                    img_h,
                                    pixmap.width,
                                    pixmap.height,
                                )
                                if fallback_markdown:
                                    cleaned_markdown = fallback_markdown
                            except Exception as exc:
                                log(
                                    f"Ollama fallback model '{fallback_model}' failed on page {page_number}{strip_tag}: "
                                    f"{exc}. Keeping primary output."
                                )
                            finally:
                                unload_local_ollama_model_via_api(fallback_model)

                    if cleaned_markdown:
                        strip_outputs.append(cleaned_markdown)

                page_transcriptions[page_number] = "\n\n".join(strip_outputs).strip()
    finally:
        document.close()

    return page_transcriptions


def ollama_ocr_pdf_pages(pdf_file: Path) -> list[str]:
    try:
        import fitz  # PyMuPDF
    except ImportError as exc:
        raise RuntimeError(
            "local_ollama requires PyMuPDF. Install it in the active Supsidian Python environment."
        ) from exc

    try:
        document = fitz.open(pdf_file)
    except Exception as exc:
        raise RuntimeError(f"Could not open PDF for local_ollama OCR: {pdf_file}: {exc}") from exc

    try:
        page_numbers = list(range(1, len(document) + 1))
    finally:
        document.close()

    page_transcriptions = ollama_ocr_selected_pdf_pages(pdf_file, page_numbers)
    return [page_transcriptions[page_number] for page_number in page_numbers]


EXISTING_PAGE_HEADING_PATTERN = re.compile(r"^## Page (\d+)\s*$")
ORIGINAL_PDF_FOOTER_PATTERN = re.compile(
    r"\n*---\n+## Original PDF\n+!\[\[.*?\]\]\s*\Z",
    re.DOTALL,
)


def parse_existing_markdown_note(md_file: Path) -> tuple[str, dict[int, str]]:
    """
    Parse an existing Obsidian Markdown note into (preamble, {page_number: page_markdown}).
    Preserves manual edits on unchanged pages when updating a note in place.
    """
    if not md_file.exists():
        return "", {}

    try:
        raw_text = md_file.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return "", {}

    body_text = ORIGINAL_PDF_FOOTER_PATTERN.sub("", raw_text).strip("\n")
    if not body_text.strip():
        return "", {}

    lines = body_text.splitlines()
    heading_positions: list[tuple[int, int]] = []
    for index, line in enumerate(lines):
        match = EXISTING_PAGE_HEADING_PATTERN.match(line.strip())
        if match:
            heading_positions.append((index, int(match.group(1))))

    if not heading_positions:
        return "", {}

    first_heading_line = heading_positions[0][0]
    preamble_lines = [
        line
        for line in lines[:first_heading_line]
        if not re.match(r"^OCR by:\s*.*$", line.strip(), flags=re.IGNORECASE)
    ]
    preamble = "\n".join(preamble_lines).strip()
    pages: dict[int, str] = {}

    for pos_index, (start_line, page_number) in enumerate(heading_positions):
        end_line = (
            heading_positions[pos_index + 1][0]
            if pos_index + 1 < len(heading_positions)
            else len(lines)
        )
        section_lines = lines[start_line + 1 : end_line]
        while section_lines and not section_lines[-1].strip():
            section_lines.pop()
        if (
            pos_index + 1 < len(heading_positions)
            and section_lines
            and section_lines[-1].strip() == "---"
        ):
            section_lines.pop()
            while section_lines and not section_lines[-1].strip():
                section_lines.pop()
        while section_lines and not section_lines[0].strip():
            section_lines.pop(0)

        pages[page_number] = "\n".join(section_lines)

    return preamble, pages


def format_ocr_pages(page_transcriptions: list[str], preamble: str = "") -> str:
    markdown_parts = []
    clean_preamble = preamble.strip()
    if clean_preamble:
        markdown_parts.append(f"{clean_preamble}\n\n")

    for page_number, page_markdown in enumerate(page_transcriptions, start=1):
        if page_number == 1:
            markdown_parts.append(f"## Page {page_number}\n\n")
        else:
            markdown_parts.append(f"\n\n---\n\n## Page {page_number}\n\n")
        markdown_parts.append(page_markdown)

    return "".join(markdown_parts).strip() + "\n"


def local_ollama_ocr_pdf(
    pdf_file: Path,
    image_dir: Path,
    obsidian_image_folder: str,
) -> str:
    log(f"Starting local Ollama OCR: {pdf_file}")
    page_transcriptions = ollama_ocr_pdf_pages(pdf_file)
    log(f"Local Ollama OCR finished: {pdf_file}")
    return format_ocr_pages(page_transcriptions)


def unload_local_ollama_model_after_note() -> None:
    if not LOCAL_OLLAMA_UNLOAD_AFTER_NOTE:
        return

    try:
        result = subprocess.run(
            ["ollama", "stop", LOCAL_OLLAMA_MODEL],
            capture_output=True,
            text=True,
            check=False,
        )
    except FileNotFoundError:
        log("Could not unload Ollama model after note: ollama command not found")
        return
    except Exception as exc:
        log(f"Could not unload Ollama model after note: {exc}")
        return

    if result.returncode == 0:
        log(f"Unloaded Ollama model after note: {LOCAL_OLLAMA_MODEL}")
    else:
        detail = (result.stderr or result.stdout).strip().replace("\n", " ")
        detail = detail[:1000] or "no output"
        log(
            f"Could not unload Ollama model after note "
            f"({LOCAL_OLLAMA_MODEL}): {detail}"
        )


def apply_manual_edit_images_for_changed_pages(
    pdf_file: Path,
    page_numbers: list[int],
    edit_regions_by_page: dict[int, list[dict]],
    page_transcriptions: list[str],
    extracted_visual_dir: Path,
    obsidian_image_folder: str,
) -> int:
    """
    Crop and embed manual `image` regions defined in Sync Edit Mode for any
    changed pages that have manual regions.
    """
    if not page_numbers or not edit_regions_by_page:
        return 0
    try:
        import fitz  # PyMuPDF
    except ImportError:
        return 0

    render_scale = PAGE_HASH_DPI / 72.0
    total_manual_images = 0
    try:
        doc = fitz.open(pdf_file)
    except Exception:
        return 0

    try:
        for page_number in sorted(set(page_numbers)):
            if page_number < 1 or page_number > len(doc) or page_number > len(page_transcriptions):
                continue
            regions = edit_regions_by_page.get(page_number, [])
            if not regions:
                continue
            remove_stale_page_visual_files(
                extracted_visual_dir,
                page_number,
                page_transcriptions,
            )
            page = doc[page_number - 1]
            pixmap = page.get_pixmap(
                matrix=fitz.Matrix(render_scale, render_scale),
                alpha=PAGE_HASH_ALPHA,
            )
            page_bytes = pixmap.tobytes("png")
            embeds, _ = extract_manual_image_regions_for_page(
                page_bytes,
                regions,
                page_number,
                extracted_visual_dir,
                obsidian_image_folder,
            )
            if embeds:
                total_manual_images += len(embeds)
                page_transcriptions[page_number - 1] = insert_manual_images_by_vertical_position(
                    page_transcriptions[page_number - 1],
                    regions,
                    embeds,
                )
    finally:
        doc.close()

    return total_manual_images


def incremental_ollama_page_transcriptions(
    pdf_file: Path,
    note_file: Path,
    provider: str,
    fingerprint: str,
    existing_md_pages: dict[int, str] | None = None,
) -> tuple[list[str], dict]:
    base_page_hashes = render_pdf_page_hashes(pdf_file)
    current_page_hashes, edit_regions_by_page = effective_page_hashes_with_edit_regions(
        base_page_hashes,
        note_file,
    )
    cache = load_page_cache(note_file) or {}
    cached_pages = cache.get("pages", [])
    if not isinstance(cached_pages, list):
        cached_pages = []
    cached_fingerprint = cache.get("ocr_fingerprint")
    cached_fingerprint = cached_fingerprint if isinstance(cached_fingerprint, str) else None

    # Bootstrap cache from an existing Obsidian .md note when pages were appended
    # and no page cache file existed yet.
    if (
        not cached_pages
        and existing_md_pages
        and len(current_page_hashes) > len(existing_md_pages)
        and all(page_num in existing_md_pages for page_num in range(1, len(existing_md_pages) + 1))
    ):
        cached_pages = [
            {
                "page_number": page_num,
                "page_hash": current_page_hashes[page_num - 1],
                "markdown": existing_md_pages[page_num],
            }
            for page_num in range(1, len(existing_md_pages) + 1)
        ]
        cached_fingerprint = fingerprint

    # When an existing Obsidian note is already present on disk, keep page-hash
    # baselines across minor settings/version fingerprint updates as long as the
    # provider, Ollama model, and custom OCR instructions did not change.
    current_custom_instruction = compose_custom_ocr_instruction()
    current_custom_instruction_hash = hashlib.sha256(
        current_custom_instruction.encode("utf-8")
    ).hexdigest()
    cached_custom_instruction_hash = cache.get("custom_ocr_instruction_hash")
    custom_instruction_matches = (
        (cached_custom_instruction_hash is None and not current_custom_instruction)
        or (cached_custom_instruction_hash == current_custom_instruction_hash)
    )
    cached_provider = cache.get("provider")
    cached_model = cache.get("model")
    same_provider_and_model = (
        (not cached_provider or cached_provider == provider)
        and (not cached_model or cached_model == LOCAL_OLLAMA_MODEL)
        and custom_instruction_matches
    )
    effective_cached_fingerprint = (
        fingerprint
        if (existing_md_pages and cached_pages and same_provider_and_model)
        else cached_fingerprint
    )

    if cached_fingerprint and effective_cached_fingerprint != fingerprint:
        log(f"{provider} page cache invalidated due to OCR settings fingerprint change")

    reconciliation = reconcile_page_cache(
        current_page_hashes,
        cached_pages,
        fingerprint,
        cached_fingerprint=effective_cached_fingerprint,
    )
    reconciliation["edit_regions_by_page"] = edit_regions_by_page
    blank_note_pages = (
        detect_blank_note_pages(note_file, expected_page_count=len(current_page_hashes))
        if LOCAL_OLLAMA_SKIP_BLANK_PAGES
        else set()
    )
    reconciliation["blank_note_pages"] = sorted(blank_note_pages)
    pages_to_ocr = reconciliation["changed_pages"]
    skipped_blank_note_pages = [p for p in pages_to_ocr if p in blank_note_pages]
    ocr_target_pages = [p for p in pages_to_ocr if p not in blank_note_pages]
    new_page_markdown: dict[int, str] = {}
    for blank_page_number in skipped_blank_note_pages:
        log(
            f"Local Ollama OCR: skipped blank page {blank_page_number} locally "
            "(no strokes on note layer)."
        )
        new_page_markdown[blank_page_number] = ""
    if ocr_target_pages:
        if edit_regions_by_page:
            new_page_markdown.update(
                ollama_ocr_selected_pdf_pages(
                    pdf_file,
                    ocr_target_pages,
                    edit_regions_by_page=edit_regions_by_page,
                )
            )
        else:
            new_page_markdown.update(
                ollama_ocr_selected_pdf_pages(pdf_file, ocr_target_pages)
            )

    page_transcriptions: list[str] = []
    updated_pages: list[dict] = []
    updated_at = utc_now_iso()

    for ordered_page in reconciliation["ordered_pages"]:
        page_number = ordered_page["page_number"]
        if ordered_page["reused"]:
            same_position_hash = (
                page_number - 1 < len(cached_pages)
                and isinstance(cached_pages[page_number - 1], dict)
                and cached_pages[page_number - 1].get("page_hash") == ordered_page["page_hash"]
            )
            if (
                existing_md_pages
                and same_position_hash
                and page_number in existing_md_pages
            ):
                markdown = existing_md_pages[page_number]
            else:
                markdown = ordered_page["markdown"]
        else:
            if page_number not in new_page_markdown:
                raise RuntimeError(
                    f"{provider} did not return Ollama OCR text for changed page {page_number}"
                )
            markdown = new_page_markdown[page_number]

        page_transcriptions.append(markdown)
        updated_pages.append(
            {
                "page_number": page_number,
                "page_hash": ordered_page["page_hash"],
                "markdown": markdown,
                "assets": [],
                "updated_at": updated_at,
            }
        )

    note_page_fingerprints = compute_note_page_fingerprints(note_file)
    cache_data = {
        "schema_version": PAGE_CACHE_SCHEMA_VERSION,
        "note_path": str(note_file.expanduser().resolve()),
        "note_cache_id": note_page_cache_id(note_file),
        "ocr_fingerprint": fingerprint,
        "provider": provider,
        "model": LOCAL_OLLAMA_MODEL,
        "custom_ocr_instruction_hash": current_custom_instruction_hash,
        "note_page_fingerprint_version": NOTE_PAGE_FINGERPRINT_VERSION,
        "note_page_fingerprints": note_page_fingerprints,
        "updated_at": updated_at,
        "pages": updated_pages,
        "last_run": {
            "page_count": len(current_page_hashes),
            "changed_pages": pages_to_ocr,
            "reused_pages_count": reconciliation["reused_pages_count"],
            "pages_to_ocr_count": reconciliation["pages_to_ocr_count"],
            "deleted_pages_count": reconciliation["deleted_pages_count"],
        },
    }
    save_page_cache(note_file, cache_data)

    log(
        f"{provider} page cache: "
        f"reused {reconciliation['reused_pages_count']} page(s), "
        f"OCRed {reconciliation['pages_to_ocr_count']} page(s), "
        f"changed pages: {pages_to_ocr}"
    )
    return page_transcriptions, reconciliation


def update_page_cache_markdown(note_file: Path, page_transcriptions: list[str]) -> None:
    """
    Update cached page Markdown after provider-specific enrichment.

    Incremental Ollama caches raw page text first. Hybrid Marker + Ollama can then
    add silent image embeds to changed pages. Persisting that final page Markdown
    lets unchanged pages keep their previously extracted visuals on later syncs.
    """
    cache = load_page_cache(note_file)
    if not cache:
        return

    cached_pages = cache.get("pages")
    if not isinstance(cached_pages, list) or len(cached_pages) != len(page_transcriptions):
        return

    updated_at = utc_now_iso()
    for page, page_markdown in zip(cached_pages, page_transcriptions):
        if isinstance(page, dict):
            page["markdown"] = page_markdown
            page["updated_at"] = updated_at

    cache["updated_at"] = updated_at
    save_page_cache(note_file, cache)


def local_ollama_ocr_pdf_incremental(
    pdf_file: Path,
    image_dir: Path,
    obsidian_image_folder: str,
    note_file: Path,
) -> str:
    log(f"Starting incremental local Ollama OCR: {pdf_file}")
    md_file = resolve_note_markdown_path(note_file)
    preamble, existing_md_pages = parse_existing_markdown_note(md_file)
    page_transcriptions, reconciliation = incremental_ollama_page_transcriptions(
        pdf_file,
        note_file,
        "local_ollama",
        ocr_settings_fingerprint("local_ollama"),
        existing_md_pages=existing_md_pages,
    )
    changed_set = set(reconciliation["changed_pages"])
    edit_regions_by_page = reconciliation.get("edit_regions_by_page") or {}
    extracted_visual_dir = image_dir / "extracted_visuals"
    if edit_regions_by_page and changed_set:
        apply_manual_edit_images_for_changed_pages(
            pdf_file,
            list(changed_set),
            edit_regions_by_page,
            page_transcriptions,
            extracted_visual_dir,
            obsidian_image_folder,
        )
    for index, page_text in enumerate(page_transcriptions):
        if (index + 1) in changed_set or not existing_md_pages:
            page_transcriptions[index] = convert_hash_lines_to_tasks(page_text)
    if edit_regions_by_page:
        remove_unreferenced_extracted_visual_files(
            extracted_visual_dir,
            page_transcriptions,
        )
    update_page_cache_markdown(note_file, page_transcriptions)
    log(f"Incremental local Ollama OCR finished: {pdf_file}")
    return format_ocr_pages(page_transcriptions, preamble=preamble)


HTML_TABLE_PATTERN = re.compile(r"<table\b[^>]*>.*?</table\s*>", re.IGNORECASE | re.DOTALL)
MARKER_IMAGE_LINK_PATTERN = re.compile(r"!\[[^\]]*\]\(([^)]+)\)")
OBSIDIAN_IMAGE_EMBED_PATTERN = re.compile(r"!\[\[[^\]]+\]\]")
GENERATED_VISUAL_DESCRIPTION_PATTERN = re.compile(
    r"^(?:"
    r"\[drawing visible\].*|"
    r"(?:this|the)\s+(?:image|drawing|diagram|picture|visual)\s+"
    r"(?:shows|contains|depicts|is)\b.*"
    r")$",
    re.IGNORECASE,
)
GENERATED_VISUAL_HEADING_PATTERN = re.compile(
    r"^#{1,6}\s+Extracted visuals\s*$",
    re.IGNORECASE,
)
MARKER_PAGE_FILENAME_PATTERN = re.compile(
    r"(?:^|[-_ ])page[-_ ]?0*(\d+)(?:[-_ ].*)?$",
    re.IGNORECASE,
)
MARKER_PAGE_HEADING_PATTERN = re.compile(r"^#{1,6}\s+.*?\bpage\s+(\d+)\b", re.IGNORECASE)
MARKER_SUSPICIOUS_FULL_PAGE_PATTERN = re.compile(
    r"(?:^|[-_ ])(?:full[-_ ]?page|page[-_ ]?render|rendered[-_ ]?page)(?:[-_ ]|$)",
    re.IGNORECASE,
)
MARKER_NUMBERED_PAGE_RENDER_PATTERN = re.compile(
    r"^[-_ ]*page[-_ ]?0*\d+[-_ ]*$",
    re.IGNORECASE,
)


class SimpleHTMLTableParser(HTMLParser):
    """Parse flat HTML tables conservatively, with an optional forgiving mode."""

    def __init__(self, forgiving: bool = False) -> None:
        super().__init__(convert_charrefs=True)
        self.forgiving = forgiving
        self.rows: list[list[tuple[str, list[str]]]] = []
        self.current_row: list[tuple[str, list[str]]] | None = None
        self.current_cell: list[str] | None = None
        self.formatting_tags: list[str] = []
        self.table_depth = 0
        self.valid = True

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        tag = tag.lower()
        attribute_names = {name.lower() for name, _ in attrs}

        if tag == "table":
            self.table_depth += 1
            if self.table_depth != 1:
                self.valid = False
            return
        if tag in {"thead", "tbody", "tfoot"}:
            return
        if tag == "tr":
            if self.current_row is not None or self.table_depth != 1:
                self.valid = False
            self.current_row = []
            return
        if tag in {"th", "td"}:
            if self.current_row is None or self.current_cell is not None:
                self.valid = False
                return
            if {"rowspan", "colspan"} & attribute_names:
                self.valid = False
                return
            self.current_cell = []
            self.current_row.append((tag, self.current_cell))
            return
        if tag == "br" and self.current_cell is not None:
            self.current_cell.append("\n")
            return
        if self.forgiving and tag in {"i", "em", "b", "strong"} and self.current_cell is not None:
            self.formatting_tags.append(tag)
            return
        if self.forgiving and tag == "sup" and self.current_cell is not None:
            self.current_cell.append("^")
            self.formatting_tags.append(tag)
            return
        self.valid = False

    def handle_endtag(self, tag: str) -> None:
        tag = tag.lower()
        if tag == "table":
            self.table_depth -= 1
            if self.table_depth < 0:
                self.valid = False
            return
        if tag in {"thead", "tbody", "tfoot"}:
            return
        if tag in {"th", "td"}:
            if self.current_cell is None:
                self.valid = False
            self.current_cell = None
            return
        if tag == "tr":
            if self.current_row is None or self.current_cell is not None:
                self.valid = False
                return
            self.rows.append(self.current_row)
            self.current_row = None
            return
        if self.forgiving and tag in {"i", "em", "b", "strong", "sup"}:
            if not self.formatting_tags or self.formatting_tags.pop() != tag:
                self.valid = False
            return
        if tag != "br":
            self.valid = False

    def handle_data(self, data: str) -> None:
        if self.current_cell is not None:
            self.current_cell.append(data)
        elif data.strip():
            self.valid = False

    def close(self) -> None:
        super().close()
        if (
            self.table_depth != 0
            or self.current_row is not None
            or self.current_cell is not None
            or self.formatting_tags
        ):
            self.valid = False


def markdown_cell(cell_parts: list[str]) -> str:
    lines = [" ".join(part.split()) for part in "".join(cell_parts).splitlines()]
    value = " / ".join(part for part in lines if part)
    return value.replace("|", "\\|")


def html_table_to_markdown(html_table: str, forgiving: bool = False) -> str | None:
    parser = SimpleHTMLTableParser(forgiving=forgiving)
    try:
        parser.feed(html_table)
        parser.close()
    except Exception:
        return None

    if not parser.valid or not parser.rows:
        return None

    column_count = max(len(row) for row in parser.rows)
    if column_count == 0 or (not forgiving and any(len(row) != column_count for row in parser.rows)):
        return None

    header_index = next(
        (index for index, row in enumerate(parser.rows) if all(tag == "th" for tag, _ in row)),
        None,
    )
    if forgiving:
        for index, row in enumerate(parser.rows):
            padding_tag = "th" if index == header_index else "td"
            row.extend((padding_tag, []) for _ in range(column_count - len(row)))

    if header_index is None:
        header = [""] * column_count
        body_rows = parser.rows
    else:
        header = [markdown_cell(cell) for _, cell in parser.rows[header_index]]
        body_rows = parser.rows[:header_index] + parser.rows[header_index + 1 :]

    markdown_lines = [
        "| " + " | ".join(header) + " |",
        "| " + " | ".join("---" for _ in range(column_count)) + " |",
    ]
    for row in body_rows:
        markdown_lines.append("| " + " | ".join(markdown_cell(cell) for _, cell in row) + " |")
    return "\n".join(markdown_lines)


def convert_html_tables(text: str, forgiving: bool = False) -> tuple[str, int, int]:
    converted_count = 0
    unchanged_count = 0

    def replace_table(match: re.Match[str]) -> str:
        nonlocal converted_count, unchanged_count
        markdown_table = html_table_to_markdown(match.group(0), forgiving=forgiving)
        if markdown_table is None:
            unchanged_count += 1
            return match.group(0)
        converted_count += 1
        return markdown_table

    return HTML_TABLE_PATTERN.sub(replace_table, text), converted_count, unchanged_count


def is_path_inside(path: Path, directory: Path) -> bool:
    try:
        path.relative_to(directory.resolve())
        return True
    except ValueError:
        return False


def marker_page_index_from_filename(path: Path) -> int | None:
    match = MARKER_PAGE_FILENAME_PATTERN.match(path.stem)
    return int(match.group(1)) if match else None


def nearby_marker_text(lines: list[str], image_line_index: int, step: int) -> str | None:
    index = image_line_index + step
    while 0 <= index < len(lines):
        candidate = lines[index].strip()
        if candidate and not MARKER_IMAGE_LINK_PATTERN.search(candidate):
            return candidate
        index += step
    return None


def run_hybrid_marker(
    pdf_file: Path,
    marker_output_dir: Path,
    page_range: str | None = None,
) -> None:
    marker_command = shutil.which(HYBRID_MARKER_COMMAND)
    if not marker_command:
        raise RuntimeError(
            "hybrid_marker_olmocr requires marker_single. Install Marker and ensure "
            "marker_single is on PATH."
        )

    marker_output_dir.mkdir(parents=True, exist_ok=True)
    marker_args = [
        marker_command,
        str(pdf_file),
        "--output_dir",
        str(marker_output_dir),
        "--output_format",
        "markdown",
        "--force_ocr",
    ]

    if HYBRID_MARKER_DISABLE_MULTIPROCESSING:
        marker_args.append("--disable_multiprocessing")

    marker_args.extend(
        [
            "--layout_batch_size",
            str(HYBRID_MARKER_LAYOUT_BATCH_SIZE),
            "--detection_batch_size",
            str(HYBRID_MARKER_DETECTION_BATCH_SIZE),
            "--recognition_batch_size",
            str(HYBRID_MARKER_RECOGNITION_BATCH_SIZE),
            "--table_rec_batch_size",
            str(HYBRID_MARKER_TABLE_REC_BATCH_SIZE),
            "--lowres_image_dpi",
            str(HYBRID_MARKER_LOWRES_IMAGE_DPI),
            "--highres_image_dpi",
            str(HYBRID_MARKER_HIGHRES_IMAGE_DPI),
        ]
    )

    if HYBRID_MARKER_DISABLE_TQDM:
        marker_args.append("--disable_tqdm")

    if page_range is not None:
        marker_args.extend(["--page_range", page_range])

    result = subprocess.run(
        marker_args,
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip().replace("\n", " ")
        detail = detail[:1000] or "no output"
        raise RuntimeError(f"Marker failed with exit status {result.returncode}: {detail}")


def run_hybrid_marker_for_page(
    pdf_file: Path,
    marker_output_dir: Path,
    page_number: int,
) -> None:
    run_hybrid_marker(
        pdf_file,
        marker_output_dir,
        page_range=str(page_number - 1),
    )


def clean_and_save_marker_visual(
    source_path: Path,
    destination_path: Path,
    min_width: int = MARKER_VISUAL_MIN_WIDTH_PX,
    min_height: int = MARKER_VISUAL_MIN_HEIGHT_PX,
    min_ink_ratio: float = MARKER_VISUAL_MIN_INK_RATIO,
    trim_margin_px: int = MARKER_VISUAL_TRIM_MARGIN_PX,
    white_threshold: int = CLOUD_VISUAL_WHITE_THRESHOLD,
) -> bool:
    """
    Filter out mini-artifacts / nearly blank Marker crops and gently trim whitespace.

    Falls back to raw file copy if Pillow is unavailable or the file is not a raster image
    (preserving compatibility with synthetic unit-test placeholders).
    """
    try:
        from PIL import Image, UnidentifiedImageError
    except ImportError:
        shutil.copy2(source_path, destination_path)
        return True

    try:
        with Image.open(source_path) as raw_image:
            width, height = raw_image.size
            if width < min_width or height < min_height:
                return False

            rgb_image = raw_image.convert("RGB")
            gray = rgb_image.convert("L")
            non_white_mask = gray.point(lambda pixel: 255 if pixel < white_threshold else 0)
            content_bbox = non_white_mask.getbbox()
            if content_bbox is None:
                return False

            non_white_pixels = non_white_mask.histogram()[255]
            ink_ratio = non_white_pixels / float(max(1, width * height))
            c_left, c_top, c_right, c_bottom = content_bbox
            if ink_ratio < min_ink_ratio or (c_right - c_left) < 16 or (c_bottom - c_top) < 16:
                return False

            margin = max(0, int(trim_margin_px))
            trimmed_box = (
                max(0, c_left - margin),
                max(0, c_top - margin),
                min(width, c_right + margin),
                min(height, c_bottom + margin),
            )
            trimmed = rgb_image.crop(trimmed_box)

            destination_path.parent.mkdir(parents=True, exist_ok=True)
            suffix = destination_path.suffix.lower()
            if suffix in {".jpg", ".jpeg"}:
                trimmed.save(destination_path, format="JPEG", quality=90)
            elif suffix == ".png":
                trimmed.save(destination_path, format="PNG")
            elif suffix == ".webp":
                trimmed.save(destination_path, format="WEBP", quality=90)
            else:
                trimmed.save(destination_path)
            return True
    except UnidentifiedImageError:
        shutil.copy2(source_path, destination_path)
        return True


def copy_marker_visuals(
    marker_dir: Path,
    extracted_visual_dir: Path,
    assigned_page_override: int | None = None,
) -> list[dict]:
    """Copy only Marker-declared local image assets into the note attachment folder."""
    visuals: list[dict] = []
    copied_sources: set[Path] = set()
    page_visual_counts: dict[int, int] = {}
    unassigned_visual_count = 0
    extracted_visual_dir.mkdir(parents=True, exist_ok=True)

    for markdown_file in sorted(marker_dir.rglob("*.md")):
        markdown_text = markdown_file.read_text(encoding="utf-8", errors="replace")
        markdown_lines = markdown_text.splitlines()
        current_page: int | None = None

        for line_number, line in enumerate(markdown_lines, start=1):
            heading_match = MARKER_PAGE_HEADING_PATTERN.match(line.strip())
            if heading_match:
                current_page = int(heading_match.group(1))

            for link_match in MARKER_IMAGE_LINK_PATTERN.finditer(line):
                raw_link = link_match.group(1).strip()
                if raw_link.startswith(("http://", "https://", "data:", "#")):
                    continue

                source_path = (markdown_file.parent / raw_link).resolve()
                if (
                    not is_path_inside(source_path, marker_dir)
                    or not source_path.is_file()
                    or source_path.suffix.lower() not in {".png", ".jpg", ".jpeg", ".webp", ".gif"}
                    or MARKER_SUSPICIOUS_FULL_PAGE_PATTERN.search(source_path.stem)
                    or MARKER_NUMBERED_PAGE_RENDER_PATTERN.match(source_path.stem)
                    or source_path in copied_sources
                ):
                    continue

                marker_page_index = marker_page_index_from_filename(source_path)
                assigned_page = marker_page_index + 1 if marker_page_index is not None else current_page
                if assigned_page_override is not None and assigned_page in {None, 1}:
                    assigned_page = assigned_page_override

                if assigned_page is not None:
                    page_visual_counts[assigned_page] = page_visual_counts.get(assigned_page, 0) + 1
                    visual_index = page_visual_counts[assigned_page]
                    destination_name = (
                        f"page-{assigned_page:03d}-visual-{visual_index:03d}{source_path.suffix.lower()}"
                    )
                else:
                    unassigned_visual_count += 1
                    destination_name = (
                        f"marker-visual-{unassigned_visual_count:03d}{source_path.suffix.lower()}"
                    )

                destination = extracted_visual_dir / destination_name
                while destination.exists():
                    visual_index = page_visual_counts.get(assigned_page, unassigned_visual_count) + 1
                    if assigned_page is not None:
                        page_visual_counts[assigned_page] = visual_index
                        destination = extracted_visual_dir / (
                            f"page-{assigned_page:03d}-visual-{visual_index:03d}"
                            f"{source_path.suffix.lower()}"
                        )
                    else:
                        unassigned_visual_count = visual_index
                        destination = extracted_visual_dir / (
                            f"marker-visual-{visual_index:03d}{source_path.suffix.lower()}"
                        )

                copied_sources.add(source_path)
                if not clean_and_save_marker_visual(source_path, destination):
                    if assigned_page is not None:
                        page_visual_counts[assigned_page] = max(0, page_visual_counts.get(assigned_page, 1) - 1)
                    else:
                        unassigned_visual_count = max(0, unassigned_visual_count - 1)
                    log(f"Filtered out blank or tiny Marker visual artifact: {source_path.name}")
                    continue

                visuals.append(
                    {
                        "copied_filename": destination.name,
                        "assigned_page": assigned_page,
                        "marker_page_index": marker_page_index,
                        "marker_text_before": nearby_marker_text(markdown_lines, line_number - 1, -1),
                        "marker_text_after": nearby_marker_text(markdown_lines, line_number - 1, 1),
                    }
                )

    return visuals


def normalize_anchor(value: str) -> str:
    return " ".join(value.casefold().split())


def unique_anchor_line_index(lines: list[str], anchor: str | None) -> int | None:
    if not anchor:
        return None
    normalized_anchor = normalize_anchor(anchor)
    if not normalized_anchor:
        return None
    matches = [
        index for index, line in enumerate(lines) if normalize_anchor(line) == normalized_anchor
    ]
    return matches[0] if len(matches) == 1 else None


def insert_markdown_image(lines: list[str], position: int, image_embed: str) -> list[str]:
    insertion = [image_embed]
    if position > 0 and lines[position - 1].strip():
        insertion.insert(0, "")
    if position < len(lines) and lines[position].strip():
        insertion.append("")
    return lines[:position] + insertion + lines[position:]


def place_visual_by_marker_order(page_text: str, visual: dict, image_embed: str) -> tuple[str, bool]:
    lines = page_text.splitlines()

    following_index = unique_anchor_line_index(lines, visual.get("marker_text_after"))
    if following_index is not None:
        return "\n".join(insert_markdown_image(lines, following_index, image_embed)), True

    previous_index = unique_anchor_line_index(lines, visual.get("marker_text_before"))
    if previous_index is not None:
        return "\n".join(insert_markdown_image(lines, previous_index + 1, image_embed)), True

    return page_text, False


def remove_generated_visual_description_lines(page_text: str) -> str:
    """
    Remove conservative, machine-generated visual description lines.

    Marker visuals are embedded silently. Obvious generated visual labels from OCR
    should not become captions, headings, or task-conversion input.
    """
    kept_lines = []
    for line in page_text.splitlines():
        clean = line.strip()
        if GENERATED_VISUAL_HEADING_PATTERN.match(clean):
            continue
        if GENERATED_VISUAL_DESCRIPTION_PATTERN.match(clean):
            continue
        kept_lines.append(line)
    return "\n".join(kept_lines)


def append_extracted_visuals(page_text: str, image_embeds: list[str]) -> str:
    if not image_embeds:
        return page_text
    return page_text.rstrip() + "\n\n" + "\n\n".join(image_embeds)


def _visual_file_referenced(filename: str, text: str) -> bool:
    return (
        f"/extracted_visuals/{filename}]]" in text
        or f"![[{filename}]]" in text
    )


def remove_stale_page_visual_files(
    extracted_visual_dir: Path,
    page_number: int,
    page_transcriptions: list[str],
) -> None:
    """Remove old visual files for a reprocessed page unless referenced by another page."""
    if not extracted_visual_dir.exists():
        return

    referenced_other_pages = "\n".join(
        page_text
        for index, page_text in enumerate(page_transcriptions, start=1)
        if index != page_number
    )
    prefix = f"page-{page_number:03d}-visual-"
    for existing_file in sorted(extracted_visual_dir.iterdir()):
        if not existing_file.is_file() or not existing_file.name.startswith(prefix):
            continue
        if _visual_file_referenced(existing_file.name, referenced_other_pages):
            continue
        existing_file.unlink(missing_ok=True)


def remove_unreferenced_extracted_visual_files(
    extracted_visual_dir: Path,
    page_transcriptions: list[str],
) -> None:
    """Remove extracted visual files that are no longer referenced by any current page."""
    if not extracted_visual_dir.exists():
        return

    referenced_all_pages = "\n".join(page_transcriptions)
    for existing_file in sorted(extracted_visual_dir.iterdir()):
        if not existing_file.is_file():
            continue
        if not (
            existing_file.name.startswith("page-")
            or existing_file.name.startswith("marker-visual-")
        ):
            continue
        if _visual_file_referenced(existing_file.name, referenced_all_pages):
            continue
        existing_file.unlink(missing_ok=True)


def apply_marker_visuals_to_pages(
    page_transcriptions: list[str],
    visuals: list[dict],
    obsidian_image_folder: str,
) -> int:
    fallback_embeds: dict[int, list[str]] = {}
    placed_count = 0

    for visual in visuals:
        assigned_page = visual["assigned_page"]
        if assigned_page is None and len(page_transcriptions) == 1:
            assigned_page = 1
            visual["assigned_page"] = assigned_page

        if assigned_page is None or not 1 <= assigned_page <= len(page_transcriptions):
            log(f"Skipping unassigned Marker visual embed: {visual['copied_filename']}")
            continue

        image_embed = (
            f"![[{obsidian_image_folder}/extracted_visuals/{visual['copied_filename']}]]"
        )
        page_index = assigned_page - 1
        page_transcriptions[page_index] = remove_generated_visual_description_lines(
            page_transcriptions[page_index]
        )
        updated_text, was_placed = place_visual_by_marker_order(
            page_transcriptions[page_index],
            visual,
            image_embed,
        )
        if was_placed:
            page_transcriptions[page_index] = updated_text
            placed_count += 1
        else:
            fallback_embeds.setdefault(assigned_page, []).append(image_embed)

    for page_number, image_embeds in fallback_embeds.items():
        page_index = page_number - 1
        page_transcriptions[page_index] = append_extracted_visuals(
            page_transcriptions[page_index],
            image_embeds,
        )

    return placed_count


def qwen_detect_page_visuals(page_image_bytes: bytes, page_number: int) -> list[dict]:
    """
    Ask Qwen3-VL via Ollama /api/chat (think=false) to detect genuine drawings/diagrams
    and return normalized 0..1000 bounding boxes. Returns [] cleanly on any error or invalid JSON.
    """
    encoded_image = base64.b64encode(page_image_bytes).decode("ascii")
    request_url = local_ollama_chat_url(LOCAL_OLLAMA_URL)
    payload = {
        "model": LOCAL_OLLAMA_MODEL,
        "messages": [
            {
                "role": "user",
                "content": QWEN3_VL_VISUAL_FALLBACK_PROMPT,
                "images": [encoded_image],
            }
        ],
        "stream": False,
        "think": False,
        "format": "json",
        "options": {
            "num_ctx": LOCAL_OLLAMA_NUM_CTX,
            "num_predict": min(384, LOCAL_OLLAMA_NUM_PREDICT),
            "repeat_penalty": LOCAL_OLLAMA_REPEAT_PENALTY,
        },
    }

    started = time.monotonic()
    try:
        response = requests.post(
            request_url,
            headers={"Connection": "close"},
            json=payload,
            timeout=(10, LOCAL_OLLAMA_PAGE_TIMEOUT_SECONDS),
        )
        elapsed = time.monotonic() - started
        if not response.ok:
            log(
                f"Qwen3-VL visual fallback HTTP {response.status_code} on page {page_number} "
                f"after {elapsed:.1f}s; continuing with text only."
            )
            return []
        response_data = response.json()
        log(
            f"Qwen3-VL visual fallback page {page_number} finished in {elapsed:.1f}s "
            f"(prompt_eval_count={response_data.get('prompt_eval_count')}, "
            f"eval_count={response_data.get('eval_count')})"
        )
    except Exception as exc:
        log(f"Qwen3-VL visual fallback request failed on page {page_number}: {exc}")
        return []

    message_obj = response_data.get("message")
    raw_content = (
        message_obj.get("content")
        if isinstance(message_obj, dict)
        else response_data.get("response")
    )
    if not isinstance(raw_content, str) or not raw_content.strip():
        return []

    cleaned = _strip_json_code_fences(strip_thinking_blocks(raw_content))
    try:
        parsed = json.loads(cleaned)
    except ValueError:
        log(f"Qwen3-VL visual fallback returned invalid JSON on page {page_number}; ignoring.")
        return []

    if not isinstance(parsed, dict):
        return []

    raw_visuals = parsed.get("visuals", [])
    if not isinstance(raw_visuals, list):
        return []

    valid_entries: list[dict] = []
    for entry in raw_visuals:
        if not isinstance(entry, dict):
            continue
        box_2d = entry.get("box_2d")
        if normalize_visual_box_2d(box_2d) is None:
            continue
        valid_entries.append(
            {
                "id": str(entry.get("id", "")).strip(),
                "box_2d": list(box_2d),
                "marker_text_before": str(entry.get("anchor_before", "")).strip() or None,
                "marker_text_after": str(entry.get("anchor_after", "")).strip() or None,
            }
        )
    return valid_entries


def extract_qwen_fallback_visuals_for_pages(
    pdf_file: Path,
    page_numbers: list[int],
    page_transcriptions: list[str],
    extracted_visual_dir: Path,
    obsidian_image_folder: str,
) -> tuple[int, int]:
    """
    Run Qwen3-VL bounding-box detection + Pillow cropping for pages where Marker
    extracted no usable visuals. Never raises on malformed model output.
    """
    if not page_numbers:
        return 0, 0

    try:
        import fitz  # PyMuPDF
        from PIL import Image
    except ImportError as exc:
        log(f"Qwen3-VL visual fallback skipped (missing dependency): {exc}")
        return 0, 0

    render_scale = PAGE_HASH_DPI / 72
    total_saved = 0
    total_placed = 0

    try:
        document = fitz.open(pdf_file)
    except Exception as exc:
        log(f"Qwen3-VL visual fallback could not open PDF {pdf_file}: {exc}")
        return 0, 0

    try:
        extracted_visual_dir.mkdir(parents=True, exist_ok=True)
        target_pages = [
            page_number
            for page_number in sorted(set(page_numbers))
            if 1 <= page_number <= len(document) and page_number <= len(page_transcriptions)
        ]
        for fallback_index, page_number in enumerate(target_pages, start=1):
            progress_event(
                "visual_fallback",
                provider="hybrid_marker_olmocr",
                page=page_number,
                total_pages=len(document),
                changed_index=fallback_index,
                changed_count=len(target_pages),
            )
            page = document[page_number - 1]
            pixmap = render_ollama_page_pixmap(page, dpi=PAGE_HASH_DPI)
            page_image_bytes = pixmap.tobytes("png")
            if LOCAL_OLLAMA_SKIP_BLANK_PAGES and is_page_blank_locally(page_image_bytes):
                log(f"Qwen3-VL visual fallback: skipped blank page {page_number} locally.")
                continue
            detected = qwen_detect_page_visuals(page_image_bytes, page_number)
            if not detected:
                continue

            remove_stale_page_visual_files(
                extracted_visual_dir,
                page_number,
                page_transcriptions,
            )
            saved_visuals: list[dict] = []
            visual_index = 0
            with Image.open(io.BytesIO(page_image_bytes)) as raw_image:
                page_image = raw_image.convert("RGB")
                for item in detected:
                    candidate_index = visual_index + 1
                    filename = f"page-{page_number:03d}-visual-{candidate_index:03d}.jpeg"
                    destination = extracted_visual_dir / filename
                    if crop_and_save_visual_box(
                        page_image,
                        item["box_2d"],
                        destination,
                        padding_ratio=QWEN_FALLBACK_PADDING_RATIO,
                        trim_margin_px=CLOUD_VISUAL_TRIM_MARGIN_PX,
                    ):
                        visual_index = candidate_index
                        saved_visuals.append(
                            {
                                "copied_filename": filename,
                                "assigned_page": page_number,
                                "marker_text_before": item.get("marker_text_before"),
                                "marker_text_after": item.get("marker_text_after"),
                            }
                        )

            if saved_visuals:
                total_saved += len(saved_visuals)
                total_placed += apply_marker_visuals_to_pages(
                    page_transcriptions,
                    saved_visuals,
                    obsidian_image_folder,
                )
    finally:
        document.close()

    return total_saved, total_placed


def hybrid_marker_olmocr_pdf(
    pdf_file: Path,
    image_dir: Path,
    obsidian_image_folder: str,
    note_file: Path | None = None,
) -> str:
    log(f"Starting hybrid Marker + Ollama OCR: {pdf_file}")

    reconciliation = None
    preamble = ""
    existing_md_pages: dict[int, str] = {}
    if note_file is not None:
        md_file = resolve_note_markdown_path(note_file)
        preamble, existing_md_pages = parse_existing_markdown_note(md_file)
        page_transcriptions, reconciliation = incremental_ollama_page_transcriptions(
            pdf_file,
            note_file,
            "hybrid_marker_olmocr",
            ocr_settings_fingerprint("hybrid_marker_olmocr"),
            existing_md_pages=existing_md_pages,
        )
    else:
        page_transcriptions = ollama_ocr_pdf_pages(pdf_file)

    changed_set = set(reconciliation["changed_pages"]) if reconciliation is not None else set(
        range(1, len(page_transcriptions) + 1)
    )
    page_transcriptions = [
        convert_html_tables(page_text, forgiving=True)[0]
        if ((index + 1) in changed_set or not existing_md_pages)
        else page_text
        for index, page_text in enumerate(page_transcriptions)
    ]

    extracted_visual_dir = image_dir / "extracted_visuals"
    should_unload_before_marker = (
        LOCAL_OLLAMA_UNLOAD_AFTER_NOTE or HYBRID_MARKER_DISABLE_MULTIPROCESSING
    )

    if reconciliation is not None:
        all_changed_pages = reconciliation["changed_pages"]
        edit_regions_by_page = reconciliation.get("edit_regions_by_page") or {}
        if not all_changed_pages:
            log("Hybrid Marker page-scope: no changed pages; skipping Marker")
            remove_unreferenced_extracted_visual_files(
                extracted_visual_dir,
                page_transcriptions,
            )
            update_page_cache_markdown(note_file, page_transcriptions)
            return format_ocr_pages(page_transcriptions, preamble=preamble)

        total_visuals = 0
        placed_count = 0
        manual_pages = [p for p in all_changed_pages if p in edit_regions_by_page]
        if manual_pages:
            manual_count = apply_manual_edit_images_for_changed_pages(
                pdf_file,
                manual_pages,
                edit_regions_by_page,
                page_transcriptions,
                extracted_visual_dir,
                obsidian_image_folder,
            )
            total_visuals += manual_count
            placed_count += manual_count

        marker_pages_to_process = [p for p in all_changed_pages if p not in edit_regions_by_page]
        if marker_pages_to_process and LOCAL_OLLAMA_SKIP_BLANK_PAGES:
            blank_pages_for_visuals: set[int] = set(reconciliation.get("blank_note_pages") or ())
            remaining_for_blank_check = [
                p for p in marker_pages_to_process if p not in blank_pages_for_visuals
            ]
            if remaining_for_blank_check:
                blank_pages_for_visuals.update(
                    detect_blank_pdf_pages(pdf_file, remaining_for_blank_check)
                )
            for blank_page in [p for p in marker_pages_to_process if p in blank_pages_for_visuals]:
                log(
                    f"Hybrid Marker + Ollama: skipped blank page {blank_page} locally "
                    "for Marker and visual fallback."
                )
                remove_stale_page_visual_files(
                    extracted_visual_dir,
                    blank_page,
                    page_transcriptions,
                )
            marker_pages_to_process = [
                p for p in marker_pages_to_process if p not in blank_pages_for_visuals
            ]

        if marker_pages_to_process and should_unload_before_marker:
            log("Hybrid Marker + Ollama: unloading Ollama model before starting Marker (keep_alive=0)")
            unload_local_ollama_model_via_api(LOCAL_OLLAMA_MODEL)

        if marker_pages_to_process:
            log(f"Hybrid Marker page-scope: processing changed pages {marker_pages_to_process}")
        pages_without_marker_visuals: list[int] = []
        with tempfile.TemporaryDirectory(prefix="supsidian-hybrid-marker-") as temporary_directory:
            for changed_index, page_number in enumerate(marker_pages_to_process, start=1):
                marker_dir = Path(temporary_directory) / f"marker_page_{page_number:03d}"
                try:
                    progress_event(
                        "marker",
                        provider="hybrid_marker_olmocr",
                        page=page_number,
                        total_pages=len(page_transcriptions),
                        changed_index=changed_index,
                        changed_count=len(marker_pages_to_process),
                    )
                    marker_started = time.monotonic()
                    run_hybrid_marker_for_page(pdf_file, marker_dir, page_number)
                    marker_elapsed = time.monotonic() - marker_started
                    remove_stale_page_visual_files(
                        extracted_visual_dir,
                        page_number,
                        page_transcriptions,
                    )
                    visuals = copy_marker_visuals(
                        marker_dir,
                        extracted_visual_dir,
                        assigned_page_override=page_number,
                    )
                    log(
                        f"Hybrid Marker page {page_number} finished in {marker_elapsed:.1f}s "
                        f"({len(visuals)} visual(s))"
                    )
                    if not visuals:
                        pages_without_marker_visuals.append(page_number)
                    total_visuals += len(visuals)
                    placed_count += apply_marker_visuals_to_pages(
                        page_transcriptions,
                        visuals,
                        obsidian_image_folder,
                    )
                except Exception as exc:
                    pages_without_marker_visuals.append(page_number)
                    log(
                        f"Hybrid Marker page {page_number} failed; continuing without "
                        f"Marker visuals for this page: {exc}"
                    )
                    continue

        if pages_without_marker_visuals and should_run_qwen_visual_fallback():
            log(
                "Hybrid Marker + Qwen3-VL fallback: checking pages without Marker visuals "
                f"{pages_without_marker_visuals}"
            )
            fallback_saved, fallback_placed = extract_qwen_fallback_visuals_for_pages(
                pdf_file,
                pages_without_marker_visuals,
                page_transcriptions,
                extracted_visual_dir,
                obsidian_image_folder,
            )
            total_visuals += fallback_saved
            placed_count += fallback_placed

        for page_number in all_changed_pages:
            if 1 <= page_number <= len(page_transcriptions):
                page_transcriptions[page_number - 1] = convert_hash_lines_to_tasks(
                    page_transcriptions[page_number - 1]
                )

        log(
            f"Hybrid Marker + Ollama OCR finished: {pdf_file} "
            f"({total_visuals} visual(s), {placed_count} placed by Marker order)"
        )
        remove_unreferenced_extracted_visual_files(
            extracted_visual_dir,
            page_transcriptions,
        )
        update_page_cache_markdown(note_file, page_transcriptions)
        return format_ocr_pages(page_transcriptions, preamble=preamble)

    if should_unload_before_marker:
        log("Hybrid Marker + Ollama: unloading Ollama model before starting Marker (keep_alive=0)")
        unload_local_ollama_model_via_api(LOCAL_OLLAMA_MODEL)

    marker_visuals: list[dict] = []
    try:
        with tempfile.TemporaryDirectory(prefix="supsidian-hybrid-marker-") as temporary_directory:
            marker_dir = Path(temporary_directory) / "marker_output"
            log("Hybrid Marker + Ollama: running Marker on the full current PDF")
            marker_started = time.monotonic()
            run_hybrid_marker(pdf_file, marker_dir)
            marker_elapsed = time.monotonic() - marker_started

            marker_visuals = copy_marker_visuals(marker_dir, extracted_visual_dir)
            placed_count = apply_marker_visuals_to_pages(
                page_transcriptions,
                marker_visuals,
                obsidian_image_folder,
            )

        log(
            f"Hybrid Marker + Ollama OCR finished in {marker_elapsed:.1f}s: {pdf_file} "
            f"({len(marker_visuals)} visual(s), {placed_count} placed by Marker order)"
        )
    except Exception as exc:
        log(
            "Hybrid Marker failed; continuing with Ollama OCR text only: "
            f"{exc}"
        )
        log(
            f"Hybrid Marker + Ollama OCR finished without Marker visuals: {pdf_file}"
        )

    if should_run_qwen_visual_fallback():
        pages_with_marker = {
            visual["assigned_page"]
            for visual in marker_visuals
            if isinstance(visual.get("assigned_page"), int)
        }
        pages_missing = [
            page_number
            for page_number in range(1, len(page_transcriptions) + 1)
            if page_number not in pages_with_marker
        ]
        if pages_missing:
            extract_qwen_fallback_visuals_for_pages(
                pdf_file,
                pages_missing,
                page_transcriptions,
                extracted_visual_dir,
                obsidian_image_folder,
            )

    return format_ocr_pages(page_transcriptions)


# ------------------------------------------------------------
# CLOUD VLM OCR (GEMINI / CLAUDE / OPENAI) + VISUAL EXTRACTION
# ------------------------------------------------------------

CLOUD_VLM_OCR_PROMPT = """You are performing high-accuracy OCR on a handwritten note page.

Transcribe all handwritten text faithfully into clean Markdown:
- Preserve spelling, grammar, wording, headings, lists, and meaningful line breaks.
- Convert tables into Markdown tables (do not use HTML tables).
- Transcribe clear mathematical notation accurately. Do not invent or summarize content.

Visual / Sketch Extraction:
- Identify ONLY genuine hand-drawn sketches, diagrams, charts, illustrations, or graphical tables.
- Do NOT create visual boxes for normal body text, headings, bullet lists, or single underlines.
- For each genuine visual, insert a placeholder token [[VISUAL_1]], [[VISUAL_2]], etc. on its own line in `markdown` at the exact vertical reading position where the visual appears on the page.
- Return each visual in the `visuals` array with its matching `id` (e.g. "VISUAL_1") and tight bounding box `box_2d` as [ymin, xmin, ymax, xmax] in normalized integer coordinates from 0 to 1000 relative to the page height and width.
- If the page has no drawings or diagrams, return an empty `visuals` array [].

Return ONLY valid JSON matching the schema:
{"markdown": "...", "visuals": [{"id": "VISUAL_1", "box_2d": [ymin, xmin, ymax, xmax]}]}"""

CLOUD_OCR_JSON_SCHEMA = {
    "type": "object",
    "properties": {
        "markdown": {"type": "string"},
        "visuals": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "id": {"type": "string"},
                    "box_2d": {
                        "type": "array",
                        "items": {"type": "integer"},
                    },
                },
                "required": ["id", "box_2d"],
                "additionalProperties": False,
            },
        },
    },
    "required": ["markdown", "visuals"],
    "additionalProperties": False,
}

GEMINI_OCR_RESPONSE_SCHEMA = {
    "type": "OBJECT",
    "properties": {
        "markdown": {"type": "STRING"},
        "visuals": {
            "type": "ARRAY",
            "items": {
                "type": "OBJECT",
                "properties": {
                    "id": {"type": "STRING"},
                    "box_2d": {
                        "type": "ARRAY",
                        "items": {"type": "INTEGER"},
                    },
                },
                "required": ["id", "box_2d"],
            },
        },
    },
    "required": ["markdown", "visuals"],
}


def build_cloud_vlm_ocr_prompt() -> str:
    effective_custom_instruction = compose_custom_ocr_instruction()
    if effective_custom_instruction:
        return f"{CLOUD_VLM_OCR_PROMPT}\n\nAdditional user instructions:\n{effective_custom_instruction}"
    return CLOUD_VLM_OCR_PROMPT


def resolve_cloud_ocr_model(provider: str) -> str:
    selected = provider.strip().lower()
    if selected not in CLOUD_OCR_DEFAULT_MODELS:
        raise RuntimeError(f"Unsupported cloud OCR provider '{provider}'.")
    configured_model = OCR_MODEL.strip() or str(config.get("ocr_model", "")).strip()
    return configured_model or CLOUD_OCR_DEFAULT_MODELS[selected]


def resolve_cloud_api_key(provider: str) -> str:
    selected = provider.strip().lower()
    if selected not in CLOUD_OCR_API_KEY_CONFIG_KEYS:
        raise RuntimeError(f"Unsupported cloud OCR provider '{provider}'.")

    module_keys = {
        "gemini": GEMINI_API_KEY,
        "claude": ANTHROPIC_API_KEY,
        "openai": OPENAI_API_KEY,
    }
    direct_key = str(module_keys.get(selected, "")).strip()
    if direct_key:
        return direct_key

    config_key = CLOUD_OCR_API_KEY_CONFIG_KEYS[selected]
    configured_key = str(config.get(config_key, "")).strip()
    if configured_key:
        return configured_key

    env_var = CLOUD_OCR_API_KEY_ENV_VARS[selected]
    return os.environ.get(env_var, "").strip()


def require_cloud_api_key(provider: str) -> str:
    selected = provider.strip().lower()
    api_key = resolve_cloud_api_key(selected)
    if not api_key:
        config_key = CLOUD_OCR_API_KEY_CONFIG_KEYS[selected]
        env_var = CLOUD_OCR_API_KEY_ENV_VARS[selected]
        raise RuntimeError(
            f"API key for '{selected}' not found. Set '{config_key}' in {CONFIG_FILE} "
            f"or {env_var} in {ENV_FILE}."
        )
    return api_key


def _strip_json_code_fences(raw_text: str) -> str:
    cleaned = raw_text.strip()
    if cleaned.startswith("```"):
        cleaned = re.sub(r"^```(?:json)?\s*", "", cleaned, count=1, flags=re.IGNORECASE)
        cleaned = re.sub(r"\s*```\s*$", "", cleaned, count=1)
    return cleaned.strip()


def parse_cloud_vlm_json_response(
    raw_response: object,
    provider: str,
    page_number: int,
) -> tuple[str, list[dict]]:
    if isinstance(raw_response, dict):
        parsed = raw_response
    elif isinstance(raw_response, str):
        cleaned = _strip_json_code_fences(raw_response)
        try:
            parsed = json.loads(cleaned)
        except ValueError as exc:
            raise RuntimeError(
                f"{provider} returned invalid JSON for page {page_number}: {raw_response[:500]}"
            ) from exc
    else:
        raise RuntimeError(
            f"{provider} returned unexpected OCR payload type for page {page_number}: "
            f"{type(raw_response).__name__}"
        )

    if not isinstance(parsed, dict):
        raise RuntimeError(
            f"{provider} OCR JSON for page {page_number} must be an object."
        )

    markdown = parsed.get("markdown")
    if not isinstance(markdown, str):
        raise RuntimeError(
            f"{provider} OCR JSON for page {page_number} is missing a string 'markdown' field."
        )

    raw_visuals = parsed.get("visuals", [])
    visuals: list[dict] = []
    if isinstance(raw_visuals, list):
        for entry in raw_visuals:
            if not isinstance(entry, dict):
                continue
            visual_id = str(entry.get("id", "")).strip()
            box_2d = entry.get("box_2d")
            if not visual_id or not isinstance(box_2d, (list, tuple)):
                continue
            visuals.append({"id": visual_id, "box_2d": list(box_2d)})

    return markdown.strip(), visuals


def normalize_visual_box_2d(box_2d: object) -> tuple[float, float, float, float] | None:
    if not isinstance(box_2d, (list, tuple)) or len(box_2d) != 4:
        return None

    coords: list[float] = []
    for value in box_2d:
        if isinstance(value, bool):
            return None
        try:
            number = float(value)
        except (TypeError, ValueError):
            return None
        if not math.isfinite(number):
            return None
        coords.append(max(0.0, min(1000.0, number)))

    ymin, xmin, ymax, xmax = coords
    if ymin >= ymax or xmin >= xmax:
        return None
    return (ymin, xmin, ymax, xmax)


def crop_and_save_visual_box(
    page_image,
    box_2d: object,
    destination_path: Path,
    padding_ratio: float = CLOUD_VISUAL_PADDING_RATIO,
    trim_margin_px: int = CLOUD_VISUAL_TRIM_MARGIN_PX,
    white_threshold: int = CLOUD_VISUAL_WHITE_THRESHOLD,
) -> bool:
    normalized = normalize_visual_box_2d(box_2d)
    if normalized is None:
        return False

    width, height = page_image.size
    if width <= 0 or height <= 0:
        return False

    ymin, xmin, ymax, xmax = normalized
    raw_left = (xmin / 1000.0) * width
    raw_top = (ymin / 1000.0) * height
    raw_right = (xmax / 1000.0) * width
    raw_bottom = (ymax / 1000.0) * height

    box_width = raw_right - raw_left
    box_height = raw_bottom - raw_top
    if box_width < 4.0 or box_height < 4.0:
        return False

    pad_x = max(2, int(round(box_width * padding_ratio)))
    pad_y = max(2, int(round(box_height * padding_ratio)))

    left = max(0, int(math.floor(raw_left)) - pad_x)
    top = max(0, int(math.floor(raw_top)) - pad_y)
    right = min(width, int(math.ceil(raw_right)) + pad_x)
    bottom = min(height, int(math.ceil(raw_bottom)) + pad_y)

    if right - left < 4 or bottom - top < 4:
        return False

    cropped = page_image.crop((left, top, right, bottom)).convert("RGB")

    # Trim excess pure whitespace while preserving a small residual margin.
    gray = cropped.convert("L")
    non_white_mask = gray.point(lambda pixel: 255 if pixel < white_threshold else 0)
    content_bbox = non_white_mask.getbbox()
    if content_bbox is None:
        return False

    c_left, c_top, c_right, c_bottom = content_bbox
    margin = max(0, int(trim_margin_px))
    trimmed_box = (
        max(0, c_left - margin),
        max(0, c_top - margin),
        min(cropped.width, c_right + margin),
        min(cropped.height, c_bottom + margin),
    )
    if trimmed_box[2] - trimmed_box[0] < 2 or trimmed_box[3] - trimmed_box[1] < 2:
        return False

    final_crop = cropped.crop(trimmed_box)
    destination_path.parent.mkdir(parents=True, exist_ok=True)
    final_crop.save(destination_path, format="JPEG", quality=90)
    return True


def apply_cloud_visuals_to_page_markdown(
    page_markdown: str,
    page_image_bytes: bytes,
    visuals: list[dict],
    page_number: int,
    extracted_visual_dir: Path,
    obsidian_image_folder: str,
) -> tuple[str, list[str]]:
    if not visuals:
        return page_markdown, []

    try:
        from PIL import Image
    except ImportError as exc:
        raise RuntimeError(
            "Cloud VLM visual extraction requires Pillow. Install Pillow in the active Supsidian Python environment."
        ) from exc

    extracted_visual_dir.mkdir(parents=True, exist_ok=True)
    saved_filenames: list[str] = []
    fallback_embeds: list[str] = []
    updated_markdown = page_markdown
    visual_index = 0

    with Image.open(io.BytesIO(page_image_bytes)) as raw_image:
        page_image = raw_image.convert("RGB")
        for visual in visuals:
            visual_id = str(visual.get("id", "")).strip()
            placeholder = f"[[{visual_id}]]" if visual_id else ""
            candidate_index = visual_index + 1
            filename = f"page-{page_number:03d}-visual-{candidate_index:03d}.jpeg"
            destination_path = extracted_visual_dir / filename

            saved = crop_and_save_visual_box(
                page_image,
                visual.get("box_2d"),
                destination_path,
            )
            if not saved:
                if placeholder and placeholder in updated_markdown:
                    updated_markdown = updated_markdown.replace(placeholder, "")
                continue

            visual_index = candidate_index
            saved_filenames.append(filename)
            if obsidian_image_folder:
                image_embed = f"![[{obsidian_image_folder}/extracted_visuals/{filename}]]"
            else:
                image_embed = f"![[{filename}]]"

            if placeholder and placeholder in updated_markdown:
                updated_markdown = updated_markdown.replace(placeholder, image_embed)
            else:
                fallback_embeds.append(image_embed)

    if fallback_embeds:
        updated_markdown = append_extracted_visuals(updated_markdown, fallback_embeds)

    updated_markdown = re.sub(r"\n{3,}", "\n\n", updated_markdown).strip()
    return updated_markdown, saved_filenames


def resolve_ocr_reasoning_effort() -> str:
    return normalize_ocr_reasoning_effort(OCR_REASONING_EFFORT)


def _gemini_thinking_config(model: str, effort: str) -> dict | None:
    normalized_model = model.strip().lower()
    normalized_effort = normalize_ocr_reasoning_effort(effort)
    # Gemini 2.0 Flash / legacy 1.5 models do not accept thinkingConfig.
    if normalized_model.startswith(("gemini-1.", "gemini-2.0")):
        return None
    level_map = {
        "minimal": "MINIMAL",
        "low": "LOW",
        "medium": "MEDIUM",
        "high": "HIGH",
    }
    return {"thinkingLevel": level_map[normalized_effort]}


def _openai_reasoning_effort(model: str, effort: str) -> str | None:
    normalized_model = model.strip().lower()
    normalized_effort = normalize_ocr_reasoning_effort(effort)
    # Only pass reasoning_effort to OpenAI reasoning-capable model families.
    if not normalized_model.startswith(("gpt-6", "gpt-5", "o1", "o3", "o4")):
        return None
    # gpt-6.2-sol and gpt-6.2-astra require at least "low" (no "none"/"minimal").
    if normalized_model.startswith("gpt-6.2") and normalized_effort == "minimal":
        return "low"
    return normalized_effort


def call_gemini_ocr_page(
    page_image_bytes: bytes,
    page_number: int,
    model: str,
    api_key: str,
) -> tuple[str, list[dict]]:
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
    encoded_image = base64.b64encode(page_image_bytes).decode("ascii")
    generation_config: dict[str, object] = {
        "temperature": 0.0,
        "responseMimeType": "application/json",
        "responseSchema": GEMINI_OCR_RESPONSE_SCHEMA,
    }
    thinking_config = _gemini_thinking_config(model, resolve_ocr_reasoning_effort())
    if thinking_config is not None:
        generation_config["thinkingConfig"] = thinking_config

    payload = {
        "contents": [
            {
                "role": "user",
                "parts": [
                    {"text": build_cloud_vlm_ocr_prompt()},
                    {
                        "inline_data": {
                            "mime_type": "image/png",
                            "data": encoded_image,
                        }
                    },
                ],
            }
        ],
        "generationConfig": generation_config,
    }
    headers = {
        "Content-Type": "application/json",
        "x-goog-api-key": api_key,
    }

    try:
        response = requests.post(url, headers=headers, json=payload, timeout=180)
    except requests.RequestException as exc:
        raise RuntimeError(f"Gemini OCR request failed for page {page_number}: {exc}") from exc

    if (
        response.status_code == 400
        and "thinkingConfig" in generation_config
        and any(token in response.text.lower() for token in ("thinkingconfig", "thinkinglevel", "unknown name"))
    ):
        generation_config.pop("thinkingConfig", None)
        try:
            response = requests.post(url, headers=headers, json=payload, timeout=180)
        except requests.RequestException as exc:
            raise RuntimeError(f"Gemini OCR retry failed for page {page_number}: {exc}") from exc

    if not response.ok:
        raise RuntimeError(
            f"Gemini OCR returned HTTP {response.status_code} for page {page_number}: "
            f"{response.text.strip()[:500]}"
        )

    try:
        data = response.json()
    except ValueError as exc:
        raise RuntimeError(
            f"Gemini OCR returned invalid HTTP JSON for page {page_number}: {response.text[:500]}"
        ) from exc

    candidates = data.get("candidates")
    if not isinstance(candidates, list) or not candidates:
        raise RuntimeError(f"Gemini OCR returned no candidates for page {page_number}: {data}")

    parts = candidates[0].get("content", {}).get("parts", [])
    text_parts = [part.get("text", "") for part in parts if isinstance(part, dict) and isinstance(part.get("text"), str)]
    raw_text = "".join(text_parts).strip()
    if not raw_text:
        raise RuntimeError(f"Gemini OCR returned empty content for page {page_number}.")

    return parse_cloud_vlm_json_response(raw_text, "gemini", page_number)


def call_claude_ocr_page(
    page_image_bytes: bytes,
    page_number: int,
    model: str,
    api_key: str,
) -> tuple[str, list[dict]]:
    url = "https://api.anthropic.com/v1/messages"
    encoded_image = base64.b64encode(page_image_bytes).decode("ascii")
    effort = resolve_ocr_reasoning_effort()
    payload: dict[str, object] = {
        "model": model,
        "max_tokens": 4096,
        "temperature": 0.0,
        "tools": [
            {
                "name": "submit_page_ocr",
                "description": (
                    "Submit the transcribed Markdown and bounding boxes for extracted "
                    "visuals on this page."
                ),
                "input_schema": CLOUD_OCR_JSON_SCHEMA,
            }
        ],
        "tool_choice": {"type": "tool", "name": "submit_page_ocr"},
        "messages": [
            {
                "role": "user",
                "content": [
                    {
                        "type": "image",
                        "source": {
                            "type": "base64",
                            "media_type": "image/png",
                            "data": encoded_image,
                        },
                    },
                    {
                        "type": "text",
                        "text": build_cloud_vlm_ocr_prompt(),
                    },
                ],
            }
        ],
    }

    if effort in {"medium", "high"}:
        budget_tokens = 2048 if effort == "medium" else 4096
        payload["max_tokens"] = 8192
        payload.pop("temperature", None)
        payload["thinking"] = {"type": "enabled", "budget_tokens": budget_tokens}
        payload["tool_choice"] = {"type": "auto"}

    headers = {
        "x-api-key": api_key,
        "anthropic-version": "2023-06-01",
        "content-type": "application/json",
    }

    try:
        response = requests.post(url, headers=headers, json=payload, timeout=180)
    except requests.RequestException as exc:
        raise RuntimeError(f"Claude OCR request failed for page {page_number}: {exc}") from exc

    if (
        response.status_code == 400
        and "thinking" in payload
        and "thinking" in response.text.lower()
    ):
        payload.pop("thinking", None)
        payload["max_tokens"] = 4096
        payload["temperature"] = 0.0
        payload["tool_choice"] = {"type": "tool", "name": "submit_page_ocr"}
        try:
            response = requests.post(url, headers=headers, json=payload, timeout=180)
        except requests.RequestException as exc:
            raise RuntimeError(f"Claude OCR retry failed for page {page_number}: {exc}") from exc

    if not response.ok:
        raise RuntimeError(
            f"Claude OCR returned HTTP {response.status_code} for page {page_number}: "
            f"{response.text.strip()[:500]}"
        )

    try:
        data = response.json()
    except ValueError as exc:
        raise RuntimeError(
            f"Claude OCR returned invalid HTTP JSON for page {page_number}: {response.text[:500]}"
        ) from exc

    content_blocks = data.get("content")
    if not isinstance(content_blocks, list) or not content_blocks:
        raise RuntimeError(f"Claude OCR returned empty content for page {page_number}: {data}")

    for block in content_blocks:
        if isinstance(block, dict) and block.get("type") == "tool_use" and isinstance(block.get("input"), dict):
            return parse_cloud_vlm_json_response(block["input"], "claude", page_number)

    text_parts = [
        block.get("text", "")
        for block in content_blocks
        if isinstance(block, dict) and block.get("type") == "text" and isinstance(block.get("text"), str)
    ]
    raw_text = "".join(text_parts).strip()
    if not raw_text:
        raise RuntimeError(f"Claude OCR returned no tool_use or text payload for page {page_number}.")

    return parse_cloud_vlm_json_response(raw_text, "claude", page_number)


def call_openai_ocr_page(
    page_image_bytes: bytes,
    page_number: int,
    model: str,
    api_key: str,
) -> tuple[str, list[dict]]:
    url = "https://api.openai.com/v1/chat/completions"
    encoded_image = base64.b64encode(page_image_bytes).decode("ascii")
    payload: dict[str, object] = {
        "model": model,
        "temperature": 0.0,
        "response_format": {
            "type": "json_schema",
            "json_schema": {
                "name": "page_ocr_result",
                "strict": True,
                "schema": CLOUD_OCR_JSON_SCHEMA,
            },
        },
        "messages": [
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": build_cloud_vlm_ocr_prompt()},
                    {
                        "type": "image_url",
                        "image_url": {
                            "url": f"data:image/png;base64,{encoded_image}",
                            "detail": "high",
                        },
                    },
                ],
            }
        ],
    }

    reasoning_effort = _openai_reasoning_effort(model, resolve_ocr_reasoning_effort())
    if reasoning_effort is not None:
        payload["reasoning_effort"] = reasoning_effort

    headers = {
        "Authorization": f"Bearer {api_key}",
        "Content-Type": "application/json",
    }

    try:
        response = requests.post(url, headers=headers, json=payload, timeout=180)
    except requests.RequestException as exc:
        raise RuntimeError(f"OpenAI OCR request failed for page {page_number}: {exc}") from exc

    if (
        response.status_code == 400
        and "reasoning_effort" in payload
        and any(token in response.text.lower() for token in ("reasoning_effort", "reasoning", "unsupported"))
    ):
        payload.pop("reasoning_effort", None)
        try:
            response = requests.post(url, headers=headers, json=payload, timeout=180)
        except requests.RequestException as exc:
            raise RuntimeError(f"OpenAI OCR retry failed for page {page_number}: {exc}") from exc

    if not response.ok:
        raise RuntimeError(
            f"OpenAI OCR returned HTTP {response.status_code} for page {page_number}: "
            f"{response.text.strip()[:500]}"
        )

    try:
        data = response.json()
    except ValueError as exc:
        raise RuntimeError(
            f"OpenAI OCR returned invalid HTTP JSON for page {page_number}: {response.text[:500]}"
        ) from exc

    choices = data.get("choices")
    if not isinstance(choices, list) or not choices:
        raise RuntimeError(f"OpenAI OCR returned no choices for page {page_number}: {data}")

    message = choices[0].get("message", {})
    content = message.get("content")
    if isinstance(content, list):
        text_parts = [
            part.get("text", "")
            for part in content
            if isinstance(part, dict) and isinstance(part.get("text"), str)
        ]
        raw_text = "".join(text_parts).strip()
    elif isinstance(content, str):
        raw_text = content.strip()
    else:
        raw_text = ""

    if not raw_text:
        raise RuntimeError(f"OpenAI OCR returned empty content for page {page_number}.")

    return parse_cloud_vlm_json_response(raw_text, "openai", page_number)


def is_page_blank_locally(
    page_image_bytes: bytes,
    white_threshold: int = CLOUD_VISUAL_WHITE_THRESHOLD,
    min_ink_ratio: float = 0.0003,
) -> bool:
    """
    Detect blank or near-blank pages locally so empty pages are skipped before
    both local Ollama OCR and external cloud OCR uploads.
    """
    try:
        from PIL import Image
    except ImportError:
        return False

    try:
        with Image.open(io.BytesIO(page_image_bytes)) as raw_image:
            width, height = raw_image.size
            if width <= 0 or height <= 0:
                return True
            gray = raw_image.convert("L")
            non_white_mask = gray.point(lambda pixel: 255 if pixel < white_threshold else 0)
            if non_white_mask.getbbox() is None:
                return True
            non_white_pixels = non_white_mask.histogram()[255]
            return (non_white_pixels / float(width * height)) < min_ink_ratio
    except Exception:
        return False


def detect_blank_note_pages(
    note_file: Path | None,
    expected_page_count: int | None = None,
    white_threshold: int = CLOUD_VISUAL_WHITE_THRESHOLD,
    min_ink_pixels: int = 32,
) -> set[int]:
    """
    Detect blank pages in a Supernote `.note` file by rendering only the
    foreground stroke/text layers (`BGLAYER` hidden) via `supernotelib`.

    This reliably catches blank pages that use ruled, grid, or custom templates
    whose background lines would otherwise look like non-white ink in the
    flattened PDF. Returns a set of 1-based blank page numbers, or `set()` on any
    unsupported/non-note input or decode failure so callers safely fall back to
    rendered-PDF pixel checks.
    """
    if note_file is None or note_file.suffix.lower() != ".note" or not note_file.exists():
        return set()

    try:
        import supernotelib
        from supernotelib import converter as sn_converter
        from PIL import Image
    except ImportError:
        return set()

    blank_pages: set[int] = set()
    try:
        notebook = supernotelib.load_notebook(str(note_file), policy="loose")
        total_pages = notebook.get_total_pages()
        if expected_page_count is not None and total_pages != expected_page_count:
            return set()

        image_converter = sn_converter.ImageConverter(notebook)
        vo_no_bg = sn_converter.build_visibility_overlay(
            background=sn_converter.VisibilityOverlay.INVISIBLE
        )

        for page_index in range(total_pages):
            page = notebook.get_page(page_index)
            if not page.is_layer_supported():
                continue
            rgba_image = image_converter.convert(page_index, visibility_overlay=vo_no_bg).convert("RGBA")
            alpha_channel = rgba_image.getchannel("A")
            if alpha_channel.getbbox() is None:
                blank_pages.add(page_index + 1)
                continue

            white_bg = Image.new("RGB", rgba_image.size, (255, 255, 255))
            white_bg.paste(rgba_image, mask=alpha_channel)
            gray = white_bg.convert("L")
            non_white_mask = gray.point(lambda pixel: 255 if pixel < white_threshold else 0)
            if (
                non_white_mask.getbbox() is None
                or non_white_mask.histogram()[255] < min_ink_pixels
            ):
                blank_pages.add(page_index + 1)
    except Exception:
        return set()

    return blank_pages


def detect_blank_pdf_pages(pdf_file: Path, page_numbers: list[int]) -> set[int]:
    """
    Render the requested 1-based PDF pages locally and return the subset that
    pass `is_page_blank_locally()`.
    """
    if not page_numbers:
        return set()

    try:
        import fitz  # PyMuPDF
    except ImportError:
        return set()

    blank_pages: set[int] = set()
    try:
        document = fitz.open(pdf_file)
    except Exception:
        return set()

    try:
        total_pages = len(document)
        for page_number in sorted(set(page_numbers)):
            if page_number < 1 or page_number > total_pages:
                continue
            pixmap = render_ollama_page_pixmap(document[page_number - 1], dpi=PAGE_HASH_DPI)
            if is_page_blank_locally(pixmap.tobytes("png")):
                blank_pages.add(page_number)
    except Exception:
        return set()
    finally:
        document.close()

    return blank_pages


def prepare_cloud_upload_image_bytes(
    page_image_bytes: bytes,
    max_long_edge_px: int | None = None,
) -> bytes:
    """
    Re-encode a rendered page bitmap into a clean, metadata-free PNG (no EXIF,
    no text chunks, no file paths) and cap the longest edge to minimize uploaded data.
    """
    try:
        from PIL import Image
    except ImportError:
        return page_image_bytes

    cap = CLOUD_OCR_MAX_IMAGE_EDGE_PX if max_long_edge_px is None else int(max_long_edge_px)
    try:
        with Image.open(io.BytesIO(page_image_bytes)) as raw_image:
            rgb = raw_image.convert("RGB")
            width, height = rgb.size
            long_edge = max(width, height)
            if cap > 0 and long_edge > cap:
                scale = cap / float(long_edge)
                new_size = (max(1, int(round(width * scale))), max(1, int(round(height * scale))))
                rgb = rgb.resize(new_size, Image.Resampling.LANCZOS)
            out = io.BytesIO()
            rgb.save(out, format="PNG", optimize=True)
            return out.getvalue()
    except Exception:
        return page_image_bytes


def call_cloud_vlm_ocr_page(
    provider: str,
    page_image_bytes: bytes,
    page_number: int,
    model: str,
    api_key: str,
) -> tuple[str, list[dict]]:
    selected = provider.strip().lower()
    if selected == "gemini":
        return call_gemini_ocr_page(page_image_bytes, page_number, model, api_key)
    if selected == "claude":
        return call_claude_ocr_page(page_image_bytes, page_number, model, api_key)
    if selected == "openai":
        return call_openai_ocr_page(page_image_bytes, page_number, model, api_key)
    raise RuntimeError(f"Unsupported cloud OCR provider '{provider}'.")


def cloud_vlm_ocr_selected_pdf_pages(
    pdf_file: Path,
    page_numbers: list[int],
    provider: str,
    extracted_visual_dir: Path,
    obsidian_image_folder: str,
    existing_page_transcriptions: list[str] | None = None,
    edit_regions_by_page: dict[int, list[dict]] | None = None,
    blank_pages: set[int] | None = None,
) -> tuple[dict[int, str], dict[int, list[str]]]:
    if not page_numbers:
        return {}, {}

    selected_provider = provider.strip().lower()
    api_key = require_cloud_api_key(selected_provider)
    model = resolve_cloud_ocr_model(selected_provider)

    try:
        import fitz  # PyMuPDF
    except ImportError as exc:
        raise RuntimeError(
            f"{selected_provider} OCR requires PyMuPDF. Install it in the active Supsidian Python environment."
        ) from exc

    render_scale = PAGE_HASH_DPI / 72
    selected_pages = sorted(set(page_numbers))
    known_blank_pages = set(blank_pages or ())
    page_transcriptions: dict[int, str] = {}
    page_assets: dict[int, list[str]] = {}

    try:
        document = fitz.open(pdf_file)
    except Exception as exc:
        raise RuntimeError(f"Could not open PDF for {selected_provider} OCR: {pdf_file}: {exc}") from exc

    try:
        if len(document) == 0:
            raise RuntimeError(f"PDF has no pages for {selected_provider} OCR: {pdf_file}")
        invalid_pages = [
            page_number
            for page_number in selected_pages
            if page_number < 1 or page_number > len(document)
        ]
        if invalid_pages:
            raise RuntimeError(
                f"Invalid {selected_provider} OCR page number(s) for {pdf_file}: {invalid_pages}"
            )

        changed_index = 0
        for page_number, page in enumerate(document, start=1):
            if page_number not in selected_pages:
                continue

            changed_index += 1
            progress_event(
                "ocr",
                provider=selected_provider,
                model=model,
                page=page_number,
                total_pages=len(document),
                changed_index=changed_index,
                changed_count=len(selected_pages),
            )
            pixmap = page.get_pixmap(
                matrix=fitz.Matrix(render_scale, render_scale),
                alpha=PAGE_HASH_ALPHA,
            )
            page_image_bytes = pixmap.tobytes("png")
            page_regions = (edit_regions_by_page or {}).get(page_number, [])
            ocr_input_bytes = (
                mask_page_image_bytes_for_ocr(page_image_bytes, page_regions)
                if page_regions
                else page_image_bytes
            )

            if CLOUD_SKIP_BLANK_PAGES_LOCALLY and (
                page_number in known_blank_pages or is_page_blank_locally(ocr_input_bytes)
            ):
                reason = " (no strokes on note layer)" if page_number in known_blank_pages else ""
                log(
                    f"Cloud OCR privacy optimization: skipped blank page {page_number} locally "
                    f"without external upload{reason}"
                )
                remove_stale_page_visual_files(
                    extracted_visual_dir,
                    page_number,
                    existing_page_transcriptions or [],
                )
                if page_regions:
                    manual_embeds, manual_assets = extract_manual_image_regions_for_page(
                        page_image_bytes,
                        page_regions,
                        page_number,
                        extracted_visual_dir,
                        obsidian_image_folder,
                    )
                    page_transcriptions[page_number] = append_extracted_visuals("", manual_embeds) if manual_embeds else ""
                    page_assets[page_number] = manual_assets
                else:
                    page_transcriptions[page_number] = ""
                    page_assets[page_number] = []
                continue

            upload_image_bytes = prepare_cloud_upload_image_bytes(ocr_input_bytes)
            raw_markdown, visuals = call_cloud_vlm_ocr_page(
                selected_provider,
                upload_image_bytes,
                page_number,
                model,
                api_key,
            )
            remove_stale_page_visual_files(
                extracted_visual_dir,
                page_number,
                existing_page_transcriptions or [],
            )
            if page_regions:
                # Strip any leftover placeholder tokens if the model emitted any on a manually edited page
                cleaned_md = re.sub(r"\[\[VISUAL_\d+\]\]", "", raw_markdown).strip()
                manual_embeds, saved_assets = extract_manual_image_regions_for_page(
                    page_image_bytes,
                    page_regions,
                    page_number,
                    extracted_visual_dir,
                    obsidian_image_folder,
                )
                page_markdown = (
                    insert_manual_images_by_vertical_position(cleaned_md, page_regions, manual_embeds)
                    if manual_embeds
                    else cleaned_md
                )
            else:
                page_markdown, saved_assets = apply_cloud_visuals_to_page_markdown(
                    raw_markdown,
                    page_image_bytes,
                    visuals,
                    page_number,
                    extracted_visual_dir,
                    obsidian_image_folder,
                )
            page_transcriptions[page_number] = page_markdown
            page_assets[page_number] = saved_assets
    finally:
        document.close()

    return page_transcriptions, page_assets


def cloud_vlm_ocr_pdf(
    pdf_file: Path,
    image_dir: Path,
    obsidian_image_folder: str,
    note_file: Path | None = None,
    provider: str | None = None,
) -> str:
    selected_provider = (provider or OCR_PROVIDER).strip().lower()
    model = resolve_cloud_ocr_model(selected_provider)
    extracted_visual_dir = image_dir / "extracted_visuals"

    log(f"Starting {selected_provider} cloud OCR ({model}): {pdf_file}")

    if note_file is not None:
        base_page_hashes = render_pdf_page_hashes(pdf_file)
        current_page_hashes, edit_regions_by_page = effective_page_hashes_with_edit_regions(
            base_page_hashes,
            note_file,
        )
        cache = load_page_cache(note_file) or {}
        cached_pages = cache.get("pages", [])
        if not isinstance(cached_pages, list):
            cached_pages = []
        cached_fingerprint = cache.get("ocr_fingerprint")
        cached_fingerprint = cached_fingerprint if isinstance(cached_fingerprint, str) else None

        fingerprint = ocr_settings_fingerprint(selected_provider)
        md_file = resolve_note_markdown_path(note_file)
        preamble, existing_md_pages = parse_existing_markdown_note(md_file)

        if cached_fingerprint and cached_fingerprint != fingerprint:
            log(f"{selected_provider} page cache invalidated due to OCR settings fingerprint change")

        reconciliation = reconcile_page_cache(
            current_page_hashes,
            cached_pages,
            fingerprint,
            cached_fingerprint=cached_fingerprint,
        )
        pages_to_ocr = reconciliation["changed_pages"]

        reused_page_texts = [
            ordered_page["markdown"] or ""
            for ordered_page in reconciliation["ordered_pages"]
        ]
        if pages_to_ocr:
            blank_note_pages = (
                detect_blank_note_pages(note_file, expected_page_count=len(current_page_hashes))
                if CLOUD_SKIP_BLANK_PAGES_LOCALLY
                else set()
            )
            cloud_kwargs: dict[str, object] = {
                "existing_page_transcriptions": reused_page_texts,
            }
            if edit_regions_by_page:
                cloud_kwargs["edit_regions_by_page"] = edit_regions_by_page
            if blank_note_pages:
                cloud_kwargs["blank_pages"] = blank_note_pages
            new_page_markdown, new_page_assets = cloud_vlm_ocr_selected_pdf_pages(
                pdf_file,
                pages_to_ocr,
                selected_provider,
                extracted_visual_dir,
                obsidian_image_folder,
                **cloud_kwargs,
            )
        else:
            new_page_markdown, new_page_assets = ({}, {})

        page_transcriptions: list[str] = []
        updated_pages: list[dict] = []
        updated_at = utc_now_iso()

        for ordered_page in reconciliation["ordered_pages"]:
            page_number = ordered_page["page_number"]
            if ordered_page["reused"]:
                same_position_hash = (
                    page_number - 1 < len(cached_pages)
                    and isinstance(cached_pages[page_number - 1], dict)
                    and cached_pages[page_number - 1].get("page_hash") == ordered_page["page_hash"]
                )
                if (
                    existing_md_pages
                    and same_position_hash
                    and page_number in existing_md_pages
                ):
                    markdown = existing_md_pages[page_number]
                else:
                    markdown = ordered_page["markdown"]
                cached_assets = (
                    cached_pages[page_number - 1].get("assets", [])
                    if same_position_hash and isinstance(cached_pages[page_number - 1].get("assets"), list)
                    else []
                )
                assets = list(cached_assets)
            else:
                if page_number not in new_page_markdown:
                    raise RuntimeError(
                        f"{selected_provider} did not return OCR text for changed page {page_number}"
                    )
                markdown = convert_html_tables(new_page_markdown[page_number], forgiving=True)[0]
                markdown = convert_hash_lines_to_tasks(markdown)
                assets = new_page_assets.get(page_number, [])

            page_transcriptions.append(markdown)
            updated_pages.append(
                {
                    "page_number": page_number,
                    "page_hash": ordered_page["page_hash"],
                    "markdown": markdown,
                    "assets": assets,
                    "updated_at": updated_at,
                }
            )

        remove_unreferenced_extracted_visual_files(
            extracted_visual_dir,
            page_transcriptions,
        )

        note_page_fingerprints = compute_note_page_fingerprints(note_file)
        cache_data = {
            "schema_version": PAGE_CACHE_SCHEMA_VERSION,
            "note_path": str(note_file.expanduser().resolve()),
            "note_cache_id": note_page_cache_id(note_file),
            "ocr_fingerprint": fingerprint,
            "provider": selected_provider,
            "model": model,
            "visual_extraction": CLOUD_VISUAL_EXTRACTION_VERSION,
            "note_page_fingerprint_version": NOTE_PAGE_FINGERPRINT_VERSION,
            "note_page_fingerprints": note_page_fingerprints,
            "updated_at": updated_at,
            "pages": updated_pages,
            "last_run": {
                "page_count": len(current_page_hashes),
                "changed_pages": pages_to_ocr,
                "reused_pages_count": reconciliation["reused_pages_count"],
                "pages_to_ocr_count": reconciliation["pages_to_ocr_count"],
                "deleted_pages_count": reconciliation["deleted_pages_count"],
            },
        }
        save_page_cache(note_file, cache_data)

        log(
            f"{selected_provider} page cache: "
            f"reused {reconciliation['reused_pages_count']} page(s), "
            f"OCRed {reconciliation['pages_to_ocr_count']} page(s), "
            f"changed pages: {pages_to_ocr}"
        )
        log(f"{selected_provider} cloud OCR finished: {pdf_file}")
        return format_ocr_pages(page_transcriptions, preamble=preamble)

    try:
        import fitz  # PyMuPDF
    except ImportError as exc:
        raise RuntimeError(
            f"{selected_provider} OCR requires PyMuPDF. Install it in the active Supsidian Python environment."
        ) from exc

    try:
        document = fitz.open(pdf_file)
    except Exception as exc:
        raise RuntimeError(f"Could not open PDF for {selected_provider} OCR: {pdf_file}: {exc}") from exc

    try:
        page_numbers = list(range(1, len(document) + 1))
    finally:
        document.close()

    page_markdown_map, _ = cloud_vlm_ocr_selected_pdf_pages(
        pdf_file,
        page_numbers,
        selected_provider,
        extracted_visual_dir,
        obsidian_image_folder,
    )
    page_transcriptions = [
        convert_html_tables(page_markdown_map[page_number], forgiving=True)[0]
        for page_number in page_numbers
    ]
    remove_unreferenced_extracted_visual_files(
        extracted_visual_dir,
        page_transcriptions,
    )
    log(f"{selected_provider} cloud OCR finished: {pdf_file}")
    return format_ocr_pages(page_transcriptions)


def is_ocr_disabled(provider: str | None = None) -> bool:
    if not bool(config.get("ocr_enabled", True)):
        return True
    selected = (provider if provider is not None else OCR_PROVIDER).strip().lower()
    return selected in DISABLED_OCR_PROVIDERS


OCR_BY_HEADER_LINE_PATTERN = re.compile(r"^OCR by:\s*.*$", re.IGNORECASE)


def format_ocr_provider_header_label(provider: str | None = None) -> str:
    selected = (provider if provider is not None else OCR_PROVIDER).strip().lower()
    if is_ocr_disabled(selected):
        return "None (PDF Only)"
    if selected == "mistral":
        return "Mistral Cloud OCR (mistral-ocr-latest)"
    if selected == "gemini":
        return f"Google Gemini ({resolve_cloud_ocr_model('gemini')})"
    if selected == "claude":
        return f"Anthropic Claude ({resolve_cloud_ocr_model('claude')})"
    if selected == "openai":
        return f"OpenAI ({resolve_cloud_ocr_model('openai')})"
    if selected == "local_ollama":
        return f"Local Ollama ({LOCAL_OLLAMA_MODEL})"
    if selected == "hybrid_marker_olmocr":
        return f"Local Ollama + Visuals ({LOCAL_OLLAMA_MODEL})"
    return selected or "Unknown"


def prepend_ocr_by_header(markdown_text: str, provider: str | None = None) -> str:
    header_line = f"OCR by: {format_ocr_provider_header_label(provider)}"
    lines = markdown_text.splitlines()
    while lines and (not lines[0].strip() or OCR_BY_HEADER_LINE_PATTERN.match(lines[0].strip())):
        lines.pop(0)
    remaining = "\n".join(lines).strip()
    if not remaining:
        return f"{header_line}\n"
    return f"{header_line}\n\n{remaining}\n"


def build_no_ocr_markdown(
    note_file: Path,
    name: str,
    pdf_file: Path,
    obsidian_image_folder: str | None = None,
) -> str:
    if obsidian_image_folder is not None:
        attachment_path = (
            f"{obsidian_image_folder}/{pdf_file.name}"
            if obsidian_image_folder
            else pdf_file.name
        )
    else:
        attachment_path = (
            f"{ACTIVE_ATTACHMENT_FOLDER}/{name}/{pdf_file.name}"
            if ACTIVE_ATTACHMENT_FOLDER
            else pdf_file.name
        )
    return (
        "---\n"
        f'title: "{name}"\n'
        f'source_note: "{note_file.name}"\n'
        f'pdf_attachment: "{attachment_path}"\n'
        "ocr: false\n"
        "---\n\n"
        f"OCR by: {format_ocr_provider_header_label('none')}\n\n"
        f"![[{pdf_file.name}]]\n"
    )


def ocr_pdf(pdf_file: Path, image_dir: Path, obsidian_image_folder: str) -> str:
    provider = OCR_PROVIDER

    if is_ocr_disabled(provider):
        return ""
    if provider == "mistral":
        return mistral_ocr_pdf(pdf_file, image_dir, obsidian_image_folder)
    if provider in CLOUD_VLM_OCR_PROVIDERS:
        return cloud_vlm_ocr_pdf(
            pdf_file,
            image_dir,
            obsidian_image_folder,
            provider=provider,
        )
    if provider == "local_ollama":
        return local_ollama_ocr_pdf(pdf_file, image_dir, obsidian_image_folder)
    if provider == "hybrid_marker_olmocr":
        return hybrid_marker_olmocr_pdf(pdf_file, image_dir, obsidian_image_folder)

    raise RuntimeError(
        f"Unsupported OCR provider '{provider}'. Supported providers: "
        f"{', '.join(SUPPORTED_OCR_PROVIDERS)}."
    )


# ------------------------------------------------------------
# TASK CONVERSION
# ------------------------------------------------------------

def convert_hash_lines_to_tasks(ocr_text: str) -> str:
    """
    Convert handwritten task marker lines directly inside the OCR text.

    Example:
    #call my mum
    # be proud

    becomes:
    - [ ] #task call my mum
    - [ ] #task be proud
    """
    converted_lines = []

    for line in ocr_text.splitlines():
        clean = line.strip()

        if not clean:
            converted_lines.append(line)
            continue

        if clean.startswith("## Page"):
            converted_lines.append(line)
            continue

        if OBSIDIAN_IMAGE_EMBED_PATTERN.fullmatch(clean):
            converted_lines.append(line)
            continue

        if GENERATED_VISUAL_HEADING_PATTERN.match(clean):
            continue

        if GENERATED_VISUAL_DESCRIPTION_PATTERN.match(clean):
            continue

        if re.match(r"^#{2,6}\s+", clean):
            converted_lines.append(line)
            continue

        if clean == "---":
            converted_lines.append(line)
            continue

        if TASK_MARKER and clean.startswith(TASK_MARKER) and should_run_hash_task_conversion():
            task_text = clean[len(TASK_MARKER):].strip()

            if task_text:
                converted_lines.append(f"- [ ] {TASK_TAG} {task_text}")
            else:
                converted_lines.append(line)

            continue

        converted_lines.append(line)

    return "\n".join(converted_lines)


# ------------------------------------------------------------
# PROCESSING
# ------------------------------------------------------------

def _sync_staged_attachments(staged_dir: Path, destination_dir: Path) -> None:
    destination_dir.mkdir(parents=True, exist_ok=True)

    for source_path in sorted(staged_dir.rglob("*")):
        relative = source_path.relative_to(staged_dir)
        target_path = destination_dir / relative
        if source_path.is_dir():
            target_path.mkdir(parents=True, exist_ok=True)
        elif source_path.is_file():
            replace_file_atomically(source_path, target_path)

    staged_extracted_dir = staged_dir / "extracted_visuals"
    dest_extracted_dir = destination_dir / "extracted_visuals"
    if dest_extracted_dir.exists():
        staged_names = (
            {path.name for path in staged_extracted_dir.iterdir() if path.is_file()}
            if staged_extracted_dir.exists()
            else set()
        )
        for existing in list(dest_extracted_dir.iterdir()):
            if existing.is_file() and existing.name not in staged_names:
                existing.unlink(missing_ok=True)


def process_note(note_file: Path) -> None:
    name = safe_name(note_file)

    md_file = resolve_note_markdown_path(note_file)
    md_file.parent.mkdir(parents=True, exist_ok=True)
    note_attachment_dir, obsidian_image_folder = resolve_note_attachment_targets(note_file, name)
    note_attachment_dir.mkdir(parents=True, exist_ok=True)
    pdf_file = note_attachment_dir / f"{name}.pdf"

    log(f"Processing note: {note_file}")
    progress_event("processing", note=str(note_file), note_name=name)

    started_local_ollama_ocr = False

    try:
        with tempfile.TemporaryDirectory(prefix="supsidian-stage-") as stage_root:
            staged_attachment_dir = Path(stage_root) / name
            staged_attachment_dir.mkdir(parents=True, exist_ok=True)
            staged_pdf_file = staged_attachment_dir / f"{name}.pdf"

            existing_visuals_dir = note_attachment_dir / "extracted_visuals"
            if existing_visuals_dir.is_dir():
                shutil.copytree(
                    existing_visuals_dir,
                    staged_attachment_dir / "extracted_visuals",
                    dirs_exist_ok=True,
                )

            progress_event("converting", note=str(note_file), note_name=name)
            convert_note_to_pdf(note_file, staged_pdf_file)

            if is_ocr_disabled():
                _sync_staged_attachments(staged_attachment_dir, note_attachment_dir)
                if md_file.exists() and md_file.read_text(encoding="utf-8", errors="replace").strip():
                    log(f"Preserved existing Markdown note (OCR disabled): {md_file}")
                else:
                    progress_event("writing_markdown", note=str(note_file), note_name=name)
                    final_markdown = build_no_ocr_markdown(
                        note_file,
                        name,
                        pdf_file,
                        obsidian_image_folder=obsidian_image_folder,
                    )
                    write_text_atomically(md_file, final_markdown)
                    log(f"Markdown written: {md_file}")
                progress_event("done", note=str(note_file), note_name=name)
            else:
                progress_event(
                    "ocr_start",
                    note=str(note_file),
                    note_name=name,
                    provider=OCR_PROVIDER,
                )
                if OCR_PROVIDER == "local_ollama":
                    started_local_ollama_ocr = True
                    ocr_markdown = local_ollama_ocr_pdf_incremental(
                        staged_pdf_file,
                        staged_attachment_dir,
                        obsidian_image_folder,
                        note_file,
                    )
                elif OCR_PROVIDER == "hybrid_marker_olmocr":
                    started_local_ollama_ocr = True
                    ocr_markdown = hybrid_marker_olmocr_pdf(
                        staged_pdf_file,
                        staged_attachment_dir,
                        obsidian_image_folder,
                        note_file,
                    )
                elif OCR_PROVIDER in CLOUD_VLM_OCR_PROVIDERS:
                    ocr_markdown = cloud_vlm_ocr_pdf(
                        staged_pdf_file,
                        staged_attachment_dir,
                        obsidian_image_folder,
                        note_file=note_file,
                        provider=OCR_PROVIDER,
                    )
                else:
                    ocr_markdown = ocr_pdf(
                        staged_pdf_file,
                        staged_attachment_dir,
                        obsidian_image_folder,
                    )
                    ocr_markdown = convert_hash_lines_to_tasks(ocr_markdown)

                progress_event("writing_markdown", note=str(note_file), note_name=name)

                ocr_markdown_with_header = prepend_ocr_by_header(ocr_markdown, OCR_PROVIDER).rstrip()
                final_markdown = f"""{ocr_markdown_with_header}

---

## Original PDF

![[{obsidian_image_folder}/{name}.pdf]]
"""

                _sync_staged_attachments(staged_attachment_dir, note_attachment_dir)
                write_text_atomically(md_file, final_markdown)
                log(f"Markdown written: {md_file}")
                progress_event("done", note=str(note_file), note_name=name)

    finally:
        if started_local_ollama_ocr:
            if _BATCH_OLLAMA_UNLOAD_DEFERRED and OCR_PROVIDER == "local_ollama":
                globals()["_BATCH_OLLAMA_USED"] = True
            else:
                unload_local_ollama_model_after_note()

    log(f"Done: {md_file}")


def pdf_has_native_annotations(pdf_path: Path) -> bool:
    try:
        import fitz  # PyMuPDF
    except ImportError:
        return False

    try:
        doc = fitz.open(pdf_path)
    except Exception:
        return False

    try:
        return any(page.first_annot is not None for page in doc)
    finally:
        doc.close()


def discover_syncable_files_in_source(source_dir: Path) -> list[Path]:
    """
    Discover all syncable files in `source_dir`:
    - `*.note` files
    - `*.pdf` files (including those paired with `<name>.pdf.mark` / `<name>.mark`)
    - standalone `*.mark` files when the companion `.pdf` has not been downloaded locally yet
    """
    discovered: dict[str, Path] = {}
    for note_file in sorted(source_dir.rglob("*.note")):
        discovered[str(note_file)] = note_file

    for mark_file in sorted(source_dir.rglob("*.mark")):
        pdf_path, _ = resolve_annotated_pdf_pair(mark_file)
        if pdf_path.is_file():
            discovered[str(pdf_path)] = pdf_path
        else:
            discovered[str(mark_file)] = mark_file

    for pdf_file in sorted(source_dir.rglob("*.pdf")):
        key = str(pdf_file)
        if key not in discovered:
            discovered[key] = pdf_file

    return sorted(discovered.values())


def _normalize_note_file_filters(
    note_file_filter: str | list[str] | tuple[str, ...] | None,
) -> list[str]:
    if note_file_filter is None:
        return []
    raw_items = (
        [note_file_filter]
        if isinstance(note_file_filter, str)
        else list(note_file_filter)
    )
    normalized: list[str] = []
    seen: set[str] = set()
    for item in raw_items:
        cleaned = str(item).strip()
        if cleaned and cleaned not in seen:
            seen.add(cleaned)
            normalized.append(cleaned)
    return normalized


def _select_single_note_file_in_source(
    source_dir: Path,
    all_notes: list[Path],
    raw_filter: str,
) -> list[Path]:
    raw_target = raw_filter.strip()
    if not raw_target:
        return []

    candidate_raw_path = Path(raw_target).expanduser()
    is_explicit_path = candidate_raw_path.is_absolute() or "/" in raw_target or "\\" in raw_target
    if not candidate_raw_path.exists():
        if raw_target.lower().endswith(".pdf.mark"):
            raw_target = raw_target[:-5]
        elif raw_target.lower().endswith(".mark"):
            raw_target = raw_target[:-5] + ".pdf"
    elif raw_target.lower().endswith(".mark"):
        pdf_candidate, _ = resolve_annotated_pdf_pair(candidate_raw_path)
        if pdf_candidate.exists():
            raw_target = str(pdf_candidate)

    target = raw_target
    target_folded = target.casefold()
    resolved_target: Path | None = None
    try:
        resolved_target = Path(target).expanduser().resolve()
    except OSError:
        resolved_target = None

    notes_pool = list(all_notes)
    # If the user explicitly passed a .pdf path inside source_dir via --file, allow it even without .mark
    if resolved_target is not None and resolved_target.is_file() and resolved_target.suffix.lower() == ".pdf":
        if is_path_inside(resolved_target, source_dir) and resolved_target not in notes_pool:
            notes_pool = sorted([*notes_pool, resolved_target])

    exact_matches: list[Path] = []
    for note_file in notes_pool:
        if resolved_target is not None:
            try:
                if note_file.resolve() == resolved_target:
                    exact_matches.append(note_file)
                    continue
            except OSError:
                pass
        try:
            rel_path = str(note_file.relative_to(source_dir))
            if rel_path == target or rel_path.casefold() == target_folded:
                exact_matches.append(note_file)
                continue
        except ValueError:
            pass
    if exact_matches:
        return exact_matches

    if is_explicit_path:
        return []

    return [
        note_file
        for note_file in notes_pool
        if note_file.name.casefold() == target_folded
        or note_file.stem.casefold() == target_folded
    ]


def select_note_files_in_source(
    source_dir: Path,
    note_file_filter: str | list[str] | tuple[str, ...] | None = None,
) -> list[Path]:
    all_notes = discover_syncable_files_in_source(source_dir)
    filters = _normalize_note_file_filters(note_file_filter)
    if not filters:
        return all_notes

    selected: list[Path] = []
    seen: set[Path] = set()
    for flt in filters:
        for matched in _select_single_note_file_in_source(source_dir, all_notes, flt):
            if matched not in seen:
                seen.add(matched)
                selected.append(matched)
    return selected


def scan_active_notebook_once(
    note_file_filter: str | list[str] | tuple[str, ...] | None = None,
    batch_progress: dict | None = None,
) -> int:
    """
    Scan the Supernote source folder once (optionally restricted to selected files).
    Returns the number of matching `.note`/`.pdf`/`.mark` files inspected.
    """
    if OPEN_REQUIRES_OBSIDIAN_RUNNING and not is_obsidian_running():
        log("Obsidian is not running. Skipping.")
        return 0

    if not SOURCE_DIR.exists():
        raise SystemExit(f"Source folder not found: {SOURCE_DIR}")

    state = load_state()
    filters = _normalize_note_file_filters(note_file_filter)
    note_files = select_note_files_in_source(SOURCE_DIR, filters if filters else None)
    explicit_file_selection = bool(filters)

    for note_file in note_files:
        key = str(note_file)
        current_signature = note_state_signature(note_file)
        md_file = resolve_note_markdown_path(note_file)

        if not explicit_file_selection and state.get(key) == current_signature and md_file.exists():
            continue

        log(f"Found new or changed note: {note_file}")

        if not is_file_stable(note_file, FILE_STABILITY_WAIT_SECONDS):
            log(f"Skipped unstable file, will try next run: {note_file}")
            continue

        if batch_progress is not None and batch_progress.get("total", 0) > 1:
            batch_progress["index"] = int(batch_progress.get("index", 0)) + 1
            progress_event(
                "batch_file",
                file_index=batch_progress["index"],
                file_count=batch_progress["total"],
                note=str(note_file),
                note_name=safe_name(note_file),
            )

        try:
            stable_signature = note_state_signature(note_file)
            process_note(note_file)
            state[key] = stable_signature
            save_state(state)
        except Exception as exc:
            logging.exception("Error processing %s", note_file)
            log(f"Error processing {note_file}: {exc}")

    return len(note_files)



def select_notebooks(folder_name: str | None = None) -> list[dict]:
    """Return all configured notebooks or filter by a specific folder name/path."""
    if folder_name is None or not str(folder_name).strip():
        return list(NOTEBOOKS)

    target = str(folder_name).strip()
    exact_matches = [
        notebook
        for notebook in NOTEBOOKS
        if str(notebook.get("name", "")).strip() == target
    ]
    if exact_matches:
        return exact_matches

    target_folded = target.casefold()
    folded_matches = [
        notebook
        for notebook in NOTEBOOKS
        if str(notebook.get("name", "")).strip().casefold() == target_folded
        or str(notebook.get("source_dir", "")).strip() == target
        or Path(str(notebook.get("source_dir", "")).strip()).name.casefold() == target_folded
        or str(notebook.get("obsidian_note_folder", "")).strip().casefold() == target_folded
    ]
    if folded_matches:
        return folded_matches

    available = [str(notebook.get("name", "Unnamed notebook")) for notebook in NOTEBOOKS]
    available_text = ", ".join(available) if available else "none configured"
    raise SystemExit(
        f"❌ Configured folder not found: '{target}'. Available folders: {available_text}"
    )


def scan_once(
    folder_name: str | None = None,
    note_file_filter: str | list[str] | tuple[str, ...] | None = None,
) -> None:
    """
    Scan all configured Supernote notebooks (or a single selected folder / selected files) once.
    """
    global _BATCH_OLLAMA_UNLOAD_DEFERRED, _BATCH_OLLAMA_USED
    if OPEN_REQUIRES_OBSIDIAN_RUNNING and not is_obsidian_running():
        log("Obsidian is not running. Skipping.")
        return

    selected_notebooks = select_notebooks(folder_name)
    filters = _normalize_note_file_filters(note_file_filter)
    total_matched_files = 0
    _BATCH_OLLAMA_UNLOAD_DEFERRED = True
    _BATCH_OLLAMA_USED = False
    try:
        if filters:
            matched_notebooks: list[tuple[dict, list[str]]] = []
            matched_filters: set[str] = set()
            total_batch_files = 0

            for notebook in selected_notebooks:
                use_notebook(notebook)
                if not SOURCE_DIR.exists():
                    continue
                notebook_filters: list[str] = []
                notebook_matched_paths: set[Path] = set()
                for flt in filters:
                    hits = select_note_files_in_source(SOURCE_DIR, flt)
                    if hits:
                        matched_filters.add(flt)
                        notebook_filters.append(flt)
                        notebook_matched_paths.update(hits)
                if notebook_filters:
                    matched_notebooks.append((notebook, notebook_filters))
                    total_batch_files += len(notebook_matched_paths)

            unmatched = [flt for flt in filters if flt not in matched_filters]
            if unmatched:
                missing_desc = ", ".join(f"'{item}'" for item in unmatched)
                raise SystemExit(f"❌ Note file not found: {missing_desc}")

            batch_progress = {"index": 0, "total": total_batch_files}
            for index, (notebook, notebook_filters) in enumerate(matched_notebooks, start=1):
                use_notebook(notebook)
                notebook_name = ACTIVE_NOTEBOOK.get("name", "Unnamed notebook")
                log(f"Scanning notebook: {notebook_name}")
                progress_event(
                    "scanning",
                    notebook=notebook_name,
                    notebook_index=index,
                    notebook_count=len(matched_notebooks),
                )
                matched = scan_active_notebook_once(
                    note_file_filter=notebook_filters,
                    batch_progress=batch_progress,
                )
                if isinstance(matched, int):
                    total_matched_files += matched
        else:
            for index, notebook in enumerate(selected_notebooks, start=1):
                use_notebook(notebook)
                notebook_name = ACTIVE_NOTEBOOK.get("name", "Unnamed notebook")
                log(f"Scanning notebook: {notebook_name}")
                progress_event(
                    "scanning",
                    notebook=notebook_name,
                    notebook_index=index,
                    notebook_count=len(selected_notebooks),
                )
                matched = scan_active_notebook_once()
                if isinstance(matched, int):
                    total_matched_files += matched
    finally:
        was_used = _BATCH_OLLAMA_UNLOAD_DEFERRED and _BATCH_OLLAMA_USED
        _BATCH_OLLAMA_UNLOAD_DEFERRED = False
        _BATCH_OLLAMA_USED = False
        if was_used:
            unload_local_ollama_model_after_note()

    if filters and total_matched_files == 0:
        missing_desc = ", ".join(f"'{item}'" for item in filters)
        raise SystemExit(f"❌ Note file not found: {missing_desc}")


# ------------------------------------------------------------
# SETUP
# ------------------------------------------------------------

def ask(prompt: str, default: str = "") -> str:
    """
    Ask the user for input, with an optional default value.
    """
    if default:
        answer = input(f"{prompt}\n[{default}]\n> ").strip()
        return answer or default

    return input(f"{prompt}\n> ").strip()


def ask_bool(prompt: str, default: bool = True) -> bool:
    """
    Ask the user a yes/no question.
    """
    default_text = "Y/n" if default else "y/N"
    answer = input(f"{prompt} [{default_text}]\n> ").strip().lower()

    if not answer:
        return default

    return answer in ("y", "yes", "j", "ja", "true", "1")


def read_raw_config_for_setup() -> dict:
    if not CONFIG_FILE.exists():
        return {}

    try:
        raw_config = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
    except json.JSONDecodeError:
        return {}

    return raw_config if isinstance(raw_config, dict) else {}


def read_existing_config_for_setup() -> dict:
    existing_config = read_raw_config_for_setup()

    config_for_setup = DEFAULT_CONFIG.copy()
    config_for_setup.update(existing_config)
    return config_for_setup


def choose_setup_ocr_provider(config_existed: bool, raw_config: dict) -> str:
    explicit_provider = str(raw_config.get("ocr_provider", "")).strip().lower()

    if explicit_provider in {"local_ollama", "mistral", "hybrid_marker_olmocr"}:
        default_provider = explicit_provider
    elif not config_existed:
        default_provider = "local_ollama"
    else:
        default_provider = "mistral"
        if explicit_provider:
            print(
                f"\nExisting OCR provider '{explicit_provider}' is not selectable in setup. "
                "Choose local_ollama, mistral, or hybrid_marker_olmocr.\n"
            )

    default_choice = {
        "local_ollama": "1",
        "mistral": "2",
        "hybrid_marker_olmocr": "3",
    }[default_provider]

    while True:
        choice = ask(
            "OCR strategy:\n"
            "1. local_ollama — Local Ollama OCR; private/local; requires Ollama, PyMuPDF, and the model\n"
            "2. mistral — Mistral cloud OCR; requires a Mistral API key\n"
            "3. hybrid_marker_olmocr — Experimental: local Ollama OCR + Marker visual extraction\n"
            "Choose OCR strategy (1, 2, or 3)",
            default_choice,
        ).strip().lower()

        if choice in {"1", "local_ollama"}:
            return "local_ollama"
        if choice in {"2", "mistral"}:
            return "mistral"
        if choice in {"3", "hybrid_marker_olmocr", "hybrid"}:
            return "hybrid_marker_olmocr"

        print(
            "Please choose 1 for local_ollama, 2 for mistral, "
            "or 3 for hybrid_marker_olmocr."
        )


def print_local_provider_setup_checks(provider: str, marker_command: str) -> None:
    """Print non-blocking setup checks shared by the local OCR providers."""
    (
        pymupdf_ok,
        pymupdf_detail,
        ollama_ok,
        ollama_detail,
        model_ok,
        model_detail,
    ) = local_ollama_diagnostics()

    if provider == "hybrid_marker_olmocr":
        print("Hybrid Marker + Ollama setup checks (non-blocking):")
    else:
        print("Local Ollama setup checks (non-blocking):")

    print(f"{'✅' if pymupdf_ok else '⚠️'} PyMuPDF — {pymupdf_detail}")
    print(f"{'✅' if ollama_ok else '⚠️'} Ollama — {ollama_detail}")
    print(f"{'✅' if model_ok else '⚠️'} Model '{LOCAL_OLLAMA_MODEL}' — {model_detail}")
    if not model_ok:
        print(f"   Run: ollama pull {LOCAL_OLLAMA_MODEL}")

    if provider == "hybrid_marker_olmocr":
        marker_command_path = shutil.which(marker_command)
        print(f"{'✅' if marker_command_path else '⚠️'} Marker command — {marker_command}")
        print(
            "⚠️ Experimental provider selected. Marker must be installed, and marker_single "
            "must be available to Supsidian’s app/LaunchAgent runtime. If it is not found, "
            "use an absolute hybrid_marker_command path."
        )
        if marker_command_path:
            print(f"   Resolved path: {marker_command_path}")

    print("")


def setup() -> None:
    """
    Interactive setup for user settings.
    Existing files will not be overwritten unless the user confirms.
    """
    APP_SUPPORT_DIR.mkdir(parents=True, exist_ok=True)

    print("\nSupsidian setup\n")
    print(f"Settings folder:\n{APP_SUPPORT_DIR}\n")

    should_update_config = True
    config_existed = CONFIG_FILE.exists()
    selected_ocr_provider = OCR_PROVIDER
    setup_marker_command = HYBRID_MARKER_COMMAND

    if config_existed:
        should_update_config = ask_bool(
            f"Config already exists:\n{CONFIG_FILE}\n\nDo you want to update it interactively?",
            default=True,
        )

    if should_update_config:
        raw_existing_config = read_raw_config_for_setup()
        existing_config = read_existing_config_for_setup()

        print("\nPlease enter your settings.\n")
        print("Tip: You can drag folders/files from Finder into Terminal to paste their path.\n")

        source_dir = ask(
            "Supernote source folder",
            existing_config.get("source_dir", DEFAULT_CONFIG["source_dir"]),
        )

        vault_dir = ask(
            "Obsidian vault folder",
            existing_config.get("vault_dir", DEFAULT_CONFIG["vault_dir"]),
        )

        obsidian_note_folder = ask(
            "Folder inside your Obsidian vault for Markdown notes",
            existing_config.get("obsidian_note_folder", "Supernote"),
        )

        attachment_folder = ask(
            "Folder inside your Obsidian vault for PDFs/images",
            existing_config.get("attachment_folder", "Attachments/Supernote"),
        )

        state_file = ask(
            "Processed state file name",
            existing_config.get("state_file", "processed_notes.json"),
        )

        check_interval_seconds = ask(
            "Check interval in seconds",
            str(existing_config.get("check_interval_seconds", 60)),
        )

        file_stability_wait_seconds = ask(
            "Wait time in seconds to make sure a .note file is stable",
            str(existing_config.get("file_stability_wait_seconds", 10)),
        )

        supernote_tool_path = ask(
            "Path to supernote-tool",
            existing_config.get(
                "supernote_tool_path",
                DEFAULT_CONFIG["supernote_tool_path"],
            ),
        )

        task_marker = ask(
            "Handwritten task marker",
            existing_config.get("task_marker", "#"),
        )

        task_tag = ask(
            "Obsidian task tag",
            existing_config.get("task_tag", "#task"),
        )

        open_requires_obsidian_running = ask_bool(
            "Should syncing only run when Obsidian is open?",
            bool(existing_config.get("open_requires_obsidian_running", True)),
        )

        ocr_provider = choose_setup_ocr_provider(config_existed, raw_existing_config)
        selected_ocr_provider = ocr_provider
        local_ollama_url = (
            str(existing_config.get("local_ollama_url", DEFAULT_CONFIG["local_ollama_url"])).strip()
            or DEFAULT_CONFIG["local_ollama_url"]
        )
        local_ollama_model = (
            str(existing_config.get("local_ollama_model", DEFAULT_CONFIG["local_ollama_model"])).strip()
            or DEFAULT_CONFIG["local_ollama_model"]
        )
        local_ollama_num_ctx = positive_int_or_default(
            existing_config.get("local_ollama_num_ctx"),
            DEFAULT_CONFIG["local_ollama_num_ctx"],
        )
        hybrid_marker_command = (
            str(existing_config.get("hybrid_marker_command", DEFAULT_CONFIG["hybrid_marker_command"])).strip()
            or DEFAULT_CONFIG["hybrid_marker_command"]
        )
        if ocr_provider == "hybrid_marker_olmocr":
            print(
                "\nHybrid Marker + Ollama is Experimental. Marker must be installed, and an "
                "absolute marker_single path may be needed when the app/LaunchAgent PATH "
                "cannot find it.\n"
            )
            hybrid_marker_command = ask(
                "Path or command for marker_single",
                hybrid_marker_command,
            ).strip() or hybrid_marker_command
        setup_marker_command = hybrid_marker_command

        new_config = {
            "source_dir": source_dir,
            "vault_dir": vault_dir,
            "obsidian_note_folder": obsidian_note_folder,
            "attachment_folder": attachment_folder,
            "state_file": state_file,
            "check_interval_seconds": int(check_interval_seconds),
            "file_stability_wait_seconds": int(file_stability_wait_seconds),
            "supernote_tool_path": supernote_tool_path,
            "task_marker": task_marker,
            "task_tag": task_tag,
            "open_requires_obsidian_running": open_requires_obsidian_running,
            "ocr_provider": ocr_provider,
            "local_ollama_url": local_ollama_url,
            "local_ollama_model": local_ollama_model,
            "local_ollama_num_ctx": local_ollama_num_ctx,
            "hybrid_marker_command": hybrid_marker_command,
        }

        CONFIG_FILE.write_text(
            json.dumps(new_config, indent=2),
            encoding="utf-8",
        )

        print(f"\n✅ Config written:\n{CONFIG_FILE}\n")
    else:
        print("Keeping existing config.\n")

    if selected_ocr_provider == "mistral":
        if ENV_FILE.exists():
            update_env = ask_bool(
                f".env already exists:\n{ENV_FILE}\n\nDo you want to update your Mistral API key?",
                default=False,
            )
        else:
            update_env = True

        if update_env:
            current_key = os.environ.get("MISTRAL_API_KEY", "")
            default_display = "keep existing key" if current_key else "your_mistral_api_key_here"

            api_key = ask(
                "Mistral API key",
                default_display,
            )

            if api_key == "keep existing key":
                print("Keeping existing Mistral API key.")
            else:
                ENV_FILE.write_text(
                    f"MISTRAL_API_KEY={api_key}\n",
                    encoding="utf-8",
                )
                print(f"✅ .env written:\n{ENV_FILE}\n")
        else:
            print("Keeping existing .env file.\n")
    elif selected_ocr_provider in {"local_ollama", "hybrid_marker_olmocr"}:
        print(
            f"Mistral API key is not required for {selected_ocr_provider}. "
            "Leaving .env unchanged.\n"
        )
        print_local_provider_setup_checks(selected_ocr_provider, setup_marker_command)
    else:
        print(
            f"Mistral API key is not required for OCR provider '{selected_ocr_provider}'. "
            "Leaving .env unchanged.\n"
        )

    print("Setup complete.")
    print("")
    print("Next steps:")
    print("1. Run diagnostics:")
    print("   supernote-obsidian-sync --diagnose")
    print("2. Run one sync:")
    print("   supernote-obsidian-sync --once")
    print("")



# ------------------------------------------------------------
# LAUNCHAGENT CONTROL
# ------------------------------------------------------------

def launchctl_domain() -> str:
    return f"gui/{os.getuid()}"


def launchctl_service() -> str:
    return f"{launchctl_domain()}/{LAUNCH_AGENT_LABEL}"


def run_launchctl(arguments: list[str]) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["launchctl", *arguments],
        text=True,
        capture_output=True,
        check=False,
    )


def is_agent_loaded() -> bool:
    result = run_launchctl(["print", launchctl_service()])
    return result.returncode == 0


def launch_agent_plist() -> str:
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
"http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
  <dict>
    <key>Label</key>
    <string>{LAUNCH_AGENT_LABEL}</string>

    <key>ProgramArguments</key>
    <array>
      <string>{HOMEBREW_CLI_PATH}</string>
    </array>

    <key>RunAtLoad</key>
    <true/>

    <key>KeepAlive</key>
    <true/>

    <key>StandardOutPath</key>
    <string>{LAUNCH_AGENT_OUT_LOG}</string>

    <key>StandardErrorPath</key>
    <string>{LAUNCH_AGENT_ERR_LOG}</string>
  </dict>
</plist>
"""


def install_agent() -> None:
    APP_SUPPORT_DIR.mkdir(parents=True, exist_ok=True)
    LAUNCH_AGENTS_DIR.mkdir(parents=True, exist_ok=True)

    LAUNCH_AGENT_FILE.write_text(launch_agent_plist(), encoding="utf-8")
    print(f"LaunchAgent written:\n{LAUNCH_AGENT_FILE}\n")

    if is_agent_loaded():
        print("LaunchAgent is already loaded. Restarting it.")
        run_launchctl(["bootout", launchctl_domain(), str(LAUNCH_AGENT_FILE)])

    result = run_launchctl(["bootstrap", launchctl_domain(), str(LAUNCH_AGENT_FILE)])

    if result.returncode != 0:
        print("Could not load LaunchAgent.")
        print(result.stderr.strip() or result.stdout.strip())
        raise SystemExit(result.returncode)

    start_agent()
    print("✅ LaunchAgent installed and started.")


def uninstall_agent() -> None:
    if is_agent_loaded():
        result = run_launchctl(["bootout", launchctl_domain(), str(LAUNCH_AGENT_FILE)])

        if result.returncode != 0:
            print("Could not stop LaunchAgent.")
            print(result.stderr.strip() or result.stdout.strip())
            raise SystemExit(result.returncode)

    if LAUNCH_AGENT_FILE.exists():
        LAUNCH_AGENT_FILE.unlink()
        print(f"Deleted LaunchAgent:\n{LAUNCH_AGENT_FILE}")
    else:
        print("No LaunchAgent file found.")

    print("✅ LaunchAgent uninstalled.")


def start_agent() -> None:
    if not LAUNCH_AGENT_FILE.exists():
        print("LaunchAgent is not installed yet.")
        print("Run:")
        print("  supernote-obsidian-sync --install-agent")
        raise SystemExit(1)

    if not is_agent_loaded():
        result = run_launchctl(["bootstrap", launchctl_domain(), str(LAUNCH_AGENT_FILE)])

        if result.returncode != 0:
            print("Could not load LaunchAgent.")
            print(result.stderr.strip() or result.stdout.strip())
            raise SystemExit(result.returncode)

    result = run_launchctl(["kickstart", "-k", launchctl_service()])

    if result.returncode != 0:
        print("Could not start LaunchAgent.")
        print(result.stderr.strip() or result.stdout.strip())
        raise SystemExit(result.returncode)

    print("✅ LaunchAgent started.")


def stop_agent() -> None:
    if not is_agent_loaded():
        print("LaunchAgent is not running.")
        return

    result = run_launchctl(["bootout", launchctl_domain(), str(LAUNCH_AGENT_FILE)])

    if result.returncode != 0:
        print("Could not stop LaunchAgent.")
        print(result.stderr.strip() or result.stdout.strip())
        raise SystemExit(result.returncode)

    print("✅ LaunchAgent stopped.")


def restart_agent() -> None:
    if is_agent_loaded():
        run_launchctl(["bootout", launchctl_domain(), str(LAUNCH_AGENT_FILE)])

    start_agent()
    print("✅ LaunchAgent restarted.")


def show_agent_status() -> None:
    installed = LAUNCH_AGENT_FILE.exists()
    loaded = is_agent_loaded()

    print("\nSupsidian LaunchAgent status\n")
    print(f"Label:     {LAUNCH_AGENT_LABEL}")
    print(f"Plist:     {LAUNCH_AGENT_FILE}")
    print(f"Installed: {'yes' if installed else 'no'}")
    print(f"Loaded:    {'yes' if loaded else 'no'}")
    print(f"Out log:   {LAUNCH_AGENT_OUT_LOG}")
    print(f"Err log:   {LAUNCH_AGENT_ERR_LOG}")
    print("")

# ------------------------------------------------------------
# CLI COMMANDS
# ------------------------------------------------------------

def local_ollama_tags_url() -> str:
    parsed = urlsplit(LOCAL_OLLAMA_URL)
    if not parsed.scheme or not parsed.netloc:
        raise ValueError(f"Invalid local_ollama_url: {LOCAL_OLLAMA_URL}")
    return urlunsplit((parsed.scheme, parsed.netloc, "/api/tags", "", ""))


def local_ollama_diagnostics() -> tuple[bool, str, bool, str, bool, str]:
    try:
        import fitz  # PyMuPDF  # noqa: F401
        pymupdf_ok = True
        pymupdf_detail = "available"
    except ImportError:
        pymupdf_ok = False
        pymupdf_detail = "missing; install PyMuPDF in the active Supsidian Python environment"

    try:
        tags_url = local_ollama_tags_url()
        response = requests.get(tags_url, timeout=5)
        response.raise_for_status()
        response_data = response.json()
    except (ValueError, requests.RequestException) as exc:
        return (
            pymupdf_ok,
            pymupdf_detail,
            False,
            f"unreachable: {exc}",
            False,
            f"cannot check while Ollama is unreachable; run: ollama pull {LOCAL_OLLAMA_MODEL}",
        )

    if not isinstance(response_data, dict):
        return (
            pymupdf_ok,
            pymupdf_detail,
            False,
            f"invalid response from {tags_url}",
            False,
            f"cannot check while Ollama is unreachable; run: ollama pull {LOCAL_OLLAMA_MODEL}",
        )

    model_names = {
        str(model.get("name") or model.get("model") or "")
        for model in response_data.get("models", [])
        if isinstance(model, dict)
    }
    model_available = LOCAL_OLLAMA_MODEL in model_names
    return (
        pymupdf_ok,
        pymupdf_detail,
        True,
        tags_url,
        model_available,
        "available" if model_available else f"missing; run: ollama pull {LOCAL_OLLAMA_MODEL}",
    )

def diagnose() -> None:
    """
    Check whether the local setup looks correct.

    First-time safe:
    - does not show placeholder paths
    - does not check fake Supernote folders
    - explains missing setup clearly
    """
    print("\nSupsidian diagnostics\n")

    checks = []

    def add_check(name: str, ok: bool, detail: str = "") -> None:
        symbol = "✅" if ok else "❌"
        line = f"{symbol} {name}"
        if detail:
            line += f" — {detail}"
        checks.append((ok, line))

    config_exists = CONFIG_FILE.exists()
    env_exists = ENV_FILE.exists()
    api_key_set = bool(os.environ.get("MISTRAL_API_KEY"))
    provider_supported = OCR_PROVIDER in SUPPORTED_OCR_PROVIDERS or is_ocr_disabled()

    raw_vault_cfg = str(config.get("vault_dir", "")).strip()
    vault_configured = (
        config_exists
        and bool(raw_vault_cfg)
        and not is_placeholder_path(raw_vault_cfg)
        and not is_placeholder_path(str(VAULT_DIR))
    )
    vault_exists = vault_configured and VAULT_DIR.exists()

    tool_configured = config_exists and not is_placeholder_path(str(SUPERNOTE_TOOL_PATH))
    tool_exists = tool_configured and SUPERNOTE_TOOL_PATH.exists() and SUPERNOTE_TOOL_PATH.is_file()

    add_check(
        "Settings folder exists",
        APP_SUPPORT_DIR.exists(),
        str(APP_SUPPORT_DIR),
    )

    add_check(
        "Config file exists",
        config_exists,
        str(CONFIG_FILE) if config_exists else "missing",
    )

    add_check(
        ".env file exists",
        env_exists,
        str(ENV_FILE) if env_exists else "missing",
    )

    add_check(
        "OCR provider",
        provider_supported,
        OCR_PROVIDER
        if provider_supported
        else f"unsupported; supported providers: {', '.join(SUPPORTED_OCR_PROVIDERS)}",
    )

    if OCR_PROVIDER == "mistral":
        add_check(
            "MISTRAL_API_KEY is set",
            api_key_set,
            f"loaded from {ENV_FILE}" if api_key_set else "missing",
        )
    else:
        add_check(
            "MISTRAL_API_KEY is set",
            True,
            f"not required for OCR provider '{OCR_PROVIDER}'",
        )

    if OCR_PROVIDER in {"local_ollama", "hybrid_marker_olmocr"}:
        (
            pymupdf_ok,
            pymupdf_detail,
            ollama_ok,
            ollama_detail,
            model_ok,
            model_detail,
        ) = local_ollama_diagnostics()
        add_check("PyMuPDF is available", pymupdf_ok, pymupdf_detail)
        add_check("Ollama is reachable", ollama_ok, ollama_detail)
        add_check(
            f"Ollama model '{LOCAL_OLLAMA_MODEL}' is available",
            model_ok,
            model_detail,
        )
        if is_qwen3_vl_thinking_model(LOCAL_OLLAMA_MODEL):
            add_check(
                "Ollama model uses non-thinking -instruct variant",
                False,
                f"'{LOCAL_OLLAMA_MODEL}' can burn all output tokens in thinking mode; "
                "use 'qwen3-vl:8b-instruct' instead",
            )
        if OCR_PROVIDER == "hybrid_marker_olmocr":
            marker_command_path = shutil.which(HYBRID_MARKER_COMMAND)
            add_check(
                "Marker command is configured",
                bool(HYBRID_MARKER_COMMAND),
                HYBRID_MARKER_COMMAND or "missing",
            )
            add_check(
                "Marker command is available",
                marker_command_path is not None,
                str(marker_command_path)
                if marker_command_path
                else (
                    f"'{HYBRID_MARKER_COMMAND}' not found; install Marker and ensure "
                    "marker_single is on PATH"
                ),
            )
    elif OCR_PROVIDER in CLOUD_VLM_OCR_PROVIDERS:
        cloud_api_key_set = bool(resolve_cloud_api_key(OCR_PROVIDER))
        cloud_env_var = CLOUD_OCR_API_KEY_ENV_VARS[OCR_PROVIDER]
        cloud_config_key = CLOUD_OCR_API_KEY_CONFIG_KEYS[OCR_PROVIDER]
        cloud_model = resolve_cloud_ocr_model(OCR_PROVIDER)
        add_check(
            f"{cloud_env_var} is set",
            cloud_api_key_set,
            f"model '{cloud_model}'"
            if cloud_api_key_set
            else f"missing (set '{cloud_config_key}' in {CONFIG_FILE} or {cloud_env_var})",
        )
        try:
            import fitz  # PyMuPDF  # noqa: F401
            add_check("PyMuPDF is available", True, "available")
        except ImportError:
            add_check(
                "PyMuPDF is available",
                False,
                "missing; install PyMuPDF in the active Supsidian Python environment",
            )
        try:
            from PIL import Image  # noqa: F401
            add_check("Pillow is available", True, "available")
        except ImportError:
            add_check(
                "Pillow is available",
                False,
                "missing; install Pillow in the active Supsidian Python environment",
            )
    elif provider_supported and OCR_PROVIDER != "mistral" and not is_ocr_disabled():
        add_check(
            "Selected OCR provider is available",
            False,
            f"'{OCR_PROVIDER}' is not implemented yet",
        )

    any_relative_folder = any(
        not _is_explicit_absolute_or_tilde(str(nb.get("obsidian_note_folder", "")))
        or not _is_explicit_absolute_or_tilde(str(nb.get("attachment_folder", "")))
        for nb in NOTEBOOKS
    ) or not NOTEBOOKS

    add_check(
        "Default Obsidian vault is configured",
        vault_configured if any_relative_folder else True,
        str(VAULT_DIR)
        if vault_configured
        else ("missing" if any_relative_folder else "optional (all folders use absolute paths)"),
    )

    if vault_configured:
        add_check(
            "Default Obsidian vault exists",
            vault_exists,
            str(VAULT_DIR),
        )

    add_check(
        "supernote-tool is configured",
        tool_configured,
        str(SUPERNOTE_TOOL_PATH) if tool_configured else "missing",
    )

    if tool_configured:
        add_check(
            "supernote-tool exists",
            tool_exists,
            str(SUPERNOTE_TOOL_PATH),
        )

        if ".venv" in str(SUPERNOTE_TOOL_PATH):
            add_check(
                "supernote-tool path is usable but should be cleaned up later",
                True,
                "currently inside a project .venv",
            )

    obsidian_running = is_obsidian_running()

    add_check(
        "Obsidian is running",
        obsidian_running if OPEN_REQUIRES_OBSIDIAN_RUNNING else True,
        "required by current config"
        if OPEN_REQUIRES_OBSIDIAN_RUNNING
        else "not required by current config",
    )

    add_check(
        "At least one Supernote folder is configured",
        bool(NOTEBOOKS),
        f"{len(NOTEBOOKS)} folder(s)",
    )

    print("Global checks:\n")
    print("\n".join(line for _, line in checks))

    print("\nFolder checks:\n")

    folder_failed_count = 0

    if not NOTEBOOKS:
        print("No Supernote folders configured yet.")
        print("Add a folder in Settings → Folders or during first-time setup.\n")
    else:
        for index, notebook in enumerate(NOTEBOOKS, start=1):
            use_notebook(notebook)
            notebook_name = ACTIVE_NOTEBOOK.get("name", f"Folder {index}")

            print(f"{index}. {notebook_name}")

            source_ok = SOURCE_DIR.exists()

            try:
                OBSIDIAN_NOTE_DIR.mkdir(parents=True, exist_ok=True)
                note_folder_ok = OBSIDIAN_NOTE_DIR.exists()
            except Exception:
                note_folder_ok = False

            try:
                PDF_DIR.mkdir(parents=True, exist_ok=True)
                attachment_folder_ok = PDF_DIR.exists()
            except Exception:
                attachment_folder_ok = False

            state_parent_ok = STATE_FILE.parent.exists()

            if not state_parent_ok:
                try:
                    STATE_FILE.parent.mkdir(parents=True, exist_ok=True)
                    state_parent_ok = STATE_FILE.parent.exists()
                except Exception:
                    state_parent_ok = False

            folder_checks = [
                source_ok,
                note_folder_ok,
                attachment_folder_ok,
                state_parent_ok,
            ]

            folder_failed_count += sum(1 for ok in folder_checks if not ok)

            print(f"   {'✅' if source_ok else '❌'} Supernote folder:   {SOURCE_DIR}")
            print(f"   {'✅' if note_folder_ok else '❌'} Obsidian folder:    {OBSIDIAN_NOTE_DIR}")
            print(f"   {'✅' if attachment_folder_ok else '❌'} Attachment folder:  {PDF_DIR}")
            print(f"   {'✅' if state_parent_ok else '❌'} State file:         {STATE_FILE}")
            print("")

    failed_global = [line for ok, line in checks if not ok]

    print("Result:")
    if failed_global or folder_failed_count:
        print(f"❌ {len(failed_global) + folder_failed_count} check(s) failed.")
        print("Fix the failed items above before syncing.")
    else:
        print("✅ All checks passed.")

    print("")

def show_status() -> None:
    """
    Show a short machine- and human-readable status summary.
    Useful for the menu-bar app.
    """
    print("\nSupsidian status\n")

    print(f"Settings folder: {APP_SUPPORT_DIR}")
    print(f"Config file:     {CONFIG_FILE}")
    print(f"Env file:        {ENV_FILE}")
    print(f"Log file:        {LOG_FILE}")
    print("")

    print(f"Obsidian vault:  {VAULT_DIR}")
    print(f"Check interval:  {CHECK_INTERVAL_SECONDS} seconds")
    print(f"Obsidian running: {'yes' if is_obsidian_running() else 'no'}")
    print(f"OCR provider:     {OCR_PROVIDER}")
    if OCR_PROVIDER == "mistral":
        print(f"Mistral API key:  {'yes' if os.environ.get('MISTRAL_API_KEY') else 'no'}")
    else:
        print("Mistral API key:  not required")
    if OCR_PROVIDER in CLOUD_VLM_OCR_PROVIDERS:
        print(f"Cloud OCR model:  {resolve_cloud_ocr_model(OCR_PROVIDER)}")
        print(f"Cloud API key:    {'yes' if resolve_cloud_api_key(OCR_PROVIDER) else 'no'}")
    if OCR_PROVIDER in {"local_ollama", "hybrid_marker_olmocr"}:
        print(f"Ollama URL:       {LOCAL_OLLAMA_URL}")
        print(f"Ollama model:     {LOCAL_OLLAMA_MODEL}")
        if LOCAL_OLLAMA_FALLBACK_MODEL:
            print(f"Ollama fallback:  {LOCAL_OLLAMA_FALLBACK_MODEL}")
        print(f"Ollama num_ctx:   {LOCAL_OLLAMA_NUM_CTX}")
    if OCR_PROVIDER == "hybrid_marker_olmocr":
        marker_command_path = shutil.which(HYBRID_MARKER_COMMAND)
        print(f"Marker command:   {HYBRID_MARKER_COMMAND}")
        print(f"Marker path:      {marker_command_path or 'not found'}")
    print(f"supernote-tool:   {SUPERNOTE_TOOL_PATH}")
    print("")

    print("Configured notebook mappings:")
    print("")

    for index, notebook in enumerate(NOTEBOOKS, start=1):
        use_notebook(notebook)

        print(f"{index}. {ACTIVE_NOTEBOOK.get('name', 'Unnamed notebook')}")
        print(f"   Supernote folder:   {SOURCE_DIR}")
        print(f"   Obsidian folder:    {OBSIDIAN_NOTE_DIR}")
        print(f"   Attachment folder:  {PDF_DIR}")
        print(f"   State file:         {STATE_FILE}")
        print("")


def open_settings() -> None:
    """
    Open the macOS Application Support settings folder in Finder.
    """
    APP_SUPPORT_DIR.mkdir(parents=True, exist_ok=True)
    subprocess.run(["open", str(APP_SUPPORT_DIR)], check=False)
    print(f"Opened settings folder:\n{APP_SUPPORT_DIR}")


def open_log() -> None:
    """
    Open the log file in the default macOS app.
    If the log file does not exist yet, create an empty one.
    """
    APP_SUPPORT_DIR.mkdir(parents=True, exist_ok=True)
    LOG_FILE.touch(exist_ok=True)
    subprocess.run(["open", str(LOG_FILE)], check=False)
    print(f"Opened log file:\n{LOG_FILE}")


def reset_state() -> None:
    """
    Delete the processed state file.
    This makes the next sync treat notes as unprocessed again.
    """
    if STATE_FILE.exists():
        STATE_FILE.unlink()
        print(f"Deleted state file:\n{STATE_FILE}")
        print("")
        print("Next sync will re-check notes.")
    else:
        print("No state file found.")
        print(f"Expected location:\n{STATE_FILE}")

    print("")


def watch_loop() -> None:
    """
    Keep scanning every CHECK_INTERVAL_SECONDS.
    """
    log("Supsidian started")
    log(f"Watching source folder: {SOURCE_DIR}")
    log(f"Obsidian vault: {VAULT_DIR}")
    log(f"Check interval: {CHECK_INTERVAL_SECONDS} seconds")
    log(f"Log file: {LOG_FILE}")

    while True:
        scan_once()
        time.sleep(CHECK_INTERVAL_SECONDS)



def _sync_output_snapshot(notebooks: list[dict] | None = None) -> dict:
    """
    Take a lightweight snapshot of state files and generated Markdown files.
    Used to tell the user whether Sync Now actually changed anything.
    """
    snapshot = {
        "states": {},
        "markdown_files": {},
    }

    target_notebooks = NOTEBOOKS if notebooks is None else notebooks

    for index, notebook in enumerate(target_notebooks, start=1):
        use_notebook(notebook)
        name = ACTIVE_NOTEBOOK.get("name", f"Folder {index}")

        if STATE_FILE.exists():
            try:
                snapshot["states"][name] = STATE_FILE.read_text(encoding="utf-8")
            except Exception:
                snapshot["states"][name] = "<unreadable>"
        else:
            snapshot["states"][name] = None

        files = {}

        if OBSIDIAN_NOTE_DIR.exists():
            for file in OBSIDIAN_NOTE_DIR.glob("*.md"):
                try:
                    stat = file.stat()
                    files[str(file)] = {
                        "mtime_ns": stat.st_mtime_ns,
                        "size": stat.st_size,
                    }
                except Exception:
                    files[str(file)] = "<unreadable>"

        if SOURCE_DIR.exists():
            for source_note in select_note_files_in_source(SOURCE_DIR):
                try:
                    resolved_md = resolve_note_markdown_path(source_note)
                    if resolved_md.exists():
                        stat = resolved_md.stat()
                        files[str(resolved_md)] = {
                            "mtime_ns": stat.st_mtime_ns,
                            "size": stat.st_size,
                        }
                except Exception:
                    pass

        snapshot["markdown_files"][name] = files

    return snapshot


def sync_now_with_summary(
    folder_name: str | None = None,
    note_file_filter: str | list[str] | tuple[str, ...] | None = None,
) -> None:
    """
    Run a one-time sync and print a user-friendly summary for the GUI window.
    """
    filters = _normalize_note_file_filters(note_file_filter)
    if len(filters) == 1:
        file_label = Path(filters[0]).name
        if folder_name and folder_name.strip():
            print(f"\nSync File: {folder_name.strip()} / {file_label}\n")
        else:
            print(f"\nSync File: {file_label}\n")
    elif len(filters) > 1:
        if folder_name and folder_name.strip():
            print(f"\nSync Selected Files ({len(filters)}) in {folder_name.strip()}\n")
        else:
            print(f"\nSync Selected Files ({len(filters)})\n")
    elif folder_name and folder_name.strip():
        print(f"\nSync Folder: {folder_name.strip()}\n")
    else:
        print("\nSync Now\n")

    if not NOTEBOOKS:
        print("❌ No Supernote folders configured yet.")
        print("Open Settings and add at least one Supernote folder first.\n")
        return

    if OPEN_REQUIRES_OBSIDIAN_RUNNING and not is_obsidian_running():
        log("Obsidian is not running. Skipping.")
        raise SystemExit(
            "❌ Sync skipped: Obsidian is not running.\n"
            "Open Obsidian, or disable 'Require Obsidian to be running before syncing' in Settings → Sync."
        )

    selected_notebooks = select_notebooks(folder_name)
    before = _sync_output_snapshot(selected_notebooks)

    scan_once(folder_name=folder_name, note_file_filter=note_file_filter)

    after = _sync_output_snapshot(selected_notebooks)

    print("")
    if before != after:
        print("✅ Changes found and synced.")
    else:
        print("✅ No changes found.")

    print("")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Supsidian — Supernote to Obsidian sync"
    )

    parser.add_argument(
        "--version",
        action="store_true",
        help="Show Supsidian CLI version and exit.",
    )

    parser.add_argument(
        "--setup",
        action="store_true",
        help="Create or update user settings files.",
    )

    parser.add_argument(
        "--diagnose",
        action="store_true",
        help="Check whether the local setup is configured correctly.",
    )

    parser.add_argument(
        "--once",
        action="store_true",
        help="Run one sync scan and exit.",
    )

    parser.add_argument(
        "--folder",
        type=str,
        default=None,
        help="Sync only the specified configured Supernote folder.",
    )

    parser.add_argument(
        "--file",
        action="append",
        default=None,
        help="Sync only the specified .note/.pdf/.mark file (repeatable; path, relative path, or filename/stem).",
    )

    parser.add_argument(
        "--prepare-edit-preview",
        action="store_true",
        help="Prepare rendered page PNGs and saved Sync Edit Mode regions for --file.",
    )

    parser.add_argument(
        "--status",
        action="store_true",
        help="Show current sync status and important paths.",
    )

    parser.add_argument(
        "--open-settings",
        action="store_true",
        help="Open the settings folder in Finder.",
    )

    parser.add_argument(
        "--open-log",
        action="store_true",
        help="Open the log file.",
    )

    parser.add_argument(
        "--reset-state",
        action="store_true",
        help="Delete the processed state file so notes can be re-checked.",
    )

    parser.add_argument(
        "--install-agent",
        action="store_true",
        help="Install and start the macOS LaunchAgent.",
    )

    parser.add_argument(
        "--uninstall-agent",
        action="store_true",
        help="Stop and remove the macOS LaunchAgent.",
    )

    parser.add_argument(
        "--start",
        action="store_true",
        help="Start the macOS LaunchAgent.",
    )

    parser.add_argument(
        "--stop",
        action="store_true",
        help="Stop the macOS LaunchAgent.",
    )

    parser.add_argument(
        "--restart",
        action="store_true",
        help="Restart the macOS LaunchAgent.",
    )

    parser.add_argument(
        "--is-running",
        action="store_true",
        help="Show whether the macOS LaunchAgent is installed and loaded.",
    )

    args = parser.parse_args()

    if args.version:
        print(get_cli_version(), flush=True)
        return
    if args.setup:
        setup()
    elif args.diagnose:
        diagnose()
    elif args.prepare_edit_preview:
        selected_files = _normalize_note_file_filters(args.file)
        if not selected_files:
            raise SystemExit("--prepare-edit-preview requires --file <path>.")
        payload = prepare_edit_preview_payload(selected_files[0], folder_name=args.folder)
        print(f"SUPSIDIAN_EDIT_PREVIEW:{json.dumps(payload)}", flush=True)
    elif args.once or args.folder or args.file:
        sync_now_with_summary(folder_name=args.folder, note_file_filter=args.file)
    elif args.status:
        show_status()
    elif args.open_settings:
        open_settings()
    elif args.open_log:
        open_log()
    elif args.reset_state:
        reset_state()
    elif args.install_agent:
        install_agent()
    elif args.uninstall_agent:
        uninstall_agent()
    elif args.start:
        start_agent()
    elif args.stop:
        stop_agent()
    elif args.restart:
        restart_agent()
    elif args.is_running:
        show_agent_status()
    else:
        watch_loop()


if __name__ == "__main__":
    main()
