// The Send Feedback window: a message, how bad it is, and below it everything that will be
// sent. Send sends what is shown there, nothing else. Also lists reports that still wait.
import AppKit

struct FeedbackHost {
    var facts: () -> FeedbackFacts
    var log: () -> String                                  // the app's log; only FeedbackSteps reads it
    var names: (@escaping ([String], Bool) -> Void) -> Void   // connections, servers and users to hide; false: not all could be read
    var openMail: (URL) -> Void
}

final class FeedbackWindow: NSObject, NSWindowDelegate, NSTextViewDelegate {
    static let width: CGFloat = 520
    let window: NSWindow
    let message = NSTextView()
    let preview = NSTextView()
    let impacts: [NSButton] = FeedbackReport.Impact.allCases.map { NSButton(title: $0.title, target: nil, action: nil) }
    let withSteps = NSButton(checkboxWithTitle: "Include what the app did in the last 7 days", target: nil, action: nil)
    let status = NSTextField(wrappingLabelWithString: "")
    let send = NSButton(title: "Send", target: nil, action: nil)
    let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    let mail = NSButton(title: "Send by Email Instead", target: nil, action: nil)
    let waiting = NSStackView()
    private let host: FeedbackHost
    private let outbox: FeedbackOutbox
    private var facts = FeedbackFacts(), steps: [String] = [], names: [String] = [], opened = Date(), id = FeedbackReport.newID()
    private var busy = false, namesKnown = false, namesNote = "", showing = 0
    private(set) var draft: FeedbackReport?

    init(_ host: FeedbackHost, outbox: FeedbackOutbox) {
        self.host = host
        self.outbox = outbox
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: FeedbackWindow.width + 40, height: 560),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Send Feedback"
        window.isReleasedWhenClosed = false
        window.delegate = self

