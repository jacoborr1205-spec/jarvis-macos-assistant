# Jarvis — macOS desktop assistant

Experimental native Swift assistant for Apple Silicon Macs running macOS 26 or later. Includes local command planning, speech input, application control, document workflows and optional Notion integration.

## Features

- Native macOS interface and voice input.
- Local command planning, window and application control.
- Document inquiry, study workflows and timers.
- Optional Codex and Notion integrations.

## Requirements

Apple Silicon, macOS 26+, Xcode command line tools. Interactive features may require explicit microphone, accessibility or screen recording permissions.

## Build and test

Install Xcode command line tools. Run `bash build.sh --check` to compile and run the included checks without installing the application. Review macOS accessibility and microphone permissions before using interactive features.

To install after reviewing the source, run `bash build.sh`. The app is installed at `~/Applications/JarvisPublic.app`. The build is locally ad-hoc signed, not notarized.

## Privacy and limitations

Agenda, memory and Codex state use the JarvisPublic application support directory. Optional model requests can send selected context to the configured backend. Review permissions and avoid sensitive documents. Live integrations require separate credentials and are not covered by offline tests.

## Configuration

Optional integrations require your own account and configuration. Notion identifiers and URLs are read from JARVIS_AGENDA_SOURCE, JARVIS_SYNC_PAGE, JARVIS_MEMORY_SOURCE, JARVIS_AGENDA_URL, JARVIS_SUBJECT_URL, JARVIS_SYNC_URL, JARVIS_INTEGRATION_URL, JARVIS_MEMORY_URL, JARVIS_HOME_NOTION_URL and JARVIS_SUBJECTS_JSON. Set JARVIS_SCHOOL_DOMAIN to your school account domain. Study page IDs use JARVIS_STUDY_* variables. Never commit credentials.

This is a development snapshot, not a production-ready release.

## Optional Codex backend
Install the official Codex CLI following https://github.com/openai/codex. Jarvis looks for it in /opt/homebrew/bin or /usr/local/bin, or uses JARVIS_CODEX_PATH. Authenticate separately with `CODEX_HOME="$HOME/Library/Application Support/JarvisPublic/Codex" codex login`. The public build uses a separate application and Codex state directory.

## License
MIT; see LICENSE. Third-party tools retain their own licenses.
