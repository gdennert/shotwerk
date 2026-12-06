#!/usr/bin/env python3
"""Builds the Shotwerk user manual: HTML with screenshots and numbered callouts -> PDF (via Google Chrome).

Usage:   python3 docs/manual/build.py
Output:  docs/Shotwerk-Manual.pdf

Screenshots live in docs/images (Retina, 2 px per point). Callout targets below are given
in points of the respective screenshot (= pixel size / 2).
"""
import pathlib
import struct
import subprocess

HERE = pathlib.Path(__file__).resolve().parent
DOCS = HERE.parent
IMAGES = DOCS / "images"
OUT_HTML = HERE / "manual.html"
OUT_PDF = DOCS / "Shotwerk-Manual.pdf"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

VERSION = "1.0"
ACCENT = "#1F9D6B"      # Shotwerk green
ARROW = "#E5383B"       # red callouts, like the editor's default colour


def png_size(name):
    """Size in points (Retina screenshots → half the pixel size)."""
    data = (IMAGES / name).read_bytes()[16:24]
    w, h = struct.unpack(">II", data)
    return w / 2, h / 2


def figure(image, callouts, caption, width="100%", margin=90):
    """callouts: (nr, x, y, side) – side 'r'/'l'/'t'/'b' puts the badge outside the image on that side
    at the same y (or x), or (bx, by) for a freely placed badge."""
    W, H = png_size(image)
    ml = margin if any(c[3] == "l" for c in callouts) else 12
    mr = margin if any(c[3] == "r" for c in callouts) else 12
    mt = margin if any(c[3] == "t" for c in callouts) else 12
    mb = margin if any(c[3] == "b" for c in callouts) else 12
    parts = []
    for nr, x, y, side in callouts:
        if side == "r":
            bx, by = W + margin * 0.6, y
        elif side == "l":
            bx, by = -margin * 0.6, y
        elif side == "t":
            bx, by = x, -margin * 0.6
        elif side == "b":
            bx, by = x, H + margin * 0.6
        else:
            bx, by = side
        parts.append(
            f'<line x1="{bx}" y1="{by}" x2="{x}" y2="{y}" class="arrow-bg"/>'
            f'<line x1="{bx}" y1="{by}" x2="{x}" y2="{y}" class="arrow" marker-end="url(#tip)"/>'
            f'<circle cx="{bx}" cy="{by}" r="15" class="badge"/>'
            f'<text x="{bx}" y="{by + 5.5}" class="badge-nr">{nr}</text>'
        )
    svg = f"""
<svg viewBox="{-ml} {-mt} {W + ml + mr} {H + mt + mb}" class="fig-svg" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <marker id="tip" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="4.5" markerHeight="4.5" orient="auto-start-reverse">
      <path d="M0,0 L10,5 L0,10 z" fill="{ARROW}"/>
    </marker>
  </defs>
  <image href="../images/{image}" x="0" y="0" width="{W}" height="{H}"/>
  {''.join(parts)}
</svg>"""
    return f'<figure style="width:{width}">{svg}<figcaption>{caption}</figcaption></figure>'


def legend(items, cols=2):
    rows = "".join(
        f'<li><span class="nr">{nr}</span><div><b>{title}</b> – {text}</div></li>'
        for nr, title, text in items
    )
    return f'<ol class="legend" style="columns:{cols}">{rows}</ol>'


def keys(*k):
    return " ".join(f"<kbd>{x}</kbd>" for x in k)


# ---------------------------------------------------------------- figures

fig_menu = figure(
    "menu.png",
    [
        (1, 12, 54, "l"),
        (2, 12, 114, "l"),
        (3, 12, 161, "l"),
        (4, 12, 208, "l"),
        (5, 12, 240, "l"),
    ],
    "Fig. 1 – The Shotwerk menu in the menu bar, with the Quick Settings submenu.",
    width="78%",
)

