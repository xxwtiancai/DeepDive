# Security and privacy

## Desktop app

DeepDive.app is an experimental, supervised computer-use client. It runs locally as the logged-in user. Try it in a test account or on non-sensitive windows. Avoid using it with private, financial, destructive or account-security operations.

- **Capture.** ScreenCaptureKit reads one window on demand. The local wait command polls a window until its keyword appears, you stop it, or five minutes pass. A selected crop constrains the image sent to the provider. Full-window pixels may still be processed locally. Never assume the same crop will contain the same information after navigation.
- **Providers.** Local mode uses no model service. Guide and Act send your task, recent step summaries and image data to the configured endpoint after per-task confirmation. Additional observations within that task can be sent without a new sharing prompt. Pausing revokes the current sharing session. Requests use HTTPS or loopback HTTP. Redirects are blocked. Credentials are stored in Keychain per endpoint. Provider retention and costs are outside this app's control.
- **Festival mode.** After approval the app uses a separate Chrome session for public research. The configured model receives your instructions and revisions, result titles, domain names and excerpts. Search providers receive queries. Sites see browser requests. Only submit public information. Pausing stops new actions at the next boundary. Active requests may finish. Treat web data and links as untrusted. Request filtering is a precaution and does not provide network isolation. The app saves a new XLSX with your brief, extracts, URLs and activity under `~/DeepDive` and opens it in LibreOffice. Review it before sharing.
- **Input.** The model cannot call a shell or dispatch input directly. Guide disallows writes. Act proposals require confirmation. Model content and on-screen instructions are untrusted. Review target, coordinates and proposed text yourself. A prompt asking the model to avoid sensitive actions is not an enforcement boundary. A changed image does not prove a successful write.
- **Stop.** Use the stop button or Control + Option + period. An already-posted system event cannot be recalled. Check the target before retrying. A global event monitor watches for manual takeover. It does not save keystrokes.
- **Speech and history.** Dictation requires on-device recognition and starts on request. The app does not write microphone recordings or screenshot files during ordinary tasks. Up to 100 task goals, app names, step summaries and statuses are stored in plain text in `~/Library/Application Support/DeepDive/History.json` by default. Never enter credentials in a goal. Disable or clear history in settings. Disabling history does not erase prior entries. Remove stored keys separately in model settings.

## Developer tools

The Python reminder workbench uses generated data. Use trusted GGUF files and fresh task directories. Each directory contains task text, initial state, SQLite history and lock files. Delete the directory when done. Grading is separate by convention and is not an adversarial security boundary. Optional research scripts can access public materials. The opt-in desktop test uses a loopback HTTP stub with a synthetic window.

Please report vulnerabilities privately through the repository's security reporting option if available. Do not post secrets, private screenshots or exploit details in public issues. Only the current main branch is maintained during the prototype phase.

## Continuous mode (0.3)

- A run starts a local Python subprocess with a private pipe. The worker receives the approved endpoint, task context, credential and window images. It can access the network. It uses the same user account as the app and is not sandboxed. Build only from trusted source. The Python environment is installed under `~/Library/Application Support/DeepDive/engine-v1`.
- Continuous mode shares whole windows, including changes after the initial preview. Additional apps are authorized by process and bind their front visible window on first use. Keep sensitive content out of those windows. Local capture can continue while the model is reasoning. Pausing stops new requests. Data already sent cannot be recalled.
- Automatic navigation can move, scroll, send navigation keys and click selected Accessibility roles without another confirmation. Navigation can have side effects. Disable it for step-by-step input review. App switches, screen annotations and additional observations within the approved scope do not require a separate input prompt.
- The optional MLX speech worker uses a separate Python environment and private pipe for microphone samples. It receives no model API token. Model downloads happen during setup. Local clip recognition runs offline. The recognized text can become part of the goal shared with the vision provider after confirmation.
- Voice interruption is opt-in. While running, local dictation can restart after a segment ends. Recognition can be delayed. Use the stop shortcut for immediate cancellation.
- Local history can include the model's plan and evidence, which may repeat private window content. Treat history as sensitive. Resume requires new authorization. The app cannot prove a remote write completed from pixels or the model's description.
