# macOS terminal benchmark

Run the benchmark from a logged-in Apple Silicon desktop at a fixed refresh rate. Use the official Ghostty release bundle and a Smoosh release bundle built from the checkout being measured. The runner alternates Smoosh and Ghostty across five pairs. It writes JSON with the run settings, individual samples, median and range, and failures.

```sh
./scripts/build-app release
./scripts/benchmarks/run --ghostty /path/to/Ghostty.app > terminal-benchmark.json
```

Keep both terminals on the same display and avoid interacting with the benchmark windows. The launcher creates a fresh private home and Zsh profile for each process, disables shell integration and asks Ghostty to use the grid discovered from Smoosh. The reported grid is read from the PTY. The runner verifies Ghostty’s signature before launching it. The compiler builds the benchmark fixtures in temporary storage. The optional `--smoosh` argument accepts a different release bundle. Match the build’s backend and font when comparing runs. The runner only closes processes it launched and any tmux server on its own private socket.

## What the timer measures

| Metric | Measurement |
| --- | --- |
| Fresh launch | Start immediately before launching the bundled executable. Stop when the raw-mode fixture receives an exact cursor-position reply from the terminal parser. The fixture replaces Zsh from the disposable `.zshenv`, before user startup scripts. The measurement includes the minimal Zsh trampoline and uses fresh processes with ordinary OS caches. A tmux run uses client attachment as the ready point and includes the host startup. |
| App-side key delivery | Time immediately before AppKit dispatches a literal `a` in Smoosh to the first successful one-byte read at the PTY slave. The runner loads a small local AppKit probe into the ad hoc release bundle at launch. Where macOS already permits event posting, Ghostty can be sampled from a process-scoped Quartz event to the same byte. That path also includes event delivery to the app. Each trial requests 20 keys. |
| Throughput | Offer 20 MiB of fixed-width ASCII lines with ANSI colors to the PTY. Time from the first write through the exact cursor-position reply placed after all the data. The report includes writer wall time and writer CPU time. The difference helps identify time blocked on the PTY. A tmux run measures delivery through the tmux parser and can coalesce output before the app sees it. |
| Scrolling during output | The fixture appends 240 distinct lines at 120 lines per second while following the tail. Count changes in the terminal interior of the owned window using ScreenCaptureKit. Frames are sampled in memory and only change timestamps are retained. The result is observed capture cadence, which can undercount actual presentation. History scrolling by pointer or trackpad remains a separate workload. |
| Settled idle CPU | Wait one second after the last output and sample process CPU counters over three seconds. One fully busy core counts as 100%. When Smoosh creates a host, add CPU used by its private tmux server and attach client to the app’s CPU. |

Capture uses the screen recording access already granted to the launching process. The runner reports scrolling as unavailable if it cannot verify capture from the start through the end of the workload. It also reports unavailable input when the Smoosh probe has no key window or macOS denies Ghostty event posting. A slow sampler and a missed presentation both lower observed scrolling cadence.

## Reference run

The direct-PTY reference run used an Apple M5 MacBook Air (Mac17,3, 10 CPU cores, 24 GB RAM), macOS 27.2.1 (26B131), and an external display at 3360 × 1890 points and 120 Hz. Both apps used the bundled 14 pt JetBrains Mono and an observed **105 × 30** PTY grid. Smoosh’s outer window was 900 × 588 points and Ghostty’s was 895 × 591 points. [Ghostty font configuration](https://ghostty.org/docs/config)

Smoosh was built with `scripts/build-app release` for arm64 using Swift 6.4.2, from `c17cceb91bee9db2754006660371098038cc8d0e90b34ccc13df7ffdb1ea3387`. The comparison was signed Ghostty 1.4.0 stable, Zig 0.17.0 `.fast`, CoreText, Metal and kqueue. One-minute load averages at the start and end were 2.92 and 2.65. Five alternating pairs completed with zero trial errors and zero failed Smoosh key deliveries.

Each cell shows median [min–max]. The key row combines 100 samples. Other rows summarize five independent trials per app.

| Metric | Smoosh | Ghostty 1.4.0 | #1 target outcome |
| --- | ---: | ---: | --- |
| Fresh launch (ms) | 172.0 [168.4–476.9] | 168.4 [159.5–176.2] | All five Smoosh trials under 500 ms |
| Key delivery (ms) | 0.041 [0.024–0.700] | Unavailable | All 100 Smoosh keys under 8 ms |
| Parsed throughput (MiB/s) | 288.0 [235.0–345.1] | 350.8 [259.9–353.5] | Smoosh median 17.9% below Ghostty, missing the 10% target |
| Tail-follow cadence (changed frames/s) | 96.3 [92.9–101.4] | 103.3 [91.9–105.8] | Both observed ranges below 120 Hz |
| Settled idle CPU (% of one core) | 0.0054 [0.0023–0.0058] | 0.0062 [0.0025–0.0077] | All five Smoosh trials below 1% |

Smoosh’s key p95 was 0.093 ms. Ghostty’s signed bundle stayed intact and macOS denied process-scoped key posting on this machine. The run used fresh processes and an ordinary OS cache. Separate setup runs observed two additional target misses, one 563 ms Smoosh launch and one 11.1 ms key.

Both apps spent nearly all throughput wall time writing or waiting to write the 20 MiB stream. The writer used 34–45 ms of CPU over about 57–85 ms of wall time. The median throughput miss applies to this workload. The ranges overlap and the measurement combines renderer, parser and kernel costs. Capture can undercount changed frames, so the observed scroll miss remains inconclusive as a display-presentation result.

These runs were taken before the tmux host. A hosted run includes the server and attach client in idle CPU and reports the backend per trial. Its parser acknowledgment and client-attachment markers limit comparison to the direct-PTY launch and throughput rows.

## Remaining measurements

The early single-window build has no pane creation or live workspace switching to time. Test those paths once they open a new input-ready pane or return focus to a running workspace. Add clay decoration on/off runs and check for continuous rendering at idle when the decoration and its controls land.
