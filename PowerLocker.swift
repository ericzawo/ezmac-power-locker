// ezmac Power Locker
// Menu bar switch that locks the screen once this Mac has been on battery for the chosen
// delay (1, 5 or 10 minutes). The countdown starts when AC power is removed and is cancelled
// if power returns or protection is switched off.
//
//   Left-click the padlock:           turn protection on/off (closed padlock = on).
//   Right-click / Control-click:      choose 1, 5 or 10 minutes, or quit.
//   Every launch starts with protection ON and 1 minute selected.
//   Terminal: `touch ~/.unpluglock-paused` turns it off, `rm ~/.unpluglock-paused` turns it on.
//
// Event-driven: no polling. Idle CPU is effectively zero.
import AppKit
import IOKit.ps
import ServiceManagement

let appName = "ezmac Power Locker"
let defaultDelaySeconds = 60
let delayChoices = [60, 300, 600]          // 1, 5, 10 minutes
var lockDelaySeconds = defaultDelaySeconds // reset to 1 minute on every launch

let pauseFile = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".unpluglock-paused").path
let supportDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/\(appName)")
let logURL = supportDir.appendingPathComponent("power-locker.log")

func mmss(_ secs: Int) -> String { String(format: "%d:%02d", secs / 60, secs % 60) }
func minutesText(_ secs: Int) -> String { secs == 60 ? "1 minute" : "\(secs / 60) minutes" }

let logHandle: FileHandle? = {
    try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: logURL.path) {
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
    }
    let h = try? FileHandle(forWritingTo: logURL)
    _ = try? h?.seekToEnd()
    return h
}()

func log(_ s: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
    if let d = line.data(using: .utf8) { try? logHandle?.write(contentsOf: d) }
}

typealias LockFn = @convention(c) () -> Int32
let loginFw = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW)
let lockSym = loginFw.flatMap { dlsym($0, "SACLockScreenImmediate") }

func onAC() -> Bool {
    guard let src = IOPSGetProvidingPowerSourceType(nil)?.takeRetainedValue() else { return true }
    return (src as String) == kIOPMACPowerKey
}

func lockNow() {
    if let sym = lockSym {
        _ = unsafeBitCast(sym, to: LockFn.self)()
        log("Still on battery after countdown -> screen locked")
    } else {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["displaysleepnow"]
        try? p.run()
        log("Still on battery after countdown -> display slept (fallback)")
    }
}

