# Changelog

## v0.16.0

### Menu Bar Tree View & Subfolder Mirroring
- **Hierarchical Folder Tree:** Configured Supernote folders now display nested subfolders recursively (sorted alphabetically: subfolders before direct files, with compact indentation and clean filenames). Subfolders default to collapsed within the session while persisting expansion state across popover re-opens.
- **Recursive Tri-State Selection:** Select or clear entire configured folders, individual subfolders, or arbitrary single notes across any depth; sync individual subfolders directly on hover or batch them together via **Sync Selected**.
- **True Obsidian Subfolder Mirroring & Overlap Guard:** Files inside subfolders mirror their relative directory structure into Obsidian (`<ObsidianNoteDir>/<Subfolder>/<Note>.md`) with collision-free subfolder-scoped `.pdf` and `extracted_visuals` attachment embeds. Parent folders automatically exclude child subfolders that already have their own dedicated folder mapping (order-independent across `config.json`).

### Deterministic Heading & Tag Pipeline
- **Zero VLM Heading Guessing:** Removed heuristic heading guessing across all VLM prompts so unprefixed larger/underlined/boxed handwriting stays regular text or **bold** instead of polluting the Obsidian Outline.
- **Explicit Shorthand (`#1`–`#4`), Obsidian `#tag` Protection & 1:1 Mapping:**
  - `#word` and spaced `# word` lines from VLM handwriting spacing errors deterministically normalize to Obsidian `#word` tags (while `#2026` stays untouched).
  - Explicit `#1 `–`#4 ` shorthand prefixes and `##`–`####` map deterministically to Markdown H1–H4 headings (`# `–`#### `).
  - Native Supernote Title boxes (`TITLE_*` levels 1–4 via `supernotelib`, preserving landscape orientation and non-title per-page cache hashes) and Sync Edit Studio `Heading (H1–H4)` regions map 1:1 to H1–H4, whitened against gray box backgrounds and enforced deterministically without duplication.
  - Notes with `H1` headings automatically format page separators as `**Page N**` so top-level sections remain root entries in the Obsidian Outline.

### Sync Edit Mode Studio & Instant Local Sync
- **New `Heading (H1–H4)` Tool:** Floating tool capsule now includes **Heading** (`H1 | H2 | H3 | H4`) alongside **Image** and **Ignore**, saved cleanly in `edit_regions.json` with cache invalidation per heading/region edit.
- **Background Auto-Save, `Save & Close` & Race-Free `Cancel`:** Edits, note names, and destination overrides auto-save with a `Saved ✓` status indicator; `Cancel` cancels pending timers cleanly before restoring the session snapshot.
- **Instant Local `Save & Sync` (No 15s Partner Wait):** Separated cloud pulls (**Refresh** / **Sync All**) from local syncs (**Save & Sync** in Edit Studio, **Sync Selected**, single-file, subfolder, and folder syncs), added `--no-stability-wait`, and short-circuited `is_file_stable()` for files already settled on disk.
- **Accurate Visual Flow Anchoring:** Masked `image` boxes draw a crisp `[[VISUAL_N]]` visual anchor for VLMs, and the fallback Y-placement ignores light template grids / `ignore` zones while splitting single-newline runs and bullet/checkbox blocks accurately.

### OCR Formatting & Example Prompts
- **Code-Fence & List Normalization:** Automatically strips outer ```` ```markdown ```` code fences wrapping full pages while keeping internal fenced snippets intact; normalizes Unicode dashes (`–`, `—`, `−`, `•`) to ASCII `- `, removes stray empty bullet/dash lines, upgrades numbered checkboxes (`3) - [x] Yes` → `- [x] Yes`), converts consecutive open-circle list items (`o ` / `○ `) into `- `, and tightens checkbox mark inspection.
- **Provider Clarity & 3 Inactive Example Prompts:** Renamed local providers to **Local Ollama (Manual Layout)** and **Local Ollama + Marker (Auto Layout · Experimental)**, removed legacy `# → #task` conversion, and shipped 3 inactive-by-default example prompts (**Meeting & Action Items**, **Study & Lecture Notes**, **Light Cleanup**).

### macOS UX, Setup Assistant & Fixes
- **Dynamic Dock Presence & Window Management:** Added `AppWindowLifecycleManager` so opening Sync Edit Studio, Settings, Setup Assistant, or Sync Output promotes Supsidian to `.regular` in the Dock with working `⌘M` minimize, Dock reopen, `⌘W` close, and preserved `Edit` menu Cut/Copy/Paste shortcuts, returning to `.accessory` only when the last regular window closes.
- **Guided Setup Assistant & Settings Polish:** Replaced the static setup checklist with a multi-step onboarding wizard (`OnboardingWizardView`), elevated Settings card contrast (`SettingsGroup`), streamlined the **General → Converter** section, fixed popover header clipping (`ViewThatFits` removal + fixed height), fixed `Choose…` button truncation in **Folders**, and eliminated the `CustomOCRInstructionsSectionView` delete crash via ID-safe bindings.

