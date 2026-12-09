# Supsidian

**Supernote → Obsidian Sync for macOS**

[![Latest Release](https://img.shields.io/badge/release-v0.16.0-blue)](https://github.com/Kulturban/supernote-obsidian-sync/releases/latest)
[![Platform](https://img.shields.io/badge/platform-macOS-lightgrey)](https://github.com/Kulturban/supernote-obsidian-sync/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

> **[Download Latest macOS App (`Supsidian-0.16.0-macOS.zip`)](https://github.com/Kulturban/supernote-obsidian-sync/releases/latest)**

Supsidian is a native macOS menu bar app and Python CLI that converts handwritten Supernote `.note` notebooks (and annotated `.pdf` / `.pdf.mark` files) into structured Obsidian Markdown notes — with hierarchical subfolder syncing, deterministic heading/tag extraction, incremental per-page caching, template-aware blank-page detection, Sync Edit Mode region & heading controls, multi-vault folder mapping, and customizable OCR instructions.

---

## Highlights (v0.16.0)

- **Hierarchical Menu Bar Popover (Tree View):**
  - Browse configured Supernote folders as expandable **subfolder trees** with recursive **tri-state checkboxes** — select and sync whole folders, single subfolders, or individual files across folders in one batch.
  - Overlapping folder rules automatically dedupe (most specific mapping wins) while mirroring subfolder paths cleanly into Obsidian with collision-free attachments.
  - Persistent **Checked HH:mm** status + **Refresh** triggers Supernote Partner cloud syncs, whereas **Sync Selected**, single-file sync, and **Save & Sync** run immediately against local files on disk.
- **Deterministic Heading & Tag System (Obsidian Outline Ready):**
  - No VLM heading guessing: headings are created **only** from explicit `#1`–`#4` / `##`–`####` markers, native Supernote `.note` Title boxes (`H1`–`H4`, with gray-box whitening), or Sync Edit Studio **Heading (`H1`–`H4`)** regions.
  - Handwritten `#tag` and accidental `# word` spacing normalize safely to `#tag` / `#word` tags without false-positive H1 headings, while clean bullets (`–`/`o`) and drawn checkboxes (`- [ ]` / `- [x]`) normalize reliably.
- **Sync Edit Mode Studio (Regions, Headings & Auto-Save):**
  - Draw **Image**, **Ignore**, and **Heading (`H1`–`H4`)** boxes directly over rendered pages, zoom cleanly (`−`, `Fit`, `+`), and customize per-note filename or destination subfolder within that folder's Obsidian vault.
  - Background auto-save with **Save & Close**, snapshot-restoring **Cancel**, accurate in-flow `[[VISUAL_N]]` image placement, and instant local **Save & Sync (`⌘↩`)** with zero 15-second Partner App delay.
- **Native macOS UX, Setup Assistant & Settings:**
  - Guided multi-step **Setup Assistant** (`Settings → About & Diagnostics → Run Setup Assistant…`), live macOS Dock icon + `⌘M`/`⌘W` support whenever Edit Studio / Settings / Setup windows are open (`AppWindowLifecycleManager`), and crisp high-contrast **Settings** cards.
  - **Local Model Advisor (`Which model fits my Mac?`)** detects your Mac's memory and chip, recommends local vision models across 8 GB / 16 GB / 24–32 GB / 64+ GB tiers, and offers one-click **Use & Pull**.
- **Template-Aware Blank-Page Detection, Privacy & In-App Updater:**
  - Empty `.note` pages (including lined/grid/custom `.png` templates) and unchanged pages in `cache.json` are skipped locally; Cloud VLM requests upload only metadata-free page bitmaps.
  - **Check for Updates** validates numeric SemVer releases (`releases/latest`) and `SHA256SUMS.txt` checksums strictly from this repository before updating cleanly.

---

## Installation (macOS)

### Prerequisites
- macOS with **Obsidian** installed
- **`supernote-tool`** (installable inside your `.venv` via `pip install supernotelib` or via Homebrew; converts Supernote's proprietary `.note` format locally to PDF/page images for OCR, Edit Studio previews, and Obsidian PDF embeds)
- **Supernote Partner** for macOS (or local `.note` files synced to a Mac folder)
- An OCR option:
  - **Local (private):** [Ollama](https://ollama.com/download) with a vision model (e.g. `qwen3.5:9b`, or open **Which model fits my Mac?** inside **Settings → OCR**)
  - **Cloud:** An API key for Google Gemini, Anthropic Claude, OpenAI, or Mistral

### Step-by-Step Setup

1. **Download `Supsidian-0.16.0-macOS.zip`** (and optionally `SHA256SUMS.txt`) from the [GitHub Release v0.16.0](https://github.com/Kulturban/supernote-obsidian-sync/releases/tag/v0.16.0).
2. *(Optional checksum check)* Verify the archive:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
3. Unzip `Supsidian-0.16.0-macOS.zip` and move **`Supsidian.app`** into `/Applications`.
4. **Install the Python CLI backend:**
   ```bash
   git clone https://github.com/Kulturban/supernote-obsidian-sync.git ~/supernote-obsidian-sync
   cd ~/supernote-obsidian-sync
   python3 -m venv .venv
   source .venv/bin/activate
   pip install -e .
   ```
5. **Gatekeeper (ad-hoc signed GitHub builds):**
   macOS adds a quarantine attribute to apps downloaded from GitHub when not Apple-notarized. Clear it once and launch **Supsidian**:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Supsidian.app
   open -a Supsidian
   ```

*(Alternative via Homebrew: `brew tap kulturban/supernote-obsidian-sync && brew install supernote-obsidian-sync && brew install --cask supsidian`.)*

---

## First-Time Configuration

On first launch, Supsidian's **Setup Assistant** walks you step-by-step through `supernote-tool` verification, Obsidian vault & Supernote folder mapping, and OCR mode selection. You can revisit or expand everything anytime in **Settings (`⌘,`)**:

1. **General:** Set your **Default Obsidian Vault** and verify `supernote-tool` (Auto-Detect or **Custom Path Override**).
2. **Folders:** Add each Supernote folder (**+ New Folder**) and map its Obsidian Notes Folder (relative inside your Default Vault or an absolute path inside any other vault) and Attachments Folder.
3. **OCR:** Choose your OCR provider and optionally toggle any of the 3 built-in example prompts (**Meeting & Action Items**, **Study & Lecture Notes**, **Light Cleanup**) or create your own:
   - **Local Ollama (Manual Layout) / Local Ollama + Marker (Auto Layout · Experimental):** Select `qwen3.5:9b` (or click **Which model fits my Mac?** to pick and pull a model for 8–64+ GB Macs) and optionally click **Check Local Setup**.
   - **Google Gemini / Anthropic Claude / OpenAI:** Enter your API key (`0600` local `.env`/`config.json`), choose a model preset or click **Load Available Models**, keep **Reasoning Effort** on **Low** for fast OCR, and click **Test Connection**.
   - **Mistral OCR / No OCR (PDF Embed Only):** Enter a Mistral API key, or sync `.pdf` attachments with YAML frontmatter only.
4. Close Settings (changes auto-save) and trigger **Sync All** or select individual subfolders/files in the menu bar popover.

---

## OCR Providers & Capabilities Matrix

| Provider (`ocr_provider`) | UI Name | Execution | Per-Page Cache | Local Blank-Page Filter | Custom OCR Instructions | Sync Edit Regions & Headings | Auto Sketch Cropping | Setup Requirement |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `local_ollama` | Local Ollama (Manual Layout) | On-Device | Yes | Yes | Yes | Yes (`Image`, `Ignore`, `H1–H4`) | Manual regions only | Ollama + local VLM |
| `hybrid_marker_olmocr` | Local Ollama + Marker (Auto Layout · Experimental) | On-Device | Yes | Yes | Yes | Yes (`Image`, `Ignore`, `H1–H4`) | Yes (Marker + VLM) | Ollama + VLM + `marker_single` |
| `gemini` | Google Gemini | Cloud | Yes | Yes | Yes | Yes (`Image`, `Ignore`, `H1–H4`) | Yes (BBox + Pillow crop) | `GEMINI_API_KEY` |
| `claude` | Anthropic Claude | Cloud | Yes | Yes | Yes | Yes (`Image`, `Ignore`, `H1–H4`) | Yes (BBox + Pillow crop) | `ANTHROPIC_API_KEY` |
| `openai` | OpenAI | Cloud | Yes | Yes | Yes | Yes (`Image`, `Ignore`, `H1–H4`) | Yes (BBox + Pillow crop) | `OPENAI_API_KEY` |
| `mistral` | Mistral OCR | Cloud | No (Full PDF) | No | No | No | Yes (native Mistral) | `MISTRAL_API_KEY` |
| `none` | No OCR (PDF Embed Only) | On-Device (No OCR) | No (PDF embed) | — | No | No | PDF embed only | None |

---

## Command-Line Interface (`supernote-obsidian-sync`)

```bash
# Show installed CLI version
supernote-obsidian-sync --version

# Sync all configured folders once
supernote-obsidian-sync --once

# Sync one configured folder
supernote-obsidian-sync --once --folder "Work Notes"

# Sync one or more specific files immediately without stability sleep
supernote-obsidian-sync --once --file "/path/to/Work Notes/Meeting Notes.note" --no-stability-wait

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