final class Controller: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var wasOnAC = onAC()
    var countdown: Timer?
    var remaining = 0
    var lastKnownEnabled: Bool?
    var homeWatch: DispatchSourceFileSystemObject?

    var enabled: Bool { !FileManager.default.fileExists(atPath: pauseFile) }

    func start() {
        // Every launch: protection on, 1 minute.
        try? FileManager.default.removeItem(atPath: pauseFile)
        lockDelaySeconds = defaultDelaySeconds

        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        lastKnownEnabled = enabled
        refreshIcon()
        watchHomeFolder()
        setUpLoginItemOnce()
        log("\(appName) started. On AC: \(wasOnAC). Enabled: \(enabled). Delay: \(lockDelaySeconds)s")
        if enabled && !wasOnAC { startCountdown() }
        if CommandLine.arguments.contains("--about") { showAbout() }
    }

    // Add to Login Items the first time the app runs. After that, the user's choice in
    // System Settings > General > Login Items is respected (we don't re-add it).
    func setUpLoginItemOnce() {
        let key = "loginItemSetUp"
        let svc = SMAppService.mainApp
        if !UserDefaults.standard.bool(forKey: key) {
            do {
                try svc.register()
                UserDefaults.standard.set(true, forKey: key)
                log("Added to Login Items")
            } catch {
                log("Could not add to Login Items: \(error.localizedDescription)")
            }
        }
        log("Login item status: \(describe(svc.status))")
    }

    func describe(_ s: SMAppService.Status) -> String {
        switch s {
        case .enabled: return "enabled"
        case .requiresApproval: return "requires approval in System Settings"
        case .notRegistered: return "not registered"
        case .notFound: return "not found"
        @unknown default: return "unknown"
        }
    }

    // The kernel wakes us only when something is added to or removed from ~,
    // so terminal toggles are picked up with zero polling.
    func watchHomeFolder() {
        let fd = open(FileManager.default.homeDirectoryForCurrentUser.path, O_EVTONLY)
        guard fd >= 0 else { log("Could not watch home folder"); return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        src.setEventHandler { [weak self] in self?.syncExternalToggle() }
        src.setCancelHandler { close(fd) }
        src.resume()
        homeWatch = src
    }

    func syncExternalToggle() {
        let e = enabled
        guard e != lastKnownEnabled else { return }
        lastKnownEnabled = e
        applyEnabledChange(e, source: "terminal")
    }

    @objc func clicked() {
        if let ev = NSApp.currentEvent,
           ev.type == .rightMouseUp || ev.modifierFlags.contains(.control) {
            showMenu()
            return
        }
        if enabled {
            FileManager.default.createFile(atPath: pauseFile, contents: nil)
        } else {
            try? FileManager.default.removeItem(atPath: pauseFile)
        }
        lastKnownEnabled = enabled
        applyEnabledChange(enabled, source: "menu bar")
    }

    func showMenu() {
        let menu = NSMenu()
        let header = NSMenuItem(title: "Lock after on battery:", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for secs in delayChoices {
            let mi = NSMenuItem(title: minutesText(secs), action: #selector(pickDelay(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = secs
            mi.state = secs == lockDelaySeconds ? .on : .off
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        let about = NSMenuItem(title: "About \(appName)", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        let quit = NSMenuItem(title: "Quit \(appName)", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        // Attach only while open so a left-click still toggles instead of opening the menu.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    var aboutWindow: NSWindow?

    @objc func showAbout() {
        if aboutWindow == nil { aboutWindow = makeAboutWindow() }
        NSApp.activate(ignoringOtherApps: true)
        aboutWindow?.center()
        aboutWindow?.makeKeyAndOrderFront(nil)
    }

    func makeAboutWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 470),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "About \(appName)"
        w.isReleasedWhenClosed = false
        let v = w.contentView!

        let icon = NSImageView(frame: NSRect(x: 168, y: 378, width: 64, height: 64))
        icon.image = NSApp.applicationIconImage
        v.addSubview(icon)

        func label(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor = .labelColor) {
            let l = NSTextField(labelWithString: text)
            l.font = .systemFont(ofSize: size, weight: weight)
            l.textColor = color
            l.alignment = .center
            l.frame = NSRect(x: 20, y: y, width: 360, height: size + 8)
            v.addSubview(l)
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        label(appName, y: 344, size: 17, weight: .semibold)
        label("Version \(version)", y: 324, size: 11, weight: .regular, color: .secondaryLabelColor)
        // "Made by Eric Zaworski", with the name linking to his X profile.
        let credit = NSMutableAttributedString(string: "Made by ", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor])
        credit.append(NSAttributedString(string: "Eric Zaworski", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .link: URL(string: "https://x.com/ericzawo")!,
            .underlineStyle: NSUnderlineStyle.single.rawValue]))
        let center = NSMutableParagraphStyle(); center.alignment = .center
        credit.addAttribute(.paragraphStyle, value: center, range: NSRange(location: 0, length: credit.length))
        let creditField = NSTextField(labelWithAttributedString: credit)
        creditField.isSelectable = true
        creditField.allowsEditingTextAttributes = true   // makes the link clickable
        creditField.toolTip = "x.com/ericzawo"
        creditField.frame = NSRect(x: 20, y: 300, width: 360, height: 21)
        v.addSubview(creditField)

        let scroll = NSScrollView(frame: NSRect(x: 20, y: 20, width: 360, height: 268))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: scroll.contentSize.height))
        tv.isEditable = false
        tv.isSelectable = true
        tv.textContainerInset = NSSize(width: 8, height: 10)
        tv.autoresizingMask = [.width]
        tv.textStorage?.setAttributedString(aboutText())
        scroll.documentView = tv
        v.addSubview(scroll)
        return w
    }

    func aboutText() -> NSAttributedString {
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor]
        let head: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor]
        let mono: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
        let s = NSMutableAttributedString()
        func add(_ t: String, _ a: [NSAttributedString.Key: Any]) { s.append(NSAttributedString(string: t, attributes: a)) }

        add("What it does\n", head)
        add("Locks your Mac's screen if it stays unplugged from power for 1, 5 or 10 minutes, so a laptop taken while it's running is locked behind your password.\n\n", body)
        add("100% free\n", head)
        add("Free and open source. No ads, nothing for sale.\n\n", body)
        add("Your privacy\n", head)
        add("No accounts, no analytics, no tracking, and no internet connection of any kind. Nothing ever leaves your Mac. It keeps only a small activity log on your own computer.\n\n", body)
        add("Open source license (MIT)\n", head)
        add("""
        Copyright (c) 2026 Eric Zaworski

        Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

        The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

        THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.


        """, mono)
        let thanks = NSMutableParagraphStyle()
        thanks.alignment = .center
        add("Thank you for scrolling.", head.merging([.paragraphStyle: thanks]) { $1 })
        return s
    }

    @objc func quit() {
        log("Quit from menu")
        NSApp.terminate(nil)
    }

    @objc func pickDelay(_ sender: NSMenuItem) {
        let new = sender.tag
        guard new != lockDelaySeconds else { return }
        let old = lockDelaySeconds
        lockDelaySeconds = new
        log("Delay changed to \(new)s")
        if countdown != nil {   // keep the time already elapsed
            let elapsed = old - remaining
            remaining = max(new - elapsed, 1)
            log("Running countdown adjusted -> \(remaining)s left")
        }
        refreshIcon()
    }

    func applyEnabledChange(_ on: Bool, source: String) {
        log("Protection \(on ? "ENABLED" : "DISABLED") from \(source)")
        if !on {
            cancelCountdown(reason: "protection disabled")
        } else if !onAC() {
            startCountdown()   // already on battery: start protecting now
        }
        refreshIcon()
    }

    func powerChanged() {
        let nowAC = onAC()
        if wasOnAC && !nowAC {
            if enabled { startCountdown() } else { log("Power removed, protection off -> not locking") }
        } else if !wasOnAC && nowAC {
            if countdown != nil { cancelCountdown(reason: "power restored") } else { log("Power restored") }
        }
        wasOnAC = nowAC
    }

    func startCountdown() {
        countdown?.invalidate()
        remaining = lockDelaySeconds
        log("On battery -> will lock in \(lockDelaySeconds)s unless power returns")
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        countdown = t
        refreshIcon()
    }

    func tick() {
        remaining -= 1
        if remaining <= 0 {
            countdown?.invalidate(); countdown = nil
            if onAC() { log("Power back at timer end -> not locking") }
            else if !enabled { log("Disabled at timer end -> not locking") }
            else { lockNow() }
        }
        refreshIcon()
    }

    func cancelCountdown(reason: String) {
        guard countdown != nil else { return }
        countdown?.invalidate(); countdown = nil
        log("Countdown cancelled (\(reason))")
        refreshIcon()
    }

    lazy var onImage: NSImage? = { let i = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "\(appName) on"); i?.isTemplate = true; return i }()
    lazy var offImage: NSImage? = { let i = NSImage(systemSymbolName: "lock.open", accessibilityDescription: "\(appName) off"); i?.isTemplate = true; return i }()
    var shownEnabled: Bool?

    func refreshIcon() {
        guard let b = item.button else { return }
        let e = enabled
        if shownEnabled != e {
            b.image = e ? onImage : offImage
            b.imagePosition = .imageLeading
            b.appearsDisabled = !e
            shownEnabled = e
        }
        if countdown != nil {
            b.title = " \(mmss(remaining))"
            b.toolTip = "\(appName): on battery, locking in \(mmss(remaining)). Click to turn off."
        } else {
            b.title = ""
            b.toolTip = e
                ? "\(appName) is ON: locks \(minutesText(lockDelaySeconds)) after the charger is removed. Click to turn off, right-click for options."
                : "\(appName) is OFF. Click to turn on, right-click for options."
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
let controller = Controller()
controller.start()

let ctx = Unmanaged.passUnretained(controller).toOpaque()
let callback: IOPowerSourceCallbackType = { ctx in
    Unmanaged<Controller>.fromOpaque(ctx!).takeUnretainedValue().powerChanged()
}
if let rls = IOPSNotificationCreateRunLoopSource(callback, ctx)?.takeRetainedValue() {
    CFRunLoopAddSource(CFRunLoopGetMain(), rls, .commonModes)
} else {
    log("Failed to register power-source notifications"); exit(1)
}
app.run()
