# TailRove changelog

## [1.12.0](https://github.com/TailRove/TailRove/releases/tag/v1.12.0) · Keyboard switching and trackpad scrolling

- **Switch keyboards on the remote Mac.** Right-click the viewer’s keyboard button and choose **Switch Input Source with Caps Lock**. This works even if you use Caps Lock as Hyper locally. The remote Mac needs TailRemote Server 2.6.2 or later, a non-Latin input source and Caps Lock switching enabled.
- **Trackpad scrolling.** TailRove tells compatible servers when a scroll gesture continues or carries momentum after you lift your fingers. Older servers keep their previous scrolling behavior.
- The shared viewer code recognizes Windows touch capabilities. The Mac trackpad still controls the pointer and gestures.

## [1.11.0](https://github.com/TailRove/TailRove/releases/tag/v1.11.0) · Smoother playback and easier Mac setup

### Smoother video over Wi-Fi

- **Balanced** and **Smooth** now space out video frames that arrive together after a brief network pause. **Interactive** still shows frames immediately.
- Click a toolbar measurement to see frame spacing, pauses over 80 ms and WebRTC freezes. Connection details separate the requested bitrate, the server limit and actual traffic. **Copy for AI** puts a redacted report and a troubleshooting question on your clipboard. Nothing uploads automatically.

### Easier setup

- **Set Up Another Mac** shares the official TailRemote Server installation page through AirDrop, Copy Link or the macOS share menu. The link contains no connection details.
- **Set Up Remote Access** explains when this Mac needs the separate, third-party server. After you install it, return to TailRove to see **Open TailRemote Server**. Hide the suggestion permanently or restore it in **Settings → General**.
- Sidebar actions now have consistent spacing. Drag the floating toolbar by its grip or double-click the grip to center it. The viewer recognizes more remote cursor shapes.

### TailRemote Server 2.6 compatibility

- **Direct Network** supports verified TLS. Compare the full host key on the remote Mac before confirming it. Use a passcode or request approval when the server offers it. Saved pairings remember the verified key. Older servers retain trusted LAN passcode support over HTTP.
- **Data Saver** and **Low Data** use TailVision when available. Physical resolution changes identify the active viewer and reconnect automatically when the host requests it.
- **Tailscale only** restricts WebRTC network adapters and checks the actual media route. Continuity detects a replaced Tailscale interface and refreshes its listener.

### TailRove Continuity preview

- Connect to the same desktop from a Mac, iPhone and iPad with compatible TailRove builds. Additional devices join as viewers. Choose **Sessions → Take Control** to switch devices without an invitation. The controller can disconnect another viewer with **Kick**. The list disappears when only one viewer remains.
- Each device keeps its own video settings, including HEVC and HDR on supported displays. **Sessions** shows one entry per device, even when viewing multiple displays. Only the controller can use input, audio, clipboard, file transfers and display controls. Disconnect other viewers before removing a virtual display.
- Keep TailRove running alongside TailRemote Server 2.5.1 or later on the remote Mac. Use the same Tailscale account on all devices. Each viewer must authenticate separately. The Mac download does not include the compatible mobile builds.

## [1.10.3](https://github.com/TailRove/TailRove/releases/tag/v1.10.3) · Hourly update checks