## v0.15.0

### macOS App Redesign
- **Menu Bar Popover:** Replaced nested 4-level cascading menus with a native macOS popover featuring a live sync status header, persistent **Checked HH:mm** refresh timestamp row with secondary **Refresh** button, cross-folder **multi-select** checkboxes with tri-state folder controls, per-file **New** / **Modified** badges and content-based `.note` page-count estimates (`note-layer-sha256-v1`), sequential cross-folder batch syncing (`--once --file ... --file ...`), and high-contrast Light/Dark vibrancy.
- **Native System-Settings Window:** Rebuilt Settings with a translucent sidebar, 5 consolidated tabs (**General**, **Folders**, **OCR**, **Advanced**, **About & Diagnostics**), an auto-hiding **Setup** checklist with clickable sidebar status popover, progressive disclosure for advanced options, visual path chips with Reveal in Finder, non-disruptive auto-save, and SF Symbols throughout.
- **Sync Edit Mode Studio:** Redesigned Sync Edit Mode with a unified toolbar (clickable filename and destination-folder popovers + zoom controls `−`, `Fit` / `%`, `+` keeping normalized `0...1000` coordinates exact), collapsible page/region sidebar, elevated paper canvas with crisp `1.5 pt` region overlays and hover delete/resize handles, a floating `.regularMaterial` tool capsule (**Image Region**, **Ignore OCR**, **Undo**, **Clear Page**), **Save Regions** / **Save & Sync (`⌘↩`)** action bar, and an informational notice when `mistral` or `none` is active.

### Multi-Vault Support & Folder Controls
- Clarified **General → Default Obsidian Vault** as the default for new folder mappings and relative paths while letting individual folders in **Settings → Folders** target subfolders of the Default Vault or any folder in another Obsidian vault (automatic `.obsidian` upward vault-root discovery, per-vault attachment/Wiki-Link resolution, and full backward compatibility with relative `config.json` paths).
- Strictly constrained per-file destination overrides in **Sync Edit Mode Studio** (`custom_obsidian_folder`) to the configured vault (or its subfolders) and ensured changing a previously synced note's destination folder re-syncs cleanly without deleting earlier files.

### OCR Engine, Blank-Page Detection & Model Advisor
- **Template-aware local blank-page detection** across **Local Ollama**, **Local Ollama + Visuals**, and **Cloud VLM** providers: inspects `.note` foreground stroke layers (`BGLAYER` hidden) via `supernotelib` so empty ruled/grid/custom template pages are skipped locally without sending them to any model.
- Upgraded default local Ollama model to `qwen3.5:9b` (`num_ctx: 16384`, `"think": false`) with optional `gemma4:12b` repetition-loop fallback, in-memory Pillow cropping/contrast preprocessing, local PDF text hints, horizontal strip splitting for tall pages, batch Ollama unloading, and **Local Ollama + Visuals** promoted out of experimental.
- Added **Local Model Advisor (`Which model fits my Mac?`)**: detects real Mac memory and Apple Silicon / Intel architecture, recommends verified native-vision Ollama tags across 8 GB / 16 GB / 24–32 GB / 64+ GB classes, checks locally installed Ollama models, and offers one-click `Use Model` / `Use & Pull`.
- Aligned provider capability tags factually across all providers, fixed local Ollama page-cache invalidation when **Custom OCR Instructions** change, removed the unsupported `document_annotation_prompt` payload from Mistral `/v1/ocr`, hid free-form prompt editors for `mistral`/`none`, and separated active vs. selected instruction tab indicators.
- Added **annotated PDF (`.pdf` + `.pdf.mark`)** sync support with configurable page selection and ink color modes, plus `OCR by: <Provider>` note headers.

### In-App GitHub Updater & Security
- Added interactive **Check for Updates** window (accessible from both the menu bar popover and **Settings → About & Diagnostics**) with numeric SemVer comparison, CLI `--version` drift check, mandatory `SHA256SUMS.txt` verification, strict GitHub release URL/redirect allowlisting, bundle ID verification prior to quarantine removal, backend-aware upgrades (Homebrew formula-lag check, `.venv` tarball upgrade, clean Git checkout guard), and atomic app swap with `codesign --verify` rollback.

## v0.13.5

- Renamed the **OCR & Tasks** settings section to **OCR** and generalized task conversion into tabbed **Custom OCR Instructions** (with **+ New Instruction**, **Load…**, **Save…**, **Active** toggle, and **Remove**) applied across all OCR providers.
- Added single-file syncing (`--file` CLI option and nested per-folder `.note` file submenus under **Sync Folder** in the menu bar app).
- Fixed a menu bar submenu collapse issue where a 2-second polling timer regenerated folder UUIDs and closed open **Sync Folder** submenus while hovering.
- Removed the redundant **Manual Sync Mode** and **Useful Commands** info cards from Settings.
- Added local cloud-privacy pre-processing (`is_page_blank_locally` and metadata-free, resolution-capped `prepare_cloud_upload_image_bytes`) so blank pages are never uploaded to external cloud providers.

