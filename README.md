# Supsidian

**Supernote → Obsidian Sync for macOS**

[![Latest Release](https://img.shields.io/badge/release-v0.15.0-blue)](https://github.com/Kulturban/supernote-obsidian-sync/releases/latest)
[![Platform](https://img.shields.io/badge/platform-macOS-lightgrey)](https://github.com/Kulturban/supernote-obsidian-sync/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

> **[Download Latest macOS App (`Supsidian-0.15.0-macOS.zip`)](https://github.com/Kulturban/supernote-obsidian-sync/releases/latest)**

Supsidian is a native macOS menu bar app and Python CLI that converts handwritten Supernote `.note` notebooks (and annotated `.pdf` / `.pdf.mark` files) into structured Obsidian Markdown notes — with incremental per-page caching, template-aware blank-page detection, sketch & diagram cropping, Sync Edit Mode region controls, multi-vault folder mapping, and customizable OCR instructions.

---

## Highlights (v0.15.0)

- **Modern macOS Menu Bar Popover:**
  - Live status indicator, persistent Supernote refresh timestamp (**Checked HH:mm** + **Refresh** button), and one-click **Sync All** / **Sync Selected**.
  - Cross-folder **multi-select** checkboxes with tri-state folder controls, **New** / **Modified** badges, and per-file page counts based on content-hashed `.note` stroke layers (`note-layer-sha256-v1`).
  - Sequential multi-file batch syncing with live progress in the menu bar (`Supsidian 40%`) and popover.
- **Sync Edit Mode Studio:**
  - Open any file from the popover to mark **Image Regions** (cropped locally and embedded into Markdown) or **Ignore OCR** exclusion zones, edit captions, zoom cleanly (`−`, `Fit`, `+`), and optionally override the output filename or subfolder within that folder's Obsidian vault.
  - Region selections and destination overrides are stored per note and automatically re-sync when destinations change without deleting earlier files.
- **Multi-Vault Folders & Safe Overrides:**
  - Set your **Default Obsidian Vault** under **Settings → General**, then map each Supernote folder under **Settings → Folders** to a subfolder in the Default Vault or any folder inside another Obsidian vault (automatically detected via `.obsidian` for self-contained attachments and Wiki-Links).
- **Local Model Advisor (`Which model fits my Mac?`):**
  - Reads your Mac's physical memory and architecture (Apple Silicon vs. Intel), lists verified Ollama vision models across 8 GB / 16 GB / 24–32 GB / 64+ GB memory tiers, checks which models are already pulled locally, and offers one-click **Use Model** / **Use & Pull**.
- **Template-Aware Blank-Page Detection & Privacy:**
  - Unchanged pages are reused locally from `cache.json` (preserving your manual edits in Obsidian).
  - Empty `.note` pages (even on lined/grid templates or custom `.png` templates) and blank renders are filtered locally before calling either Local Ollama or Cloud VLM APIs.
  - Cloud VLM requests transmit only metadata-free page bitmaps — never filenames, folder paths, usernames, or full PDFs.
- **In-App GitHub Updater (`Check for Updates`):**
  - Verifies GitHub release versions numerically, validates `SHA256SUMS.txt` checksums strictly from this repository before unpacking, updates matching Python CLI installations cleanly, and swaps app bundles atomically with rollback protection.

---

## Installation (macOS)

### Prerequisites
- macOS with **Obsidian** installed
- **`supernote-tool`** (installable via Homebrew `brew install supernote-tool` or inside the Python `.venv` via `pip install supernotelib`)
- **Supernote Partner** for macOS (or local `.note` files synced to a Mac folder)
- An OCR option:
  - **Local (private):** [Ollama](https://ollama.com/download) with a vision model (e.g. `qwen3.5:9b`, or open **Which model fits my Mac?** inside **Settings → OCR**)
  - **Cloud:** An API key for Google Gemini, Anthropic Claude, OpenAI, or Mistral

### Step-by-Step Setup

1. **Download `Supsidian-0.15.0-macOS.zip`** (and optionally `SHA256SUMS.txt`) from the [GitHub Release v0.15.0](https://github.com/Kulturban/supernote-obsidian-sync/releases/tag/v0.15.0).
2. *(Optional checksum check)* Verify the archive:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
3. Unzip `Supsidian-0.15.0-macOS.zip` and move **`Supsidian.app`** into `/Applications`.
4. **Install the Python CLI backend:**
   ```bash
   git clone https://github.com/Kulturban/supernote-obsidian-sync.git ~/supernote-obsidian-sync
   cd ~/supernote-obsidian-sync
   python3 -m venv .venv
   source .venv/bin/activate
   pip install -e .
   ```
5. **Gatekeeper (unsigned/ad-hoc signed app builds):**
   macOS adds a quarantine attribute to apps downloaded from GitHub when not notarized with an Apple Developer ID. Remove it once and launch **Supsidian**:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Supsidian.app
   open -a Supsidian
   ```

*(Alternative via Homebrew once tap formula is updated: `brew install kulturban/supernote-obsidian-sync/supernote-obsidian-sync && brew install --cask kulturban/supernote-obsidian-sync/supsidian`.)*

---

## First-Time Configuration

Click the **Supsidian** icon in the macOS menu bar and open **Settings (`⌘,`)**:

1. **General (or Setup checklist on first launch):** Select your **Default Obsidian Vault** and click **Auto-Detect** (or **Choose…**) for `supernote-tool`.
2. **Folders:** Add each Supernote folder (**+ New Folder**) and map its Obsidian Notes Folder (either relative inside your Default Vault or an absolute path inside any other vault) and Attachments Folder.
3. **OCR:** Choose your OCR provider:
   - **Local Ollama / Local Ollama + Visuals:** Select `qwen3.5:9b` (or click **Which model fits my Mac?** to pick and pull a model for 8–64+ GB Macs) and optionally click **Check Local Setup**.
   - **Google Gemini / Anthropic Claude / OpenAI:** Enter your API key (`0600` local `.env`/`config.json`), choose a model preset or click **Load Available Models**, keep **Reasoning Effort** on **Low** for fast OCR, and click **Test Connection**.
   - **Mistral OCR / No OCR (PDF Embed Only):** Enter a Mistral API key, or sync `.pdf` attachments with YAML frontmatter only.
4. Close Settings (changes auto-save) and trigger **Sync All** from the menu bar popover.

---

## OCR Providers & Capabilities Matrix

| Provider (`ocr_provider`) | Execution | Per-Page Cache | Local Blank-Page Filter | Custom OCR Instructions | Sync Edit Regions | Auto Sketch Cropping | Setup Requirement |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `local_ollama` | On-Device | Yes | Yes | Yes | Yes | Manual regions only | Ollama + local VLM |
| `hybrid_marker_olmocr` | On-Device | Yes | Yes | Yes | Yes | Yes (Marker + VLM) | Ollama + VLM + `marker_single` |
| `gemini` | Cloud | Yes | Yes | Yes | Yes | Yes (BBox + Pillow crop) | `GEMINI_API_KEY` |
| `claude` | Cloud | Yes | Yes | Yes | Yes | Yes (BBox + Pillow crop) | `ANTHROPIC_API_KEY` |
| `openai` | Cloud | Yes | Yes | Yes | Yes | Yes (BBox + Pillow crop) | `OPENAI_API_KEY` |
| `mistral` | Cloud | No (Full PDF) | No | Task Conversion (`#`) only | No | Yes (native Mistral) | `MISTRAL_API_KEY` |
| `none` | On-Device (No OCR) | No (PDF embed) | — | No | No | PDF embed only | None |

---

## Command-Line Interface (`supernote-obsidian-sync`)

```bash
# Show installed CLI version
supernote-obsidian-sync --version

# Sync all configured folders once
supernote-obsidian-sync --once

# Sync one configured folder
supernote-obsidian-sync --once --folder "Work Notes"

# Sync one or more specific files (repeatable across folders)
supernote-obsidian-sync --once --file "/path/to/Work Notes/Meeting Notes.note"

# Diagnostics & config inspection
supernote-obsidian-sync --diagnose
supernote-obsidian-sync --status
supernote-obsidian-sync --open-settings
supernote-obsidian-sync --open-log
supernote-obsidian-sync --reset-state
```

---

## Building from Source & Testing

```bash
git clone https://github.com/Kulturban/supernote-obsidian-sync.git
cd supernote-obsidian-sync

python3 -m venv .venv
source .venv/bin/activate
pip install -e ".[test]"

# Python unit tests
.venv/bin/pytest -q

# macOS Release build
xcodebuild \
  -project macos/SupernoteObsidianSync/SupernoteObsidianSync.xcodeproj \
  -scheme SupernoteObsidianSync \
  -configuration Release \
  -derivedDataPath /tmp/supsidian-build \
  build
```

---

## License & Forking Policy

Supsidian is licensed under the [MIT License](LICENSE).

This is a **personal project**: you are welcome to fork the repository and freely adapt or build your own copy under the MIT License, **but external pull requests are not accepted** (see [CONTRIBUTING.md](CONTRIBUTING.md)).