- TailRove now checks for updates every hour while running. Restarting the app preserves the remaining wait. Choose **Settings → General** to turn automatic checks off.
- Future updates come from the [TailRove organization](https://github.com/TailRove/TailRove). Versions 1.8.0 through 1.10.2 can still install this update from the original repository, even after newer versions ship. Once TailRove reopens, check again for the latest version.
- New Homebrew installations can use `brew install --cask tailrove/tap/tailrove`. Existing installations keep working. Your saved Macs, permissions and signing identity stay in place.

## [1.10.2](https://github.com/mriverodorta/TailRove/releases/tag/v1.10.2) · A familiar face in the menu bar

- Look for the folded R in your Mac’s menu bar. It follows light and dark mode.
- The [setup guide](https://tailrove.com/#install) shows which app to put on each Mac and how to connect.
- Choose **Download TailRove for Mac (Apple silicon)** on GitHub for a new installation. Existing users can choose **TailRove → Check for Updates…**. The updater still recognizes the same files, even if you skipped a release.
- The updater can also recognize a shorter installer name on future GitHub releases. It still checks the file size, SHA-256 and signing identity.

## [1.10.1](https://github.com/mriverodorta/TailRove/releases/tag/v1.10.1) · Midnight Ribbon installer

- Open the new Midnight Ribbon disk image and drag TailRove along the curved gold arrow to Applications. Finder shows just the app and the Applications shortcut.
- Both the disk image and the Mac app carry Apple notarization tickets. The app keeps its ticket after you copy it out of the installer.
- Existing users can choose **TailRove → Check for Updates…**. The updater handles installation without opening the Finder window. No changes to the remote Mac’s server are necessary.

## [1.10.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.10.0) · Display previews and Remote Spaces

### Displays and desktops

- Choose a display from live thumbnails in **Displays**. Active streams reuse decoded frames while the menu is open. Previews slow down under load or in Low Power Mode.
- Select a display in Combined view to target **Playback** and **Remote Spaces** without closing the other streams. Use **Display settings → Remember on this display** to save playback preferences.
- Hover over a virtual display and click **×** to remove it. TailRove asks for confirmation and checks the display again before removal.
- Jump to a desktop with the numbered shortcuts under **Remote Spaces**. The active desktop is highlighted. The row only appears when the selected display has multiple confirmed desktops.
- See a small preview of the current desktop and the last view of other desktops visited during this session. Unseen desktops show their numbers.

### Optional desktop sharing

- To enable desktop shortcuts, update TailRove on both Macs. On the remote Mac, select the approved viewer in **Settings → Access** and enable **Share desktop order and active Space**.
- To preview inactive desktops, separately enable **Share inactive desktop previews** and grant Screen Recording on the remote Mac. The open menu requests up to four previews per second over Tailscale, even with LAN video. These images stay in memory.
- Inactive capture uses an undocumented macOS interface. If unavailable, TailRove falls back to last-viewed previews or numbers. TailRemote Server needs no changes.

### Toolbar and connection details

- Pin the full-screen toolbar beside Disconnect without resizing video. Each viewer window remembers its pin until closed.
- Open viewing options, display preferences and stream settings directly from the toolbar. Select the computer name or network badge for server notices and wake controls.
- Find resolution controls in **Display settings**, layout and streaming in **Workspace settings**, and Korean/English switching in the keyboard button’s context menu.
- Open performance readings for charts, statistics and benchmarks. Each reading has a separate row with aligned columns. Hover to read longer values.

### Discovery and saved computers

- Discover keeps verified computers visible during refreshes. Saved computers keep their online dot and LAN or Tail label. Both lists recheck missing routes or devices before removing them.

### Local builds

- Development builds now use **TailRove Dev** and a teal and blue icon in Finder, Raycast, the Dock and Command-Tab. Public installations keep the TailRove name and icon.

## [1.9.4](https://github.com/mriverodorta/TailRove/releases/tag/v1.9.4) · Finder filename fix

- Rename an older `TailRemote Client.app` installation to `TailRove.app` on its first normal launch after updating. Keep it in the same Applications folder and preserve its signing identity and settings. Leave the original name in place if the destination is occupied or the rename is unsafe.
- Restore the previous filename if the viewer cannot restart under the new name. Shortcuts that use the old absolute path may need updating.

## [1.9.3](https://github.com/mriverodorta/TailRove/releases/tag/v1.9.3) · Toolbar layout fix

- Fix the split HDR10 label in the window title bar and floating full-screen toolbar. LAN or Tail now sits beside HDR10 or SDR in a separate pill.
- Keep both pills on one row when the media route or video range changes. Narrow windows show HDR for HDR10.

## [1.9.2](https://github.com/mriverodorta/TailRove/releases/tag/v1.9.2) · Apple notarization and automatic signing transition

- Download the Developer ID signed, Apple-notarized Mac viewer. Choose the image ending in `-notarized.dmg` for a manual installation.
- Update directly from public TailRove 1.8.0, 1.9.0 or 1.9.1. The original updater selects the required signing transition, even after skipping versions. The transition verifies and installs the bundled notarized viewer at the same path. macOS may request permission again.
- Keep separate recovery folders for TailRove.app and TailRemote Client.app. Restore the transition if the new launch check fails. Clean up verified predecessors after the viewer starts.
- Continue using the installed TailRemote Server. TailRemote Client 1.7.2 and earlier still need the manual migration because their old feed cannot follow the repository rename.

## [1.9.1](https://github.com/mriverodorta/TailRove/releases/tag/v1.9.1) · More reliable reconnects and session checks

- Keep verified device IDs when saving a discovered Mac, editing a LAN override or reconnecting. Stop if a known identity disappears or changes. Older hosts that never provided an ID remain supported.
- Recheck the active viewer group before clipboard transfers, file transfers, wake requests and display changes. Leave virtual displays alone if a host locks or changes identity.
- Preserve temporary monitor settings across automatic reconnects. Delay automatic video adjustments during a remote copy without blocking keyboard shortcuts.
- Reject incomplete physical display geometry and invalid session IDs. Handle extreme capture dimensions safely.
- Clear stale update offers when checking again. Explain the manual installation path when GitHub redirects an update check.

## [1.9.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.9.0) · Smarter discovery, automatic HDR and native pen input

- Detect both advertised routes on TailRemote Server 2.5.1. Confirm LAN listeners against HTTPS, recognize previously saved device IDs and warn when an address changes identity. Older servers keep their address-based checks.
- Send pressure, tilt, rotation and pen releases from a Mac drawing tablet when the host supports pen input. Use the display menu to switch Korean and English input on supported Macs.
- Verify Main10 hardware support before requesting HDR. An idle single physical display can reconnect automatically when the monitor changes. Data Saver and Low Data use SDR.
- Drop obsolete video jitter estimates on network changes. Diagnostics now distinguish requested color from received color and show startup retries, host capabilities and playback timing.
- Read matching clipboard text and formatting together. Keep private items local and handle links with empty text.
- When the first WebRTC connection stalls, the viewer starts the network checks on retry. This can restore video and controls when macOS delays incoming checks. Tailscale-only connections stay on Tailscale.
- Preserve unrelated files during update rollback and reject malformed macOS requirements before installing.
- Explain paused input in the toolbar, expose connection details to assistive controls and point workspace help to Settings → Access.
- Keep incomplete and canceled downloads out of the destination list. Verify the saved copy and refuse to replace existing files or links.
- Release Grab Audio with the correct display group on disconnect so the remote Mac can restore sound immediately.
- Request fresh host and clipboard data on every connection. Keep authentication cookies isolated to each LAN pairing and reject invalid session identifiers.

## [1.8.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.8.0) · TailRemote Client becomes TailRove

- Find the viewer under its new name, **TailRove**, with a new icon. Continue using your existing TailRemote Server.
- Keep the public signing identity, preferences, saved computers and encrypted LAN pairings. Existing installations can keep their original path.
- Open **About TailRove** in the app or menu bar companion for source, license and third-party notices.
- Share signaling, display models, input messages, network checks and media timing through the new Swift package, [TailRoveCore](Packages/TailRoveCore).

**Updating from 1.7.2 or earlier:** Use the in-app update during the transition. After the repository rename, quit the old viewer and [install TailRove manually](https://tailrove.com/#install). Use the same Applications folder. Avoid running both copies together. The image named `TailRemoteClient-1.8.0-arm64.dmg` is for the old updater. For manual installation, choose `TailRove-1.8.0-arm64.dmg`.

## [1.7.2](https://github.com/mriverodorta/TailRove/releases/tag/v1.7.2) · Display recovery, safer transfers and more accurate benchmarks

### Displays and playback

- Resume input after a slow display switch once the client verifies the picture. Keep checking if verification takes longer than ten seconds.
- Recalculate stream sizes when switching from Single to Combined or Separate Windows. A small window no longer limits the next display.
- Retry temporary resizing failures with increasing delays. Keep sizing and HDR checks available when a host rejects live frame rate changes.
- Restore Automatic quality gradually after congestion, even with occasional latency spikes.
- Keep valid display preferences when another record is unreadable. Preserve unknown settings and keep a recovery copy before replacing damaged data.
- Reserve Control-Option-Command-0 for Reset to Fit so the Hide All Viewers shortcut cannot take it over.

### Clipboard and files

- Show a retry notice when a remote copy expires. Keep newer local clipboard content intact.
- Reject files that changed after selection. Prepare one private temporary copy at a time for upload. Keep enough free space for the largest file.
- Check the active session during file batches. Stop remaining transfers if ownership changes.
- Check space on both the destination and temporary volumes when downloading to an external drive.

### Diagnostics

- Report stalled, idle and missing time separately. Include measured pauses in the time-weighted decoded frame rate.
- Label benchmarks that change route, display, resolution or profile. Exclude mixed and incomplete runs from the previous comparison.
- Record the longest frame gap even after the sample buffer fills.

## [1.7.1](https://github.com/mriverodorta/TailRove/releases/tag/v1.7.1) · Display preferences, safer connections and encrypted transfers

Open **Connection details** to adjust each display or compare 30-second benchmarks. To require encrypted file and clipboard requests with LAN video, open **Settings → Privacy** and reconnect.

### Connection safety and performance

- Check for existing viewers before connecting. Ask separately before taking over a session, reversing control or adding a desktop on a Mac without a display. Recheck ownership before negotiation.
- Keep usable displays when optional host details are unreadable. Keep input paused until a scaled physical or virtual picture matches the selected display.
- Adapt to sustained loss below 10 FPS during active video. Reset the latency baseline after a route change and use the current frame budget for decoder pressure. Retry temporary rate failures separately from video format failures.
- Retry a stalled WebRTC connection once before video or controls arrive. Keep Tailscale-only sessions on Tailscale.
- Use the latest pointer position during congestion, combine compatible trackpad scroll events and skip compressed HEVC payload runs when locating frame boundaries.

### Display and network controls

- Choose Low Data for 30 FPS, a 3 Mbps cap and up to 1080p on compatible hosts. Fit the Single stream to the local window or preserve text detail. Remember profile, playback mode, HDR and background behavior per display.
- Enable Actual pixels and pan with Option-scroll. Press Control-Option-Command-0 to reset to Fit. Pin the full-screen toolbar or show compact readings over video.
- Optionally lower the bandwidth of a covered viewer independently. Request a fresh picture when it returns.
- See peer details, refresh discovery on demand and request wake for eligible saved computers. See available server updates without installing them.
- Preview a local diagnostic report before copying. Run a 30-second benchmark and compare with the previous result in memory.

### Transfers

- Require verified HTTPS for file and clipboard requests while keeping trusted LAN video. LAN setup still uses HTTP unless you choose HTTPS setup or Tailscale only.
- Confirm application drops on supported Macs. Recheck the destination before delivery and report pending drops without replaying them.
- See item progress, throughput and completed items. Check download space, retry confirmed failures and keep existing files. Prepare clipboard images and copy downloads off the main thread.

## [1.7.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.7.0) · Adaptive streaming, display controls and file transfers

### Video and connection reliability

- Choose Automatic, Data Saver, Balanced, High Quality, Ultra or Custom per computer. Request 30, 60, 90 or 120 FPS and set a 1–50 Mbps cap. Switch profiles live in Connection details on compatible hosts.
- Adapt to sustained network, decoder and presentation pressure independently on each display. Ignore idle video and duplicate samples. Optionally reduce hidden streams to 30 FPS and up to 3 Mbps.
- Acknowledge the first picture and request fresh keyframes during recovery. Stop automatic reconnection when another viewer takes over, reverses control or locks the session.
- Inspect the remote refresh rate, requested limits, encoder, encoding time, HDR and reported Tailscale route in Connection details.
- Ignore unfamiliar optional display metadata. Development builds use local signed updates. Public builds continue to check GitHub.

### Displays, input and transfers

- Choose a host-provided physical resolution in Single view and restore the original mode. Request 60 Hz, 120 Hz or monitor matching when creating or resizing a virtual display.
- Follow remote cursor shapes, pinch to zoom and forward mouse back and forward buttons. Send committed Unicode text through the native input channel.
- Optionally send formatted text, files, folders and clipboard images. Drop items from Finder into the viewer or copy files in remote Finder to download them. Each file transfer requires confirmation and supports cancellation. Enable file transfers in **Settings → Privacy** and reconnect. LAN transfers use unencrypted HTTP. Choose Tailscale for encrypted transfers.
- Wake an eligible computer through a connected Tailscale host in Connection details. Local Wake on LAN remains available.

## [1.6.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.6.0) · HDR10, live stream resizing and audio sync

### TailRemote Server 2.5.0 compatibility

- The viewer requests 10-bit HEVC when the remote display advertises HDR and the viewing screen supports it. Both toolbars identify HDR video. Click a measurement to see the server version and the color format of each incoming stream.
- Turn off **Use HDR on compatible displays** in Settings or Computer Settings for SDR. Older hosts receive the original SDR offer. H.264 remains available when HEVC fails.
- Motion optimization and adaptive secondary video can now change stream size without reopening the connection. If the host cannot confirm the change, the client uses its previous reconnect path.
- A virtual display already present on the host takes priority over the saved resolution. The viewer can use a host-managed temporary display without taking ownership. It still recreates a missing extension from the saved workspace.
- When the host groups audio and video for WebRTC synchronization, playback drains the additional video buffer. Muting or releasing playback restores the selected buffering mode. Older hosts retain the previous playback behavior.

### Viewer focus

- The hide-and-restore shortcut now returns focus to the previous viewer when you switch back from a local app.

## [1.5.2](https://github.com/mriverodorta/TailRove/releases/tag/v1.5.2) · Hide all viewers and remember virtual resolutions

### Switch between remote and local work

- Press **Control-Option-Shift-Command-Escape** (Hyper–Escape) to hide all viewer windows together. Press it again from any app to restore them on their original monitors. Connections and virtual displays stay active.
- Hiding releases held keys and mouse buttons. The viewer restores focus to the previous desktop and can resume keyboard capture there.
- Choose **Settings → Input → Hide or show all remote windows** to record another shortcut, disable it or restore the default. You can also use **Window → Hide All Remote Windows**.

### Virtual desktops on separate monitors

- With **Match display size in full screen** enabled, a separate virtual desktop created by this connection matches its own monitor, including Sidecar and Retina scaling. The physical desktop keeps its resolution.
- Returning to a window keeps the matched resolution. Moving that window to a differently sized monitor updates the resolution after you finish dragging.
- With **Remember display layout** enabled, the client creates the virtual desktop at the matched resolution before restoring remote windows on reconnect. Manual presets stay separate.
- Fixed a pause in remote input after resizing when the server kept its previous video scale. The client now verifies the actual stream dimensions before resuming input.

## [1.5.1](https://github.com/mriverodorta/TailRove/releases/tag/v1.5.1) · Direct Network links and LAN recovery

- Paste the complete Direct Network link from TailRemote or enter just the passcode. The viewer checks the link against the selected computer’s address and port before sending the passcode. Existing pairings still work.
- If WebRTC stalls while checking network paths, the viewer can retry LAN once before switching to Tailscale. Both attempts share the original 15-second wait for video and controls. The retry does not resend your passcode.
- Click a toolbar measurement to open **Connection details**. The viewer reports a LAN retry and distinguishes connection, video and control timeouts.

## [1.5.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.5.0) · Remote Spaces and virtual display controls

### Remote Spaces and input

- Click the keyboard button or press **Control-Option-Shift-G** to capture shortcuts and gestures in a regular window or full screen. Leaving the viewer or switching apps pauses capture.
- Swipe left or right to switch Spaces on the remote display under the pointer. Swipe up for Mission Control or down for App Exposé. Configure trackpad behavior in **Settings → Input**.
- Use **Remote Spaces** in the display menu for the same actions without capture. The remote Mac must have the corresponding Mission Control keyboard shortcuts enabled.
- Switch displays with the numbered monitors without losing capture. In Separate Windows, capture follows the selected window. During a single-stream switch, the viewer discards input until the new picture arrives.
- Both toolbars now center each number inside its monitor icon and leave space between buttons.

### Virtual displays

- Choose **Displays → Add Virtual Display** to add a desktop without starting a second stream. Select its number to view it.
- New virtual displays match the remote main display by default, including Retina scaling. Choose a local monitor, preset or custom size instead. The client remembers the last successful choice for each computer.
- Use **Apply Resolution** to resize the existing virtual display in Single, Combined or Separate Windows. TailRemote supports one virtual display at a time. An extended desktop pauses automatic full-screen matching.
- Choose **Remove Virtual Display** to close the extra desktop, including one left behind after a lost connection. The client checks for other viewers first. macOS may move windows to the remaining display.

### Video guides

Watch the 3-minute, 36-second [product tour](https://mriverodorta.github.io/TailRemoteClient/) or search [25 short tutorials](https://mriverodorta.github.io/TailRemoteClient/#tutorials) by title or narration. Each video includes AI narration and optional English captions. Jump to any of the tour’s 21 chapters and resume where you left off. The site loads video only on request.

[Compare with 1.4.0](https://github.com/mriverodorta/TailRove/compare/v1.4.0...v1.5.0)

## [1.4.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.4.0) · Multi-display recovery and access controls

### Workspaces and displays

- Reopen separate windows on their previous local monitors with their relative sizes, positions and full-screen states. Newly saved layouts check physical display identities and start in Single if the remote set changes.
- Check shared screen positions before reopening extra streams. Manual arrangement remains available without a reply.
- Pause input to an interrupted secondary display and try to reconnect that stream independently. Close the pane if the display disappears.
- Retry workspace saves when the remote client responds late. Report unconfirmed saves and verify final window positions after moving them.
- Recover individual workspace settings without resetting unrelated choices. Preserve disabled options and unknown settings when possible.

### Playback and performance

- Compare native and delivered pixels, host, decoded and displayed FPS, idle periods and bandwidth for each display. Check total throughput in the main diagnostics panel.
- Optionally adapt secondary streams under sustained load. Use **Preserve detail** to exempt a display. Quality changes briefly reconnect the affected stream.
- Share concurrent status requests, reuse recent companion checks and reduce repeated Accessibility queries.

### Access, audio and input

- Choose one approved viewer in **Settings → Access**. Grant screen positions, workspace control and Grab Audio independently.
- Enable **Allow Grab Audio across multiple displays** separately on the remote client. It starts off. Only the primary stream carries audio. Layout changes preserve your playback preference.
- Keep clipboard actions in order across panes of the same computer. Copying a remote file prevents another pane from pasting unrelated local text.
- Choose Hyper or literal F20 during keyboard capture in **Settings → Input**.

### Connections and updates

- Distinguish reachable LAN services from saved pairings. Inspect the reason for connection fallback in diagnostics.
- Read a short release summary, follow download progress and cancel a download. Stage a verified manual update for the next normal quit.

[Compare with 1.3.0](https://github.com/mriverodorta/TailRove/compare/v1.3.0...v1.4.0)

## [1.3.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.3.0) · Virtual displays and workspaces

- Choose **Combined** to see both desktops together or **Separate Windows** to put each desktop on its own local monitor.
- Match the new virtual display to the second local monitor’s size and Retina scaling. Start in full screen to open both windows full screen. Existing virtual displays keep their settings.
- Drag supported windows between desktops in either layout with the optional remote client.
- Switch to **Single** or close the extra window to stop its video while keeping the desktop and its windows available. A normal disconnect removes the temporary display and returns its windows to the main screen.
- Reopen the last compatible layout on reconnect, even after quitting the viewer. The viewer can recreate the virtual display automatically.
- Restore still-open windows to the recreated desktop with the optional remote client. Positions adapt to a different monitor size. Manage all three preferences independently under **Displays → Workspace for this Mac**.
- Fix extra windows opening on the main monitor. Wait for temporary display cleanup before closing the connection or quitting.

[Compare with 1.2.0](https://github.com/mriverodorta/TailRove/compare/v1.2.0...v1.3.0)

## [1.2.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.2.0) · Simultaneous displays

- View multiple remote screens simultaneously in **Combined** or **Separate Windows**. Switch layouts without reconnecting. Extended Sidecar displays work when the host reports them separately.
- Control each display with its own pointer coordinates. Use the numbered shortcuts to focus windows or return to one screen from Combined.
- Target 60 FPS per screen with **Optimize multiple displays for motion**. The client can request smaller video streams for large desktops. Single view restores full resolution. Turn off the option in the display menu to retain native detail.
- Keep the first display playing while additional displays negotiate their WebRTC connections. Balanced and Smooth spread late frame batches over the available playback time independently on each screen.
- Keep standard remote audio on one stream. Multiple displays suspend virtual matching and release Grab Audio. Choose **Automatic** to resume display matching.

Open the arrow beside the numbered monitors to choose a layout. No server changes are required.

[Compare with 1.1.0](https://github.com/mriverodorta/TailRove/compare/v1.1.0...v1.2.0)

## [1.1.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.1.0) · Multiple displays

- **Switch screens from either toolbar.** Click a numbered monitor in a window or in full screen. The resolution moves to the selected screen with a short animation. The viewer respects Reduce Motion.
- **Find the right screen.** Open the arrow beside the monitors to see names, the main display and a clickable diagram. An iPad extending the remote Mac through Sidecar can appear here too.
- **Use the keyboard.** Control-Command-1 through 9 select a display, even during keyboard capture. Control-Command-0 resumes automatic display matching. The viewer pauses remote input until a new frame arrives.
- **Choose where to start.** Use **Start on** to save a preferred physical display per computer. If that screen is missing, the viewer opens the main display and keeps your preference. Switching screens during a session leaves that preference alone.
- **Match your desk.** Drag screens in **Arrange** to save a local diagram without changing the remote Mac’s settings. For automatic positions, run 1.1.0 on both Macs. On the remote Mac, approve the viewer for Grab Audio under **Settings → Audio**, then enable **Settings → Display → Share screen positions with the approved viewer**. Sharing is off by default and does not start audio.

The viewer shows one remote screen at a time. Switching works with TailRemote Server alone. No server changes are required.

[Compare with 1.0.0](https://github.com/mriverodorta/TailRove/compare/v1.0.0...v1.1.0)

## [1.0.0](https://github.com/mriverodorta/TailRove/releases/tag/v1.0.0) · First stable release

- Discover and save Macs over Tailscale and trusted local networks.
- Control a native remote desktop in a window or full screen, with keyboard capture and text clipboard sync.
- Use automatic virtual display matching, audio playback, stream diagnostics and signed updates.
- Optionally install the client on the remote Mac for window management and Grab Audio.