## v0.13.2

- Recommended `qwen3-vl:8b-instruct` (the non-thinking instruct variant) in macOS Settings and added a warning banner with a one-click switch when a non-instruct `qwen3-vl` thinking tag is configured.
- Added an empty-thinking-output guard in `ollama_ocr_selected_pdf_pages()` so pages where Ollama spends all output tokens in thinking mode (`eval_count > 0` / `done_reason=length` / `message.thinking`) abort with a clear error instead of overwriting existing Obsidian notes or caching blank pages.
- Hardened local Ollama requests with `num_predict` (`2048` for OCR, `384` for JSON visual fallback), `repeat_penalty` (`1.08`), `1680 px` max image edge capping, `Connection: close`, and a `(10, 180)` second timeout.
- Added per-page timing and token telemetry (`prompt_eval_count`, `eval_count`, `done_reason`, image size, Marker duration) to the sync log.
- Streamed per-page `visual_fallback` progress events (`95%`–`99%`) so the macOS menu bar indicator visibly advances during the Qwen3-VL visual fallback pass.

## v0.13.1

- Organized the **Synced Supernote Folders** settings section into horizontal folder tabs with an inline **+ New Folder** tab button so each synced folder gets its own tab.

## v0.13.0

- Added Cloud VLM OCR providers (`gemini`, `claude`, `openai`) with bounding-box sketch/diagram detection and local Pillow cropping + whitespace trimming.
- Updated Cloud OCR defaults and presets to November 2026 model generations (`gemini-4-hydrogen`, `claude-sonnet-5-5`, `gpt-6.1-terra`, plus fast/precision/flagship presets).
- Added `ocr_reasoning_effort` (`minimal`, `low`, `medium`, `high`, default `low`) to keep reasoning token usage low during page OCR, with automatic model-aware fallback and cache-fingerprint invalidation.
- Added **Test Connection** and **Load Available Models** buttons in macOS Settings (`0600` restricted `config.json` permissions) for future-proof model discovery.
- Optimized `local_ollama` and `hybrid_marker_olmocr` for `qwen3-vl:8b` on 16 GB Macs (`/api/chat` with `think: false`, sequential `keep_alive: 0` unload before Marker, Marker artifact filtering, and Qwen3-VL visual fallback).
- Preserved unchanged Obsidian Markdown pages in place and removed the automatic `Sync Now` popup window in favor of live menu bar status.

## v0.12.1

- Added a visual progress bar header to the macOS **Sync Now** window and live sync status directly at the top of the menu bar menu.
- Kept the **Sync Now** window floating while a sync is running, disabled duplicate window tabs, and added a **Show Sync Status Window** menu action.
- Added the `--folder` CLI option and a **Sync Folder** submenu in the macOS menu bar app to sync individual Supernote folders.
- Added the **No OCR (PDF Embed Only)** option (`ocr_provider: "none"`) to create companion Markdown notes with YAML frontmatter and `![[<Note>.pdf]]` embeds without overwriting manual edits.
- Improved file stability checks across multiple intervals so freshly synced `.note` files are processed on the first **Sync Now** run.
- Staged PDF conversion and OCR outside the Obsidian vault and wrote outputs atomically so no temporary `.note` or incomplete files appear in Obsidian during OCR.
- Fixed Ollama model pull progress parsing across carriage-return (`\r`) and ANSI updates with a linear progress bar.

## v0.12.0

- Added machine-readable `SUSPIDIAN_PROGRESS:` events to the CLI and live progress streaming in the macOS **Sync Now** output window.
- Added an optional macOS setting to open Supernote Partner and wait for a configurable delay before running **Sync Now**.
- Embedded extracted Hybrid Marker visuals silently without the `### Extracted visuals` heading and filtered obvious generated OCR visual description lines.
- Persisted enriched Hybrid Marker page Markdown back into the page cache so unchanged pages keep their extracted visual embeds on later incremental syncs.
- Cleaned up stale or unreferenced extracted visual files when pages are reprocessed or deleted.
- Preserved Markdown subheadings (`##`–`######`) and Obsidian image embeds (`![[...]]`) during task conversion.

## v0.11.0

- Added a page-level OCR cache based on rendered PDF page hashes.
- Added incremental Local Ollama OCR so unchanged pages can reuse cached Markdown.
- Added incremental Hybrid Marker + Ollama OCR for the Ollama text layer.
- Added Marker low-memory defaults for 16 GB Macs.
- Changed Hybrid Marker + Ollama so Marker runs only on changed pages when cache information is available.
- Skipped Marker entirely when no pages changed.
- Made Marker failures non-fatal; Supsidian now keeps Ollama OCR text even if Marker fails.
- Added optional Ollama model unloading after each processed note to free memory on 16 GB Macs.