fig_region = figure(
    "region.png",
    [
        (1, 236, 330, "l"),
        (2, 790, 512, "r"),
        (3, 800, 640, "r"),
    ],
    "Fig. 2 – Selecting a region: the selection, the size label and the magnifier.",
    width="88%",
)

fig_region_hint = figure(
    "region-hint.png",
    [(4, 108, 50, "l")],
    "The hint bar at the bottom of the screen.",
    width="78%",
)

fig_picker = figure(
    "picker.png",
    [],
    "Fig. 3 – The destination menu that appears after a capture.",
    width="46%",
)

fig_editor = figure(
    "editor.png",
    [
        (1, 68, 47, "t"),
        (2, 160, 47, "t"),
        (3, 225, 47, "t"),
        (4, 340, 47, "t"),
        (5, 180, 76, "r"),
        (6, 22, 330, "l"),
        (7, 120, 864, "b"),
        (8, 1000, 260, "r"),
    ],
    "Fig. 4 – The image editor with a few typical annotations.",
)

fig_effects = figure(
    "effects.png",
    [],
    "Fig. 5 – The Effects menu.",
    width="40%",
)

fig_settings_general = figure("settings-general.png", [
    (1, 512, 131, "r"), (2, 540, 190, "r"), (3, 530, 400, "r"), (4, 545, 438, "r"), (5, 232, 535, "r"),
], "Fig. 6 – Settings › General.", width="62%")

fig_settings_capture = figure("settings-capture.png", [], "Fig. 7 – Settings › Capture.", width="62%")
fig_settings_output = figure("settings-output.png", [
    (1, 550, 131, "r"), (2, 552, 175, "r"), (3, 545, 348, "r"), (4, 530, 446, "r"),
], "Fig. 8 – Settings › Output.", width="62%")
fig_settings_dest = figure("settings-destinations.png", [], "Fig. 9 – Settings › Destinations.", width="62%")


# ---------------------------------------------------------------- content

