// Send Feedback: made-up secrets go into every source of a report, and none may reach the
// request. Works the real window without showing it, and sends only to a server on this
// Mac (its port is the first argument). Run by tests/run-tests.sh.
import AppKit

@main
enum FeedbackTest {
    static func check(_ name: String, _ good: Bool) { print((good ? "ok|" : "bad|") + name) }

    // nothing here belongs to anybody
    static let secrets = ["Zebra!Lamp42", "correct horse", "731942", "448 215", "jdoe.fake", "jdoe", "Jane Doering", "first.last@example.com",
                          "first.last", "vpn.acme-widgets.example", "acme-widgets", "192.0.2.77", "10.212.134.9", "2001:db8::77", "aa:bb:cc:dd:ee:f1",
                          "Acme Lisbon", "GW-LIS-1", "acme.example", "JANES-MACBOOK", "SGVsbG8Xc2VjcmV0", "Lisbon"]
    static let profiles: [String: Any] = ["Acme Lisbon": ["Server": "vpn.acme-widgets.example:443", "User": "jdoe.fake", "ProxyPassword": "Zebra!Lamp42", "Comment": "x"]]
    static let trac = "Trac connections:\n\nConn Lisbon: \n\tgw: 192.0.2.77\n\tstatus: Idle\n\tuser: jdoe\n\tgateway list: \n\t*(Connected)\tGW-LIS-1\n"
    static var names: [String] {
        ["jdoe.fake", "Jane Doering", "first.last@example.com", "acme.example", "JANES-MACBOOK"].flatMap(FeedbackWords.parts)
            + FeedbackWords.names(inProfiles: profiles) + FeedbackWords.names(inTrac: trac)
    }
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static func stamp(_ t: Double) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: now.addingTimeInterval(t))
    }

    // every sentence the app's log can start with, followed by every secret, and lines of other apps
    static var dirtyLog: String {
        var lines: [String] = []
        for (n, k) in FeedbackSteps.known.enumerated() { lines.append("\(stamp(Double(n) - 5000)) \(k.start) \(k.with) \(secrets.joined(separator: " ")) \(k.with)") }
        for s in secrets {
            lines += ["\(stamp(-300)) \(s)", s, "\(stamp(-200)) checkpoint: \(s)", "\(stamp(-100)) menu: \(s)", "[30 Dec 21:01:03] user \(s)",
                      "\(s) watching for FortiClient token dialog", "20261224 18:18:05.917 TZ=+0200 [FortiTray:INFO] \(s)"]
        }
        return lines.joined(separator: "\n")
    }
    static func facts() -> FeedbackFacts {
        var f = FeedbackFacts()
        f.app = FeedbackVersion("1.2.0"); f.forti = .used; f.checkPoint = .used; f.chrome = true; f.fortiConnections = 8
        f.fortiVersion = FeedbackVersion("7.4.3.1234"); f.checkPointVersion = FeedbackVersion("Zebra!Lamp42"); f.chromeVersion = FeedbackVersion("jdoe.fake")
        return f
    }
    static func report(_ message: String, impact: FeedbackReport.Impact? = .annoying, log: String? = dirtyLog) -> FeedbackReport {
        FeedbackReport(message: message, names: names, impact: impact, facts: facts(), steps: log.map { FeedbackSteps.list($0, now: now) }, written: now, zone: TimeZone(secondsFromGMT: 7200)!)
    }
    // the request as a reader sees it: every field, and the zip's bytes
    static func sent(_ request: Data) -> (fields: [String: String], all: String) {
        let o = (try? JSONSerialization.jsonObject(with: request) as? [String: String]) ?? [:]
        let zip = String(decoding: Data(base64Encoded: o["zipBase64"] ?? "") ?? Data(), as: UTF8.self)
        return (o, o.filter { $0.key != "zipBase64" }.map { $0.key + "=" + $0.value }.joined(separator: "\n") + "\n" + zip)
    }
    static func leaks(_ text: String, _ list: [String] = secrets) -> [String] { list.filter { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }

    static func main() {
        _ = NSApplication.shared
        content(); words(); outbox(); window()
        if CommandLine.arguments.count > 1, let port = Int(CommandLine.arguments[1]) { network(port) }
    }

    static func content() {
        let r = report("It stopped. My password is Zebra!Lamp42 and the server vpn.acme-widgets.example (192.0.2.77) said no to jdoe.fake."), s = sent(FeedbackService.request(for: r))
        check("no secret from the log, settings or VPN apps reaches the request", leaks(s.all).isEmpty)
        check("the log part has only the app's own sentences", (r.steps ?? []).allSatisfy { l in FeedbackSteps.known.contains { l.dropFirst(18).hasPrefix($0.says) } } && (r.steps ?? []).count > 50)
        check("no sentence takes the place of another", FeedbackSteps.known.indices.allSatisfy { i in
            let k = FeedbackSteps.known[i]; return FeedbackSteps.says(Substring("\(k.start) \(k.with)")) == k.says })
        check("fields: only the agreed ones", Set(s.fields.keys) == ["key", "app", "id", "subject", "body", "zipName", "zipBase64", "impact"])
        check("impact is left out when nothing was chosen", sent(FeedbackService.request(for: report("x", impact: nil))).fields["impact"] == nil)
        check("the log can be left out", sent(FeedbackService.request(for: report("x", log: nil))).all.contains("log.txt") == false)
        let shown = r.preview
        check("everything that is sent is shown before", s.fields["body"].map { shown.contains($0.components(separatedBy: "\n\nAttached:")[0]) } == true && shown.contains(r.info)
            && shown.contains(s.fields["subject"]!) && shown.contains(s.fields["zipName"]!) && r.files.allSatisfy { shown.contains($0.text) } && shown.contains("Annoying") && shown.contains(r.id))
        check("a version is digits only", FeedbackVersion("7.4.3.1234")?.text == "7.4.3" && FeedbackVersion("7.4.3 jdoe") == nil && FeedbackVersion("") == nil && FeedbackVersion("7") == nil && FeedbackVersion("٧.٤") == nil)
        let steps = FeedbackSteps.list("\(stamp(-60)) VPN up, closing window: closed\n\(stamp(-50)) VPN up, closing window: closed\n\(stamp(-9 * 86400)) VPN up\n\(stamp(-40)) menu: connect to Acme Lisbon", now: now)
        check("the same step again is counted, old ones are left out", steps.count == 2 && steps[0].hasSuffix("FortiClient: connected (2 times)") && steps[1].hasSuffix("FortiClient: Connect was picked"))
        check("ids are random", FeedbackOutbox.isID(r.id) && FeedbackReport.newID() != FeedbackReport.newID())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fb-\(UUID().uuidString).zip")
        try? FeedbackZip.make(r.files).write(to: file)
        let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); p.arguments = ["-tq", file.path]; p.standardOutput = out
        try? p.run(); p.waitUntilExit(); try? FileManager.default.removeItem(at: file)
        check("the zip opens", p.terminationStatus == 0)
    }

    static func words() {
        func gone(_ text: String, _ secret: String) { check("hidden in a message: \(text.replacingOccurrences(of: "\n", with: " "))", leaks(FeedbackWords.clean(text, names: names), [secret]).isEmpty) }
        for (t, s) in [("password: correct horse", "correct horse"), ("PASSWORD = hunter", "hunter"), ("my password is \"correct horse\"", "correct horse"), ("password hunter2 fails", "hunter2"), ("the password was now Abc!def", "Abc!def"),
                       ("I typed Zebra!Lamp42 twice", "Zebra!Lamp42"), ("I typed (SGVsbG8Xc2VjcmV0)", "SGVsbG8Xc2VjcmV0"), ("the code 731942 came late", "731942"), ("code: 4821", "4821"), ("448 215", "448 215"), ("4 4 8 2 1 5", "4 4 8 2 1 5"), ("７３１９４２", "731942"),
                       ("7\u{200B}31942", "31942"), ("mail to first.last@example.com!", "example"), ("first.last@localhost", "first.last"), ("user name: bobby else", "bobby"), ("user name: Jim Beamer", "Beamer"), ("Username=xx", "xx"),
                       ("at VPN.Acme-Widgets.example:443", "acme"), ("https://intranet/x?u=jdoe", "intranet"), ("gw 192.0.2.77.", "192.0"), ("2001:db8::77", "db8"), ("fe80::1", "fe80"), ("aa:bb:cc:dd:ee:f1", "bb:cc"),
                       ("see /Users/somebody/Library", "somebody"), ("JDOE cannot connect", "jdoe"), ("Acme Lisbon is down", "Lisbon"), ("lisbon is down", "lisbon"), ("Jane is out", "Jane"), ("GW-LIS-1 is idle", "GW-LIS-1"), ("janes-macbook", "janes"), ("ＪＤＯＥ", "jdoe"),
                       // found by the review of 1.2.0
                       ("my password is: summer24", "summer24"), ("Password for the VPN: summer24", "summer24"), ("my password for the VPN is summer24", "summer24"), ("password - summer24", "summer24"), ("password - Sunflower", "Sunflower"),
                       ("passwd: summer24", "summer24"), ("pw: summer24", "summer24"), ("pass summer24", "summer24"), ("my password is Sunflower", "Sunflower"), ("I changed my password to Sunflower.", "Sunflower"), ("The PIN is 48213", "48213"),
                       ("JBSWY3DPEHPK3PXP", "JBSWY"), ("the secret key is JBSWY3DPEHPK3PXP", "JBSWY"), ("jbsw y3dp ehpk 3pxp", "jbsw"), ("JBSW-Y3DP-EHPK-3PXP", "JBSW"), ("0123456789abcdef0123", "abcdef"),
                       ("73 19 42", "19 42"), ("7319 42", "7319"), ("731.942", "731"), ("731,942", "942"), ("731–942", "942"), ("731  942", "942"), ("731/942", "942"), ("code was: 4821", "4821"), ("got 731942 2026-12-30", "731942"),
                       ("ACME\\bsmith", "bsmith"), ("username is bsmith", "bsmith"), ("C:\\Users\\bsmith\\x", "bsmith"), ("my company is Umbrella", "Umbrella"), ("Server = lis1", "lis1"),
                       ("Acme is down", "Acme"), ("I work at Acme Widgets", "Widgets"), ("AcmeWidgets", "Acme"), ("acme_widgets", "acme"),
                       ("Password:\nsummer24", "summer24"), ("the code is ABC123", "ABC123"), ("Kennwort: summer24", "summer24"), ("סיסמה: אבגדה", "אבגדה"), ("vpn-lis-01", "lis-01"), ("My login is bsmith2", "bsmith2")] { gone(t, s) }
        for t in ["After login: the dialog stays open", "Steps after login:\n1. open FortiClient", "token: the dialog never closes", "The server: no answer since the update", "It asked for my password 3 times", "It says my password is wrong!",
                  "FortiClient error code -7200", "It failed.Then it worked", "See Settings.General and config.yaml", "com.google.Chrome uses much memory", "FortiClient7.4 fails", "The password dialog is frozen on macOS27", "My password was changed yesterday and is now refused",
                  "It did not pass the check", "On 30.12.2026 at 9:15 and 30/12/26 it took 45 seconds", "The VPN server is down, the new gateway works", "Since 31-Dec-2026 it takes 30minutes, not 5seconds, on an iPhone15Pro too",
                  "Error -1000: Negotiation with site failed", "The app is great! 10/10", "The code never arrives; code filling stopped", "Please add Hebrew, a dark icon and a shortcut (Cmd+K)"] {
            check("left as it is: \(t.replacingOccurrences(of: "\n", with: " "))", FeedbackWords.clean(t, names: names + ["New VPN", "Full Tunnel", "Janes-MacBook-Pro"].flatMap(FeedbackWords.parts)) == t)
        }
        let plain = "Since macOS 27.3 the FortiClient login on 2026-12-30 at 21:01:03 fails 3 of 10 times.\nThe password was refused; Check Point 8.9.1 is fine, see log.txt."
        check("an ordinary message stays as it is", FeedbackWords.clean(plain, names: names) == plain)
        check("a connection called VPN hides nothing", FeedbackWords.clean("The VPN is down", names: ["VPN", "a"]) == "The VPN is down")
        check("cleaning twice changes nothing more", { let once = FeedbackWords.clean(secrets.joined(separator: "\n"), names: names); return FeedbackWords.clean(once, names: names) == once && leaks(once, secrets.filter { $0 != "correct horse" }).isEmpty }())
        let start = Date(); _ = FeedbackWords.clean(String(repeating: "a.", count: 40000) + String(repeating: "1a!", count: 9000), names: names)
        check("a huge message is cut and quick", Date().timeIntervalSince(start) < 1)
        for (what, s) in [("without spaces", String(repeating: "a", count: 5000)), ("dots", String(repeating: "a.", count: 2500)), ("dashes", String(repeating: "ab-", count: 1700)), ("digits", String(repeating: "1 ", count: 2500)), ("marks", "a" + String(repeating: "\u{301}", count: 200000)),
                          ("groups", String(repeating: "abcd ", count: 1000)), ("password again and again", String(repeating: "password ", count: 550)), ("colons", String(repeating: "a:", count: 2500)), ("quotes", String(repeating: "password \"", count: 500)), ("capitals", "user: " + String(repeating: "Ab ", count: 1600))] {
            let t = Date(); _ = FeedbackWords.clean(s, names: names); let took = Date().timeIntervalSince(t)
            check("quick: 5000 letters, \(what)" + (took < 0.5 ? "" : " took \(took) s"), took < 0.5)
        }
        let t = Date(); _ = FeedbackSteps.list(String(repeating: "\(stamp(-60)) menu: connect to x\n\(stamp(-50)) VPN up\n", count: 3000), now: now)
        check("quick: a log of 6000 lines", Date().timeIntervalSince(t) < 0.5)
    }

    // a clock moved by hand, a scripted server
    static func outbox() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fb-\(UUID().uuidString)/Feedback")
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        var clock = now, posts: [Data] = [], answers: [FeedbackService.Answer] = [], timers: [(wait: TimeInterval, run: () -> Void)] = [], online = true, logged: [String] = []
        func make() -> FeedbackOutbox {
            let o = FeedbackOutbox(folder: dir, log: { logged.append($0) })
            o.now = { clock }; o.random = { ($0.lowerBound + $0.upperBound) / 2 }; o.online = { online }
            o.upload = { posts.append($0); $1(answers.isEmpty ? .later(offline: true) : answers.removeFirst()) }
            o.schedule = { timers.append(($0, $1)); return nil }
            return o
        }
        func ring() { let t = timers.removeLast(); timers = []; clock += t.wait; t.run() }
        var o = make(), last: FeedbackOutbox.Outcome?
        o.start()
        check("outbox: nothing waits, nothing runs", timers.isEmpty && posts.isEmpty)
        answers = [.sent]; o.send(report("a")) { last = $0 }
        check("outbox: sent at once, nothing stays on the disk", last == .sent && o.kept.isEmpty && timers.isEmpty && (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) == [])
        o.networkCameUp(); check("outbox: a network change with nothing waiting does nothing", timers.isEmpty && posts.count == 1)
        answers = [.refused("too large")]; o.send(report("a")) { last = $0 }
        check("outbox: a final refusal is told and not kept", last == .refused("too large") && o.kept.isEmpty && timers.isEmpty)
        posts = []; o.send(report("offline")) { last = $0 }
        let file = dir.appendingPathComponent((o.kept.first?.id ?? "") + ".json")
        func mode(_ u: URL) -> Int { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.posixPermissions] as? NSNumber)?.intValue ?? 0 }
        check("outbox: kept without a network, only for the user, not in backups", last == .kept && mode(file) == 0o600 && mode(dir) == 0o700 && (try? dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) == true)
        check("outbox: the file holds no secret", leaks(String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self)).isEmpty && leaks(sent(o.kept[0].request).all).isEmpty)
        var waits: [TimeInterval] = []
        for _ in 0..<6 { waits.append(timers.last!.wait); ring() }
        check("outbox: waits 1, 5, 30 minutes, 3 hours, then 6", waits == [60, 300, 1800, 10800, 21600, 21600])
        check("outbox: always the same report with the same id", Set(posts).count == 1)
        online = false; let before = posts.count; ring(); check("outbox: does not try while offline", posts.count == before && timers.count == 1)
        online = true; o.networkCameUp(); check("outbox: soon after the network is back", timers.last!.wait <= 60)
        o.networkCameUp(); clock += 5; let n = timers.count; o.networkCameUp(); check("outbox: a shaky network is not followed", timers.count == n)
        o = make(); timers = []; o.start(); check("outbox: survives a restart", o.kept.count == 1 && timers.count == 1)
        answers = [.sent]; ring(); check("outbox: sent later, once, and deleted", o.kept.isEmpty && timers.isEmpty && !FileManager.default.fileExists(atPath: file.path))
        answers = Array(repeating: .later(offline: false), count: 20); posts = []; o.send(report("busy")) { last = $0 }
        while !timers.isEmpty { ring() }
        check("outbox: stops after 10 tries that reached a server", posts.count == 10 && o.kept.first?.stopped != nil)
        answers = [.refused("no")]; o.sendNow(o.kept[0].id); check("outbox: a kept report that is refused stays, with the reason", o.kept.first?.stopped == "no" && timers.isEmpty)
        answers = []; for i in 0..<5 { o.send(report("n\(i)")) { last = $0 } }
        check("outbox: at most 5, and it says so", o.kept.count == 5 && last == .full)
        clock += 15 * 86400; timers = []; o = make(); o.start()
        check("outbox: too old: not tried, shown once, then deleted", timers.isEmpty && o.kept.count == 5); o.deleteOld(); check("outbox: empty after that", o.kept.isEmpty)
        // damaged files, as after a crash or by another program
        for (n, bad) in [("a", ["tries": -1]), ("b", ["tries": 1 << 60, "reached": -9]), ("c", ["written": 9e12])].map({ (String(repeating: $0, count: 32), $1 as [String: Any]) }) {
            let k = KeptFeedback(id: n, written: clock, text: "s\n\nx", subject: "s", request: Data("{}".utf8), next: clock)
            var o = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(k)) as? [String: Any]) ?? [:]
            o.merge(bad) { $1 }
            try? JSONSerialization.data(withJSONObject: o).write(to: dir.appendingPathComponent(n + ".json"))
        }
        try? Data().write(to: dir.appendingPathComponent("d.new"))
        answers = []; timers = []; o = make(); o.start(); for _ in 0..<3 { ring() }
        check("outbox: damaged files don't stop the app", o.kept.count == 2 && o.kept.allSatisfy { $0.tries >= 0 } && !FileManager.default.fileExists(atPath: dir.path + "/d.new"))
        clock += 29 * 86400; o = make(); o.start(); check("outbox: deleted after 28 days even if nobody looked", o.kept.isEmpty)
        let wall = FileManager.default.temporaryDirectory.appendingPathComponent("fb-file-\(UUID().uuidString)"); try? Data().write(to: wall)
        let stuck = FeedbackOutbox(folder: wall.appendingPathComponent("x"), log: { _ in }); stuck.upload = { $1(.later(offline: true)) }; stuck.schedule = { _, _ in nil }
        stuck.send(report("a")) { last = $0 }; check("outbox: says when it can't be saved", last == .notKept && stuck.kept.isEmpty); try? FileManager.default.removeItem(at: wall)
        var finish: ((FeedbackService.Answer) -> Void)?; o.upload = { posts.append($0); finish = $1 }; posts = []
        o.send(report("one")) { _ in }; o.send(report("two")) { last = $0 }; check("outbox: one at a time, the second follows", last == .next && posts.count == 1)
        timers = []; finish?(.sent); ring(); finish?(.sent); check("outbox: both sent", posts.count == 2 && o.kept.isEmpty)
        try? Data("{}".utf8).write(to: dir.appendingPathComponent("x.json")); o = make(); o.start(); check("outbox: a file that is not a report is ignored", o.kept.isEmpty)
        check("the log says only what happened", !logged.isEmpty && logged.allSatisfy { $0.hasPrefix("feedback: ") } && leaks(logged.joined()).isEmpty && !logged.joined().contains("offline"))
    }

    static func window() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var posts: [Data] = [], answer = FeedbackService.Answer.sent, mails: [URL] = [], tell: (([String], Bool) -> Void)?
        let o = FeedbackOutbox(folder: dir, log: { _ in })
        o.upload = { posts.append($0); $1(answer) }; o.schedule = { _, _ in nil }
        let w = FeedbackWindow(FeedbackHost(facts: facts, log: { dirtyLog }, names: { tell = $0 }, openMail: { mails.append($0) }), outbox: o)
        w.prepare()
        func type(_ s: String) { w.message.string = s; w.textDidChange(Notification(name: NSText.didChangeNotification)) }
        type("Lisbon fails"); check("window: no Send before the names to hide are known", !w.send.isEnabled)
        tell?(names, true); check("window: the name is hidden in what is shown", w.send.isEnabled && !w.preview.string.contains("Lisbon") && w.preview.string.contains("[name] fails"))
        type("  "); check("window: no Send without a message", !w.send.isEnabled)
        type("Lisbon fails"); w.impacts[0].performClick(nil); w.impacts[2].performClick(nil); check("window: one answer to How bad is it", w.impact == .idea)
        w.impacts[2].performClick(nil); check("window: a second click takes it back", w.impact == nil && !w.preview.string.contains("How bad"))
        w.withSteps.performClick(nil); check("window: without the steps", !w.preview.string.contains("log.txt")); w.withSteps.performClick(nil)
        let shown = w.preview.string; w.send.performClick(nil)
        check("window: Send sends what was shown", posts.count == 1 && w.message.string.isEmpty && shown.contains(sent(posts[0]).fields["body"]!.components(separatedBy: "\n\nAttached")[0]) && leaks(sent(posts[0]).all).isEmpty)
        answer = .later(offline: true); type("later"); w.send.performClick(nil)
        check("window: no network: saved, no mail opens by itself", w.status.stringValue.hasPrefix("Saved.") && mails.isEmpty && !w.waiting.isHidden && w.waiting.arrangedSubviews.count == 2)
        answer = .refused("too large"); type("again"); w.send.performClick(nil)
        check("window: refused: the message stays, email is offered", w.message.string == "again" && !w.mail.isHidden && w.status.stringValue.contains("too large"))
        w.mail.performClick(nil); check("window: the mail has the same text", mails.count == 1 && mails[0].absoluteString.hasPrefix("mailto:shmilovitz.feedback@gmail.com?") && leaks(mails[0].absoluteString.removingPercentEncoding ?? "").isEmpty)
        w.prepare(); w.mail.performClick(nil); check("window: no mail before the names are known", mails.count == 1)
        tell?([], false); check("window: says when not all names are known, and keeps the earlier ones", w.status.stringValue.hasPrefix("Not all names") && w.send.isEnabled)
        type("Lisbon again"); check("window: an earlier name stays hidden", w.preview.string.contains("[name] again") && w.status.stringValue.hasPrefix("Not all names"))
        var finish: ((FeedbackService.Answer) -> Void)?; o.upload = { posts.append($0); finish = $1 }
        w.send.performClick(nil); let during = w.preview.string; w.prepare(); w.send.performClick(nil)
        check("window: opened again while sending: same text, sent once", w.preview.string == during && posts.count == 4 && !w.send.isEnabled); finish?(.sent)
        check("window: nothing to undo after Send", w.message.undoManager?.canUndo != true); posts.removeLast()
        check("window: ids differ between reports", Set(posts.map { sent($0).fields["id"]! }).count == 3)
    }

    static func network(_ port: Int) {
        func post(_ path: String, _ body: Data = FeedbackService.request(for: report("Lisbon 731942"))) -> FeedbackService.Answer? {
            var got: FeedbackService.Answer?
            FeedbackService.post(body, to: URL(string: "http://127.0.0.1:\(port)\(path)")!) { got = $0 }
            let end = Date().addingTimeInterval(10)
            while got == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            return got
        }
        check("server: sent", post("/ok") == .sent)
        check("server: a final refusal with its reason", post("/refuse") == .refused("unknown app"))
        check("server: try again later", post("/retry") == .later(offline: false))
        check("server: an error page is not sent", post("/error") == .later(offline: false) && post("/html") == .later(offline: false) && post("/one") == .later(offline: false))
        check("server: a redirect is not followed", post("/redirect") == .later(offline: false))
        check("server: not there", { var got: FeedbackService.Answer?; FeedbackService.post(Data(), to: URL(string: "http://127.0.0.1:1/")!) { got = $0 }
            let end = Date().addingTimeInterval(10); while got == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }; return got == .later(offline: true) }())
    }
}