        let intro = FeedbackWindow.note("Tell us what happened, what you expected, or what you'd like the app to do. Please leave out passwords, codes and names; the app hides the ones it recognizes.")
        message.delegate = self
        message.font = .systemFont(ofSize: NSFont.systemFontSize)
        message.isRichText = false
        message.importsGraphics = false
        message.allowsUndo = true
        message.setAccessibilityLabel("Your message")
        preview.isEditable = false
        preview.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        preview.textColor = .secondaryLabelColor
        preview.setAccessibilityLabel("Everything that is sent")
        for (n, b) in impacts.enumerated() {
            b.setButtonType(.pushOnPushOff)
            b.bezelStyle = .rounded
            b.tag = n
            b.target = self
            b.action = #selector(impactPicked(_:))
        }
        let row = NSStackView(views: [NSTextField(labelWithString: "How bad is it?")] + impacts)
        withSteps.state = .on
        withSteps.toolTip = "A list of steps and results with their times, in fixed words. The log itself is never sent."
        for (b, action) in [(withSteps, #selector(stepsPicked)), (send, #selector(sendPressed)), (cancel, #selector(cancelPressed)), (mail, #selector(mailPressed))] {
            b.target = self
            b.action = action
        }
        send.keyEquivalent = "\r"
        cancel.keyEquivalent = "\u{1b}"
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.isSelectable = false
        status.preferredMaxLayoutWidth = FeedbackWindow.width
        waiting.orientation = .vertical
        waiting.alignment = .leading
        waiting.spacing = 6
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [mail, gap, cancel, send])
        let all = NSStackView(views: [intro, FeedbackWindow.scroll(message, height: 110), row, withSteps,
                                      NSTextField(labelWithString: "This is everything that is sent:"), FeedbackWindow.scroll(preview, height: 190),
                                      status, buttons, waiting])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 10
        all.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        for v in [intro, status, buttons, waiting] { v.widthAnchor.constraint(equalToConstant: FeedbackWindow.width).isActive = true }
        window.contentView = all
        window.autorecalculatesKeyViewLoop = true
        outbox.changed = { [weak self] in self?.showWaiting() }
        say("")
        mail.isHidden = true
        showWaiting()
    }

    func show() {
        if !window.isVisible {
            prepare()
            window.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(message)
    }

    // reads everything once, so what is shown stays what is sent; a message not sent yet stays
    func prepare() {
        showing += 1
        guard !busy else { return showWaiting() }   // the report being sent stays on the screen
        let now = showing
        facts = host.facts()
        opened = Date()
        steps = FeedbackSteps.list(host.log(), now: opened)
        namesKnown = false
        namesNote = ""
        rest()
        update()
        host.names { [weak self] n, all in self?.know(n, all: all, for: now) }
        // the company's servers or Check Point may not answer
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self = self, self.showing == now, !self.namesKnown else { return }
            self.namesNote = "Looking up the names to hide…"
            self.rest()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            if let self = self, !self.namesKnown { self.know([], all: false, for: now) }
        }
        showWaiting()
    }

    func know(_ n: [String], all: Bool, for opening: Int? = nil) {
        names = Array(Set(names + n))   // what was known before stays hidden
        guard opening == nil || opening == showing else { return }
        namesKnown = true
        namesNote = all ? "" : "Not all names could be looked up. Please check the text below for names and servers."
        if !busy { rest() }
        update()
    }

    var impact: FeedbackReport.Impact? { impacts.first { $0.state == .on }.map { FeedbackReport.Impact.allCases[$0.tag] } }

    func update() {
        let d = FeedbackReport(message: message.string, names: names, impact: impact, facts: facts,
                               steps: withSteps.state == .on ? steps : nil, written: opened, id: id)
        draft = d
        if preview.string != d.preview { preview.string = d.preview }
        send.isEnabled = !busy && namesKnown && !d.message.isEmpty
        message.isEditable = !busy
        (impacts + [withSteps]).forEach { $0.isEnabled = !busy }
        impacts.forEach { $0.bezelColor = $0.state == .on ? .controlAccentColor : nil }
    }

    private func say(_ text: String, _ color: NSColor = .secondaryLabelColor) {
        status.stringValue = text
        status.textColor = color
        status.isHidden = text.isEmpty
        fit()
    }

    // nothing to say, except perhaps about the names
    private func rest() { say(namesNote, namesNote.hasPrefix("Not") ? .systemOrange : .secondaryLabelColor) }

    private func clear() {
        message.string = ""
        message.undoManager?.removeAllActions()   // they belong to the text that is gone
        impacts.forEach { $0.state = .off }
        id = FeedbackReport.newID()
        mail.isHidden = true
    }

    // MARK: actions

    func textDidChange(_ n: Notification) {
        if status.stringValue != namesNote { rest() }
        update()
    }
    @objc private func impactPicked(_ b: NSButton) {
        impacts.forEach { if $0 !== b { $0.state = .off } }
        update()
    }
    @objc private func stepsPicked() { update() }
    @objc private func cancelPressed() { window.close() }

    @objc private func sendPressed() {
        update()
        guard send.isEnabled, let d = draft else { return }
        busy = true
        update()
        say("Sending…")
        outbox.send(d) { [weak self] r in
            guard let self = self else { return }
            self.busy = false
            switch r {
            case .sent:
                self.clear()
                self.say("Sent. Thank you.", .systemGreen)
                let now = self.showing
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    if self.showing == now, self.message.string.isEmpty { self.window.close() }
                }
            case .next:
                self.clear()
                self.say("Saved. It will be sent in a moment.")
            case .notKept:
                self.mail.isHidden = false
                self.say("Not sent, and it could not be saved on this Mac. Try again later, or send it by email.", .systemRed)
            case .kept:
                self.clear()
                self.say("Saved. It will be sent when you're online.")
            case .full:
                self.mail.isHidden = false
                self.say("\(FeedbackOutbox.maxReports) reports are waiting already. Delete one below, or send this one by email.", .systemRed)
            case .refused(let why):
                self.id = FeedbackReport.newID()
                self.mail.isHidden = false
                self.say("Not sent: \(why)", .systemRed)
            }
            self.update()
        }
    }

    @objc private func mailPressed() {
        update()
        guard namesKnown, !busy, let d = draft, !d.message.isEmpty, let u = FeedbackService.mail(d.preview, subject: d.subject) else { return }
        host.openMail(u)
    }

    // MARK: reports that wait

    private func showWaiting() {
        waiting.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let kept = outbox.kept.filter { !(busy && $0.id == draft?.id) }
        waiting.isHidden = kept.isEmpty
        if !kept.isEmpty { waiting.addArrangedSubview(NSTextField(labelWithString: "Waiting to be sent:")) }
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        for k in kept {
            let old = outbox.isOld(k)
            let why = old ? "too old, not sent" : k.stopped ?? (outbox.sending == k.id ? "sending…" : f.string(from: k.written))
            let text = NSTextField(labelWithString: "\(k.firstWords) (\(why))")
            text.lineBreakMode = .byTruncatingMiddle
            text.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            text.setContentHuggingPriority(.init(1), for: .horizontal)
            let buttons = [("Send Now", #selector(rowSend(_:)), !old), ("Email", #selector(rowMail(_:)), old || k.stopped != nil), ("Delete", #selector(rowDelete(_:)), true)]
                .filter { $0.2 }.map { t, a, _ -> NSButton in
                    let b = NSButton(title: t, target: self, action: a)
                    b.controlSize = .small
                    b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                    b.identifier = NSUserInterfaceItemIdentifier(k.id)
                    b.isEnabled = outbox.sending != k.id
                    return b
                }
            let row = NSStackView(views: [text] + buttons)
            waiting.addArrangedSubview(row)
            row.widthAnchor.constraint(equalToConstant: FeedbackWindow.width).isActive = true
        }
        fit()
    }

    private func kept(_ b: NSButton) -> KeptFeedback? { outbox.kept.first { $0.id == b.identifier?.rawValue } }
    @objc private func rowSend(_ b: NSButton) { if let k = kept(b) { outbox.sendNow(k.id) } }
    @objc private func rowDelete(_ b: NSButton) { if let k = kept(b) { outbox.delete(k.id) } }
    @objc private func rowMail(_ b: NSButton) {
        if let k = kept(b), let u = FeedbackService.mail(k.text, subject: k.subject) { host.openMail(u) }
    }

    func windowWillClose(_ n: Notification) {
        if !busy { rest() }
        outbox.deleteOld()   // they were shown, with Email next to them
    }

    // MARK: building

    // the top edge stays where it is
    private func fit() {
        guard let v = window.contentView else { return }
        v.layoutSubtreeIfNeeded()
        var f = window.frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: FeedbackWindow.width + 40, height: v.fittingSize.height)))
        f.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - f.height)
        if f != window.frame { window.setFrame(f, display: true) }
    }

    private static func note(_ text: String) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: text)
        t.isSelectable = false
        t.preferredMaxLayoutWidth = width
        return t
    }

    private static func scroll(_ t: NSTextView, height: CGFloat) -> NSScrollView {
        let s = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        s.hasVerticalScroller = true
        s.borderType = .bezelBorder
        t.frame = NSRect(origin: .zero, size: s.contentSize)
        t.autoresizingMask = [.width]
        t.isVerticallyResizable = true
        t.textContainerInset = NSSize(width: 4, height: 6)
        t.textContainer?.widthTracksTextView = true
        s.documentView = t
        s.widthAnchor.constraint(equalToConstant: width).isActive = true
        s.heightAnchor.constraint(equalToConstant: height).isActive = true
        return s
    }
}