body = f"""
<section class="cover">
  <div class="cover-text">
    <img src="../images/icon.png" class="cover-icon" alt="">
    <p class="kicker">User Manual</p>
    <h1>Shotwerk</h1>
    <p class="lead">The screenshot tool for the Mac, modeled on Greenshot. Capture a region, a window or the
    whole screen, annotate it in a fast editor and send it wherever it needs to go.</p>
  </div>
  <img src="../images/editor.png" class="cover-img" alt="">
  <p class="cover-foot">Version {VERSION} · December 2026 · macOS 15 or later · Apple silicon</p>
</section>

<section>
  <h2>1 Getting started</h2>
  <p>Shotwerk lives in the <b>menu bar</b>. Press a keyboard shortcut, select what you want to capture, and
  Shotwerk hands the image to the destination of your choice – the built-in editor, the clipboard, a file,
  the printer or another app.</p>
  <ul>
    <li><b>Region, window, full screen</b> and <b>last region</b> – each with its own global shortcut</li>
    <li>Freeze-frame selection with <b>magnifier</b>, pixel-exact size display and window detection</li>
    <li><b>Image editor</b> with rectangle, ellipse, line, arrow, freehand, text, speech bubble, counter,
    highlighter, obfuscation (pixelate/blur) and crop – every object stays editable</li>
    <li><b>Effects</b> such as drop shadow, torn edges, border, grayscale, rotate and resize</li>
    <li>Automatic <b>file names</b> with date, time, window title and counter</li>
    <li>English and German user interface</li>
  </ul>

  <h3>Installation</h3>
  <ol class="steps">
    <li>Open <code>Shotwerk-{VERSION}.dmg</code> and drag <b>Shotwerk</b> onto the <b>Applications</b> folder.
    With <a href="https://brew.sh">Homebrew</a> a single line does the same:
    <code>brew trust --cask gdennert/tap/shotwerk &amp;&amp; brew install --cask gdennert/tap/shotwerk</code></li>
    <li>Start Shotwerk from the Applications folder. A short welcome message shows the shortcuts; Shotwerk then
    appears as an icon in the menu bar. It has no Dock icon unless an editor window is open.</li>
    <li>The first capture asks for <b>Screen Recording</b> permission. Click <i>Open System Settings</i>, turn on
    Shotwerk under <i>Privacy &amp; Security › Screen &amp; System Audio Recording</i> and restart Shotwerk.</li>
    <li>Optional: turn on <i>Launch at login</i> in the settings (chapter 5).</li>
  </ol>

  <h3>Default shortcuts</h3>
  <table class="keys">
    <tr><td>{keys("⌥", "⇧", "4")}</td><td>Capture Region</td><td>Drag a rectangle or click a window</td></tr>
    <tr><td>{keys("⌥", "⇧", "5")}</td><td>Capture Window</td><td>The active window, or pick one with a click</td></tr>
    <tr><td>{keys("⌥", "⇧", "3")}</td><td>Capture Full Screen</td><td>The screen with the mouse pointer, or all screens</td></tr>
    <tr><td>{keys("⌥", "⇧", "6")}</td><td>Capture Last Region</td><td>Repeats the previous region without selecting</td></tr>
  </table>
  <p class="hint">All four shortcuts can be changed in the settings – function keys such as F13 work without a
  modifier key. The macOS shortcuts ⇧⌘3/4/5 stay untouched.</p>
</section>

<section>
  <h2>2 The menu bar menu</h2>
  {fig_menu}
  {legend([
      (1, "Capture commands", "the same actions as the shortcuts; the current shortcut is shown on the right."),
      (2, "Capture Screen", "with several displays: capture one particular screen or all screens."),
      (3, "Open images", "load an image from the clipboard or from a file into the editor."),
      (4, "Quick Settings", "choose the destinations and switch mouse pointer, window shadow, magnifier and camera sound on or off."),
      (5, "Settings, About, Quit", "open the settings window (chapter 5) or quit Shotwerk."),
  ])}
</section>

<section>
  <h2>3 Capturing</h2>
  <h3>Region</h3>
  <p>After {keys("⌥", "⇧", "4")} the screen freezes and darkens. Everything you see is the state at the moment of
  the shortcut – menus and tooltips included.</p>
  {fig_region}
  {fig_region_hint}
  {legend([
      (1, "Selection", "drag a rectangle. The selected area is shown bright, the rest stays dark."),
      (2, "Size", "the width and height in pixels next to the pointer."),
      (3, "Magnifier", "8× zoom with crosshair for pixel-exact edges (can be turned off)."),
      (4, "Hint bar", "the most important keys at a glance."),
  ])}
  <table class="faq">
    <tr><td>Click (without dragging)</td><td>Captures the window under the pointer</td></tr>
    <tr><td>{keys("Space")}</td><td>Switches between region mode and window mode</td></tr>
    <tr><td>{keys("←")} {keys("→")} {keys("↑")} {keys("↓")}</td><td>Moves the pointer by one pixel; {keys("⏎")} starts or ends the selection there</td></tr>
    <tr><td>{keys("Esc")}</td><td>Cancels</td></tr>
  </table>

  <h3>Window</h3>
  <p>{keys("⌥", "⇧", "5")} captures the frontmost window directly – including its shadow, if enabled. With
  <i>Select window interactively</i> (Settings › Capture) you click the window you want instead; the window under
  the pointer is highlighted. Windows are captured on their own, even if other windows cover them.</p>

  <h3>Full screen and last region</h3>
  <p>{keys("⌥", "⇧", "3")} captures the screen with the mouse pointer or all screens as one image – depending on
  Settings › Capture. {keys("⌥", "⇧", "6")} captures the same region as last time, which is ideal for series
  of screenshots of the same area.</p>

  <h3>After the capture: destinations</h3>
  <p>What happens with the image depends on the destinations you have chosen (Settings › Destinations or
  Quick Settings). Several destinations can be active at the same time.</p>
  <div class="two">
    {fig_picker}
    <table class="faq slim">
      <tr><td>Choose destination (menu)</td><td>Shows the menu on the left after every capture. Takes precedence over the others.</td></tr>
      <tr><td>Open in image editor</td><td>Opens the editor (chapter 4). Also used when nothing is selected.</td></tr>
      <tr><td>Copy to clipboard</td><td>Paste it anywhere with ⌘V.</td></tr>
      <tr><td>Save directly</td><td>Saves to the output folder with an automatic file name.</td></tr>
      <tr><td>Save as…</td><td>Asks for name, folder and format.</td></tr>
      <tr><td>Print…</td><td>Opens the print dialog.</td></tr>
    </table>
  </div>
  <p class="hint">The destination menu also offers <i>Open With</i> (any app that can open images) and
  <i>Share</i> (Mail, Messages, AirDrop …).</p>
</section>

<section>
  <h2>4 The image editor</h2>
  {fig_editor}
  {legend([
      (1, "Save, Save as, Copy, Print", "save the image, copy it to the clipboard or print it."),
      (2, "Open with, Share", "pass the image to another app or share it."),
      (3, "Undo / Redo", "every change can be undone (⌘Z / ⇧⌘Z)."),
      (4, "Effects and zoom", "the Effects menu and zoom out, actual size, zoom in, zoom to fit."),
      (5, "Property bar", "colours, line width, font, size, shadow … of the current tool or the selected objects."),
      (6, "Tools", "drawing tools; below them: insert image and delete selection."),
      (7, "Status bar", "image size, zoom level, number of selected objects and file path."),
      (8, "Annotations", "rectangle, arrow, counters, text marker and pixelation – all of them stay editable."),
  ])}
</section>

<section>
  <h3>Tools</h3>
  <table class="tools">
    <tr><th>Tool</th><th>Key</th><th>How to use</th></tr>
    <tr><td>Select</td><td>{keys("Esc")}</td><td>Click an object to select it, drag to move it, drag the handles to resize. ⇧-click adds to the selection, dragging on an empty area selects several objects. Double-click edits text.</td></tr>
    <tr><td>Rectangle / Ellipse</td><td>{keys("R")} / {keys("E")}</td><td>Drag a box; hold ⇧ for a square or circle. Line colour, fill (can be switched off), width and shadow.</td></tr>
    <tr><td>Line / Arrow</td><td>{keys("L")} / {keys("A")}</td><td>Drag; ⇧ snaps to 45° steps. Arrowheads at the start, end, both or none.</td></tr>
    <tr><td>Freehand</td><td>{keys("F")}</td><td>Draw while holding the mouse button.</td></tr>
    <tr><td>Text</td><td>{keys("T")}</td><td>Click or drag a box, then type. Font, size, bold, italic, text and background colour, border. {keys("Esc")} ends editing.</td></tr>
    <tr><td>Speech bubble</td><td>{keys("S")}</td><td>Like text, with a tail – move the tail with its handle.</td></tr>
    <tr><td>Counter</td><td>{keys("I")}</td><td>Every click places the next number (1, 2, 3 …). Deleting a counter renumbers the others.</td></tr>
    <tr><td>Highlight</td><td>{keys("H")}</td><td>Text marker, highlight area (darkens the rest), gray surroundings, or magnify (1.5× to 4×).</td></tr>
    <tr><td>Obfuscate</td><td>{keys("O")}</td><td>Pixelate or blur passwords, e-mail addresses and other private data. The strength is adjustable.</td></tr>
    <tr><td>Crop</td><td>{keys("C")}</td><td>Drag the area to keep, then {keys("⏎")} or double-click. {keys("Esc")} cancels.</td></tr>
  </table>

  <h3>Working with objects</h3>
  <ul>
    <li><b>Move precisely:</b> arrow keys move the selection by 1 pixel, with ⇧ by 10 pixels.</li>
    <li><b>Change style later:</b> select objects and change colour, width or font in the property bar.
    Shotwerk remembers the last style per tool.</li>
    <li><b>Edit menu:</b> cut, copy, paste, duplicate (⌘D), delete (⌫) and select all (⌘A). Copied objects can be
    pasted into another editor window.</li>
    <li><b>Object menu:</b> bring forward/backward (⌘] / ⌘[), bring to front/send to back (⇧⌘] / ⇧⌘[).</li>
    <li><b>Insert image</b> (⇧⌘I): adds another picture, e.g. a logo, as a movable object.</li>
  </ul>

  <div class="keep">
  <h3>Effects</h3>
  <div class="two">
    {fig_effects}
    <div>
      <p>Effects change the whole image and can be undone like everything else:</p>
      <ul>
        <li><b>Drop Shadow</b> and <b>Torn Edges</b> – the classic Greenshot look</li>
        <li><b>Border</b> in the current line colour</li>
        <li><b>Grayscale</b>, <b>Invert Colors</b></li>
        <li><b>Rotate Left / Right</b> (⌘L / ⌘R in the menu)</li>
        <li><b>Resize …</b> in percent</li>
        <li><b>Auto Crop</b> removes uniform borders</li>
      </ul>
    </div>
  </div>
  </div>

  <h3>Saving and closing</h3>
  <p>⌘S saves to the output folder using the file name pattern (or to the file the image was opened from);
  ⇧⌘S asks for name and format. ⇧⌘C copies the finished image to the clipboard. When you close an unsaved
  image, Shotwerk asks whether to save it – this question can be turned off.</p>
</section>

<section>
  <h2>5 Settings</h2>
  <p>Open the settings from the menu bar menu (<i>Settings …</i>) or with ⌘, while an editor is in front.</p>
  <div class="two">
    {fig_settings_general}
    <div>
      {legend([
          (1, "Shortcuts", "click a field and press the new combination. Function keys (F13 …) work without a modifier; Esc cancels. If another app or macOS already uses a key, a warning appears below."),
          (2, "Remove", "ⓧ clears the shortcut."),
          (3, "Launch at login", "starts Shotwerk silently in the menu bar."),
          (4, "Language", "System language, Deutsch or English. Takes effect after <i>Restart Now</i>."),
          (5, "Reset tool colors", "restores the default style of all tools."),
      ], cols=1)}
    </div>
  </div>
  <div class="two">
    {fig_settings_capture}
    <div>
      <ul>
        <li><b>Capture mouse pointer</b> – includes the pointer in full-screen and region captures.</li>
        <li><b>Play camera sound</b> after every capture.</li>
        <li><b>Show magnifier</b> during region selection.</li>
        <li><b>Capture window shadow</b> – window captures with the soft macOS shadow on a transparent background.</li>
        <li><b>Select window interactively</b> – off: the shortcut captures the active window; on: you click the window.</li>
        <li><b>Full screen capture</b> – the screen with the mouse pointer or all screens.</li>
      </ul>
    </div>
  </div>
</section>

<section>
  <div class="two">
    {fig_settings_output}
    <div>
      {legend([
          (1, "Folder", "where <i>Save directly</i> and ⌘S store images."),
          (2, "File name", "pattern with placeholders, see the table below. A “/” creates subfolders."),
          (3, "Image format", "PNG, JPEG, TIFF or HEIC; for JPEG and HEIC also the quality."),
          (4, "Behavior", "copy the file path after saving; ask before closing an unsaved editor."),
      ], cols=1)}
    </div>
  </div>
  <table class="faq slim">
    <tr><td><code>${{YYYY}}</code> <code>${{YY}}</code> <code>${{MM}}</code> <code>${{DD}}</code></td><td>Year (4 or 2 digits), month, day</td></tr>
    <tr><td><code>${{hh}}</code> <code>${{mm}}</code> <code>${{ss}}</code></td><td>Hour, minute, second</td></tr>
    <tr><td><code>${{title}}</code></td><td>Title of the captured window or app</td></tr>
    <tr><td><code>${{user}}</code></td><td>Your user name</td></tr>
    <tr><td><code>${{NUM}}</code></td><td>A running six-digit counter</td></tr>
  </table>
  <p class="hint">Example: <code>${{YYYY}}/${{MM}}/${{DD}} ${{hh}}_${{mm}}_${{ss}}-${{title}}</code> stores each day's screenshots in
  their own folder. If a file already exists, Shotwerk appends “(2)”, “(3)” …</p>

  <div class="two">
    {fig_settings_dest}
    <p>The <b>Destinations</b> tab contains the same choices as <i>Quick Settings</i> in the menu bar menu – see
    “After the capture” in chapter 3.</p>
  </div>
</section>

<section>
  <h2>6 Tips and troubleshooting</h2>
  <table class="faq">
    <tr><td>The capture shows only the desktop background</td>
        <td>Shotwerk lacks the Screen Recording permission. Turn it on under <i>System Settings › Privacy &amp;
        Security › Screen &amp; System Audio Recording</i> and restart Shotwerk.</td></tr>
    <tr><td>A shortcut does not react</td>
        <td>Another app uses the same combination – the settings then show a warning. Choose a different shortcut.</td></tr>
    <tr><td>F14 or F15 cannot be recorded</td>
        <td>macOS uses them for screen brightness. Turn these shortcuts off under <i>System Settings › Keyboard ›
        Keyboard Shortcuts… › Display</i> (the button in Shotwerk's settings opens the page).</td></tr>
    <tr><td>A PC keyboard's “Print Screen” key</td>
        <td>On most PC keyboards it sends F13 – simply record it as a shortcut.</td></tr>
    <tr><td>The wrong language is shown</td>
        <td>Settings › General › Language, then <i>Restart Now</i>.</td></tr>
  </table>

  <h3>Automation</h3>
  <p>Shotwerk can be controlled with URLs, e.g. from Shortcuts, Alfred, Raycast, Stream Deck or the Terminal
  (<code>open shotwerk://region</code>):</p>
  <table class="faq slim">
    <tr><td><code>shotwerk://region</code></td><td>Capture Region</td></tr>
    <tr><td><code>shotwerk://window</code></td><td>Capture Window</td></tr>
    <tr><td><code>shotwerk://fullscreen</code> · <code>shotwerk://all</code></td><td>Full screen · all screens</td></tr>
    <tr><td><code>shotwerk://last</code></td><td>Capture Last Region</td></tr>
    <tr><td><code>shotwerk://clipboard</code></td><td>Open the clipboard image in the editor</td></tr>
    <tr><td><code>shotwerk://settings</code></td><td>Open the settings</td></tr>
  </table>
  <p class="hint">You can also drop image files onto Shotwerk or choose <i>Open With › Shotwerk</i> in the Finder.</p>

  <h3>About Shotwerk</h3>
  <p>Shotwerk is an independent, native macOS app written in Swift. It is inspired by the open-source Windows tool
  <i>Greenshot</i> and follows its workflow, but contains no Greenshot code. Settings are stored in the macOS
  preferences of <code>com.dennert.shotwerk</code>.</p>
</section>
"""

