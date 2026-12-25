# Adapted by DeepDive from MiG-NJU/MiniSkydive 5af5911 (Apache-2.0).
from dataclasses import dataclass, field

@dataclass
class ContextConfig:
    max_tokens: int = 131072  # 128K context window (auto-clamped if server advertises a smaller max_model_len)
    reserve_output_tokens: int = 4096
    evict_high_ratio: float = 0.90
    rollover_idle_ratio: float = 0.85  # Proactive rollover + background KV re-prefill once model output stops
    evict_target_ratio: float = 0.50  # Keep ~50% recent fast/slow interaction tail + compacted summary on rollover
    pin_prefix_tokens: int = 0  # 0 = lock System Prompt only (optional >0 pins earliest N tokens)
    keep_initial_frame: bool = False  # False = avoid pinning stale hours-old screenshots in 7x24 sessions
    compact_evicted_summary: bool = True
    prefill_on_rollover: bool = True
    max_summary_chars: int = 3200
    image_token_estimate: int = 900
    runs_dir: str = "runs"
    persistent_desktop_memory: bool = False
    desktop_memory_id: str = "desktop"
    restore_recent_memory: bool = False


@dataclass
class AgentConfig:
    max_steps_per_task: int = 36
    fast_burst_max_steps: int = 12  # Fast closed-loop steps before escalating to slow planner/verifier
    reflect_mode: str = "smart"  # "smart" (skip slow only for pure non-GUI Q&A; ALWAYS verify GUI tasks) | "always"
    coord_space: str = "pixel"  # "pixel" (native WxH screenshot pixels) | "normalized" (0..1000)
    device_target: str = "auto"  # "auto" (macos/windows/linux host) | "macos" | "windows" | "linux" | "android" ("phone")
    adb_serial: str = ""  # Optional Android ADB device serial (e.g. "emulator-5554" or "192.168.1.20:5555")
    adb_path: str = "adb"
    dry_run: bool = True
    virtual_cursor: bool = True  # Show smooth click-through AI virtual pointer overlay on desktop shells
    post_action_settle_ms: int = 250
    post_action_fresh_timeout_ms: int = 400
    auto_capture_screen: bool = False
    # Continuous visual screen-change trigger (audio + vision dual-driven)
    proactive_screen_watch: bool = False
    watch_min_interval_s: float = 0.6
    watch_min_change_ratio: float = 0.03
    watch_post_action_cooldown_s: float = 0.8
    active_stream_min_interval_s: float = 0.12
    active_stream_min_change_ratio: float = 0.012
    think_frame_interval_ms: int = 180
    watch_max_edge: int = 1470
    jpeg_quality: int = 65
    # Streaming partial-speech speculative early execution
    early_action_on_partial: bool = True
    early_action_min_chars: int = 3
    early_action_max_per_utterance: int = 5

    slow_max_tool_rounds: int = 3

@dataclass
class AppConfig:
    context: ContextConfig = field(default_factory=ContextConfig)
    agent: AgentConfig = field(default_factory=AgentConfig)