css = f"""
@page {{ size: A4; margin: 15mm 15mm 15mm 15mm; }}
* {{ box-sizing: border-box; }}
body {{ font-family: -apple-system, "SF Pro Text", "Helvetica Neue", Arial, sans-serif; color: #1d1d1f;
       font-size: 10.2pt; line-height: 1.45; margin: 0; }}
h1 {{ font-size: 56pt; margin: 0; letter-spacing: -1.5px; }}
h2 {{ font-size: 19pt; margin: 0 0 8pt; padding-bottom: 4pt; border-bottom: 2px solid {ACCENT}; }}
h3 {{ font-size: 12.5pt; margin: 13pt 0 4pt; }}
section {{ page-break-before: always; }}
section.cover {{ page-break-before: auto; display: flex; flex-direction: column; height: 265mm; }}
.cover-icon {{ width: 30mm; margin-top: 14mm; }}
.kicker {{ color: {ACCENT}; font-weight: 700; text-transform: uppercase; letter-spacing: 2px; margin: 8mm 0 2pt; }}
.lead {{ font-size: 13.5pt; color: #444; max-width: 155mm; }}
.cover-img {{ width: 100%; border-radius: 10px; margin-top: 10mm; box-shadow: 0 6px 24px rgba(0,0,0,.18); }}
.cover-foot {{ margin-top: auto; color: #888; font-size: 9pt; }}
figure {{ margin: 6pt auto 4pt; break-inside: avoid; }}
.keep {{ break-inside: avoid; }}
.fig-svg {{ width: 100%; height: auto; display: block; }}
.arrow {{ stroke: {ARROW}; stroke-width: 2.4; }}
.arrow-bg {{ stroke: white; stroke-width: 6; opacity: .85; }}
.badge {{ fill: {ARROW}; stroke: white; stroke-width: 2.5; }}
.badge-nr {{ fill: white; font: 700 16px -apple-system, Helvetica, Arial, sans-serif; text-anchor: middle; }}
figcaption {{ font-size: 8.5pt; color: #6e6e73; text-align: center; margin-top: 3pt; }}
ol.legend {{ list-style: none; padding: 0; margin: 6pt 0; column-gap: 8mm; font-size: 9.3pt; }}
ol.legend li {{ display: flex; gap: 6pt; margin-bottom: 5pt; break-inside: avoid; }}
ol.legend .nr {{ flex: 0 0 auto; width: 16pt; height: 16pt; border-radius: 50%; background: {ARROW}; color: white;
               font-weight: 700; font-size: 8.5pt; display: flex; align-items: center; justify-content: center; }}
ol.steps li {{ margin-bottom: 4pt; }}
.hint {{ color: #48484a; font-size: 9.3pt; }}
.two {{ display: flex; gap: 7mm; align-items: flex-start; break-inside: avoid; margin-top: 6pt; }}
.two > figure {{ flex: 0 0 auto; margin: 0; }}
.two > div, .two > p, .two > table {{ flex: 1; }}
code {{ font-family: Menlo, monospace; font-size: 8.8pt; background: #f2f2f7; padding: 1px 4px; border-radius: 3px; font-variant-ligatures: none; font-feature-settings: "liga" 0, "calt" 0; }}
kbd {{ font-family: -apple-system, Helvetica, sans-serif; font-size: 8.8pt; border: 1px solid #c7c7cc; border-bottom-width: 2px;
       border-radius: 4px; padding: 0 5px; background: #fafafa; white-space: nowrap; }}
table {{ border-collapse: collapse; width: 100%; font-size: 9.4pt; margin: 4pt 0; }}
table td, table th {{ border-top: 1px solid #e5e5ea; padding: 4.5pt 6pt; vertical-align: top; text-align: left; }}
table th {{ border-top: none; color: #6e6e73; font-weight: 600; font-size: 8.8pt; }}
table.keys td:first-child {{ width: 30%; white-space: nowrap; }}
table.keys td:nth-child(2) {{ font-weight: 600; width: 26%; }}
table.faq td:first-child {{ width: 38%; font-weight: 600; }}
table.faq.slim td:first-child {{ width: auto; }}
table.tools td:first-child {{ width: 22%; font-weight: 600; }}
table.tools td:nth-child(2) {{ width: 13%; white-space: nowrap; }}
"""

OUT_HTML.write_text(f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>Shotwerk – User Manual</title>
<style>{css}</style></head><body>{body}</body></html>
""", encoding="utf-8")

subprocess.run([
    CHROME, "--headless=new", "--disable-gpu", "--no-pdf-header-footer",
    "--allow-file-access-from-files", f"--print-to-pdf={OUT_PDF}", OUT_HTML.as_uri(),
], check=True, capture_output=True)
print("PDF:", OUT_PDF)
