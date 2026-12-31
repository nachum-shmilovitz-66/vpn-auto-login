// What Send Feedback sends. The person's own message is cleaned of addresses, names and
// codes; everything else comes from this file: numbers, yes or no, and fixed sentences.
// Text from a log, a setting or another app is never copied into a report, so there is
// nothing in it that would have to be found and removed. Pure code, no files and no
// Keychain: tests/feedback.swift puts made-up secrets into every source.
import Foundation

// "7.4.3", and nothing else that another app's Info.plist may say
struct FeedbackVersion: Equatable {
    let text: String
    init?(_ s: String?) {
        let parts = (s ?? "").split(separator: ".", omittingEmptySubsequences: false).prefix(3)
        guard (2...3).contains(parts.count), parts.allSatisfy({ (1...5).contains($0.count) && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        text = parts.joined(separator: ".")
    }
}

struct FeedbackFacts {
    enum VPNApp { case missing, unused, used }
    var app: FeedbackVersion?
    var system = OperatingSystemVersion()
    var appleSilicon = true
    var forti = VPNApp.missing, fortiVersion: FeedbackVersion?, fortiConnections = 0
    var checkPoint = VPNApp.missing, checkPointVersion: FeedbackVersion?
    var chrome = false, chromeVersion: FeedbackVersion?
    var addressSet = false, passwordSaved = false
    var fortiReconnect = false, checkPointLogin = false, checkPointReconnect = false
    var openAtLogin = false, accessibility = false, codeFilling = false

    func lines(written: Date, zone: TimeZone) -> [String] {
        func yes(_ b: Bool) -> String { b ? "yes" : "no" }
        func vpn(_ name: String, _ a: VPNApp, _ v: FeedbackVersion?) -> String {
            switch a {
            case .missing: return "\(name): not installed"
            case .unused: return "\(name): \(v?.text ?? "version not known"), turned off in Settings"
            case .used: return "\(name): \(v?.text ?? "version not known")"
            }
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd HH:mm xxx"
        var out = ["Application: \(FeedbackReport.appName) \(app?.text ?? "?") (macOS)",
                   "macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion) (\(appleSilicon ? "arm64" : "x86_64"))",
                   "Written: \(f.string(from: written))",
                   "Accessibility permission: \(yes(accessibility))",
                   "Code filling runs: \(yes(codeFilling))",
                   "Open at login: \(yes(openAtLogin))",
                   vpn("FortiClient", forti, fortiVersion)]
        if forti == .used {
            out += ["  connections: \(fortiConnections)", "  Gmail address set: \(yes(addressSet))", "  reconnect: \(yes(fortiReconnect))",
                    "  Google Chrome: \(chrome ? chromeVersion?.text ?? "version not known" : "not installed")"]
        }
        out.append(vpn("Check Point", checkPoint, checkPointVersion))
        if checkPoint == .used {
            out += ["  password saved: \(yes(passwordSaved))", "  automatic login: \(yes(checkPointLogin))", "  reconnect: \(yes(checkPointReconnect))"]
        }
        return out
    }
}

// The app's log as a list of steps. A line of the log only chooses one of the sentences
// below, and gives its time; a line that fits none is left out.
enum FeedbackSteps {
    static let limit = 150, days = 7.0

    // how the line starts, what else is in it, what the report says instead
    static let known: [(start: String, with: String, says: String)] = [
        ("watching for FortiClient token dialog", "", "Code filling started"),
        ("token dialog detected", "", "FortiClient asked for the code"),
        ("got code", "", "The code was found and filled in"),
        ("VPN up", "", "FortiClient: connected"),
        ("no AuthCode mail within", "", "Error: no mail with the code arrived in time"),
        ("failed to fill dialog", "", "Error: the code could not be typed into FortiClient"),
        ("dialog still open", "", "Error: FortiClient did not accept the code"),
        ("tunnel not up", "", "Error: no VPN connection after the code was filled in"),
        ("gave up: dialog closed", "", "FortiClient's dialog closed before the code was found"),
        ("dialog gone while waiting", "", "FortiClient's dialog closed before the code was found"),
        ("that login ended", "", "The login ended and FortiClient asked for a new code"),
        ("no valid email configured", "", "Error: no Gmail address is set"),
        ("cannot inspect windows", "", "Error: macOS did not let the app look at windows"),
        ("dialog check: System Events", "", "Error: System Events did not answer"),
        ("gmail: ERR:", "JavaScript through AppleScript is turned off", "Gmail: Chrome does not allow JavaScript from Apple Events"),
        ("gmail: ERR:", "no Gmail tab", "Gmail: no Gmail tab in Chrome"),
        ("gmail: ERR:", "timeout", "Gmail: no answer in time"),
        ("gmail: ERR:", "", "Gmail: could not be read"),
        ("gmail: ", "running", "Gmail: Chrome is not running"),
        ("gmail: ", "error", "Gmail: could not be read"),
        ("menu: watcher stopped", "not restarting", "Error: code filling stopped three times and stays off"),
        ("menu: watcher stopped", "", "Error: code filling stopped and starts again"),
        ("menu: connect failed", "did not open", "Error: FortiClient's menu did not open"),
        ("menu: connect failed", "", "Error: Connect in FortiClient's menu failed"),
        ("menu: disconnect failed", "", "Error: Disconnect in FortiClient's menu failed"),
        ("menu: cancel failed", "", "Error: Cancel Connecting failed"),
        ("menu: cancel connecting", "", "FortiClient: Cancel Connecting was picked"),
        ("menu: connected to", "", "FortiClient: connected from the menu"),
        ("menu: connect to", "did not finish within", "Error: FortiClient did not connect within 3 minutes"),
        ("menu: connect to", "was cancelled", "FortiClient: connecting was cancelled or failed"),
        ("menu: connect to", " failed", "Error: FortiClient did not connect"),
        ("menu: connect to", "", "FortiClient: Connect was picked"),
        ("menu: disconnect", "", "FortiClient: Disconnect was picked"),
        ("menu: token dialog moved off-screen", "", "FortiClient's dialog was moved out of the way"),
        ("menu: token dialog shown again", "", "FortiClient's dialog was shown again, to type the code by hand"),
        ("menu: could not move the token dialog", "", "Error: FortiClient's dialog could not be moved"),
        ("auto-reconnect: gave up", "", "FortiClient: reconnecting was given up"),
        ("auto-reconnect: skipped", "", "FortiClient: no reconnect, its password is not saved there"),
        ("auto-reconnect: waiting, no network", "", "FortiClient: reconnecting waits for the network"),
        ("auto-reconnect: waiting", "", "FortiClient: reconnecting waits"),
        ("auto-reconnect: try", "failed", "Error: a reconnect of FortiClient failed"),
        ("auto-reconnect: try", "", "FortiClient: reconnecting"),
        ("auto-reconnect: ", "went down", "FortiClient: the connection dropped"),
        ("auto-reconnect: ", "was disconnected in FortiClient", "FortiClient: disconnected by the user"),
        ("auto-reconnect: ", "is connected again", "FortiClient: connected again"),
        ("checkpoint: waiting for the approval", "", "Check Point: waiting for the approval on the phone"),
        ("checkpoint: pressed Connect", "", "Check Point: password filled in, waiting for the approval on the phone"),
        ("checkpoint: login renewed", "", "Check Point: login renewed"),
        ("checkpoint: connected", "", "Check Point: connected"),
        ("checkpoint: connect failed", "", "Error: Check Point's Connect failed"),
        ("checkpoint: menu: disconnect failed", "", "Error: Check Point's Disconnect failed"),
        ("checkpoint: menu: connect", "", "Check Point: Connect was picked"),
        ("checkpoint: menu: disconnect", "", "Check Point: Disconnect was picked"),
        ("checkpoint: Check Point refused", "", "Error: Check Point refused the user name or password"),
        ("checkpoint: refused long after", "", "Error: the approval was probably missed"),
        ("checkpoint: the login did not go through", "", "Error: Check Point's login did not go through"),
        ("checkpoint: the last login was cancelled", "", "Check Point: the login was cancelled"),
        ("checkpoint: login dialog detected", "no password saved", "Check Point asked for the password; none is saved"),
        ("checkpoint: login dialog detected", "at the office", "Check Point asked for the password; not filled in at the office"),
        ("checkpoint: login dialog detected", "does not tell", "Check Point asked for the password; the app asked whether this is the office"),
        ("checkpoint: login dialog detected", "paused", "Check Point asked for the password; automatic login is paused"),
        ("checkpoint: login dialog detected", "", "Check Point asked for the password"),
        ("checkpoint: not filled in", "", "Error: the password could not be filled in"),
        ("checkpoint: automatic login resumed", "", "Check Point: automatic login resumed"),
        ("checkpoint: password saved", "", "Check Point: a password was saved"),
        ("checkpoint: password removed", "", "Check Point: the saved password was removed"),
        ("checkpoint: the Keychain refused", "", "Error: the Keychain did not take the password"),
        ("checkpoint: ", "was refused", "Error: Check Point refused the login"),
        ("checkpoint: ", "probably not approved", "Error: the approval was probably missed"),
        ("checkpoint: ", "was disconnected by the user", "Check Point: disconnected by the user"),
        ("checkpoint: ", "went down", "Check Point: the connection dropped"),
        ("open at login: could not", "", "Error: Open at login could not be changed"),
        ("update: check failed", "", "Error: the update check failed"),
        ("update: not installing", "", "Error: an update did not pass the checks"),
        ("update: opening the installer", "", "An update was opened"),
    ]

    static func says(_ line: Substring) -> String? {
        known.first { line.hasPrefix($0.start) && ($0.with.isEmpty || line.contains($0.with)) }?.says
    }

    // newest last; the same step several times in a row is one line
    static func list(_ log: String, now: Date) -> [String] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        // compared as text, which is quick: the log can have thousands of lines
        let from = f.string(from: now.addingTimeInterval(-days * 86400)), to = f.string(from: now.addingTimeInterval(86400))
        let shape = Array("0000-00-00 00:00:00 ".utf8)
        var steps: [(at: String, says: String, times: Int)] = []
        for line in log.split(whereSeparator: \.isNewline) {
            let head = Array(line.utf8.prefix(20))
            guard head.count == 20, zip(head, shape).allSatisfy({ $1 == 48 ? (48...57).contains($0) : $0 == $1 }) else { continue }
            let at = String(decoding: head.prefix(19), as: UTF8.self)
            guard at >= from, at <= to, let says = says(line.dropFirst(20)) else { continue }
            if steps.last?.says == says { steps[steps.count - 1].times += 1; continue }
            steps.append((String(at.prefix(16)), says, 1))
        }
        return steps.suffix(limit).map { "\($0.at)  \($0.says)" + ($0.times > 1 ? " (\($0.times) times)" : "") }
    }
}

// The person may write anything. What looks like an address, a name this Mac knows, a code
// or a password is replaced, and the window shows the result before it is sent. This is
// help, not a guarantee, and the window says so.
enum FeedbackWords {
    static let maxLength = 5000

    static func clean(_ text: String, names: [String] = []) -> String {
        // cut by code points, before and after: one letter can carry thousands of marks
        func cut(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.prefix(maxLength))) }
        var t = cut(text).precomposedStringWithCompatibilityMapping   // full-width digits and letters count too
        t.unicodeScalars.removeAll { $0.properties.generalCategory == .format || ($0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t") }
        t = cut(t).trimmingCharacters(in: .whitespacesAndNewlines)

        t = swap(t, #"(?<![a-z0-9+.-])[a-z][a-z0-9+.-]{0,30}://\S+"#) { _ in "[address]" }
        t = swap(t, #"[^\s@<>()\[\]"',;:]{1,64}@[^\s@<>()\[\]"',;:]{1,255}"#) { _ in "[email]" }
        t = swap(t, #"([\\/](?:Users|home)[\\/])(?!\[)[^\\/\s]+"#) { $0[1] + "[name]" }
        t = swap(t, #"(?<![\p{L}\p{N}\\])[\p{L}\p{N}_-]{2,30}\\[\p{L}\p{N}_.-]{2,}"#) { _ in "[name]" }   // DOMAIN\user
        t = t.components(separatedBy: "\n").map(passwords).joined(separator: "\n")
        t = swap(t, #"((?:password|passcode|pwd|secret|סיסמ[הא])[ \t]*[:=][ \t]*\n[ \t]*)([^\s\[]\S*)"#) { isValue($0[2]) ? $0[1] + "[removed]" : nil }
        t = labels(t)
        for n in Set(names.map { $0.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces) })
            .filter({ $0.count >= 3 && !ordinary.contains($0.lowercased()) }).sorted(by: { ($0.count, $0) > ($1.count, $1) }) {
            t = swap(t, #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: n) + #"(?![\p{L}\p{N}])"#) { _ in "[name]" }
        }
        t = swap(t, #"(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?![\d.]*\d)"#) { _ in "[address]" }
        t = swap(t, #"(?<![\p{L}\p{N}])[0-9a-f]{1,4}(?:[:-][0-9a-f]{1,4}){5,7}(?![\p{L}\p{N}])"#) { _ in "[address]" }
        t = swap(t, #"(?<![\p{L}\p{N}])(?:[0-9a-f]{1,4}:){1,7}:(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,7})?"#) { _ in "[address]" }
        t = swap(t, #"(?<![\p{L}\p{N}_.-])((?:[\p{L}\p{N}_-]{1,63}\.){1,10})(\p{L}{2,63})(?![\p{L}\p{N}])"#) { isServer($0[1], $0[2]) ? "[address]" : nil }
        // keys for codes: long runs, also in groups of four
        t = swap(t, #"(?<![\p{L}\p{N}])(?:[a-z2-7]{4}[ -]){3,}[a-z2-7]{2,4}(?![\p{L}\p{N}])"#) { $0[0].contains(where: \.isNumber) || $0[0] == $0[0].uppercased() ? "[removed]" : nil }
        t = swap(t, #"(?<![\p{L}\p{N}])[a-z0-9+/_-]{16,}=*"#) { m in
            m[0].contains(where: \.isNumber) && m[0].contains(where: \.isLetter) || !m[0].contains(where: { !$0.isUppercase }) ? "[removed]" : nil }
        t = codes(t)
        // words that mix letters with digits and signs look like passwords
        t = swap(t, #"(?<!\S)["'“‘(]?([^\s\[\]]{7,})"#) { m in
            let w = trim(m[1])
            let sign = w.contains { "!@#$%^&*?+=~|\\".contains($0) }, digit = w.contains(where: \.isNumber), letter = w.contains(where: \.isLetter)
            let bothCases = w.contains(where: \.isUppercase) && w.contains(where: \.isLowercase)
            let long = w.filter(\.isLetter).count >= 3   // summer24, vpn-lis-01
            return w.count >= 7 && letter && digit && (sign || bothCases || long) && !isProduct(w) ? m[0].replacingOccurrences(of: w, with: "[removed]") : nil
        }
        return t
    }

    // runs `with` for each match (the whole, then the groups); nil leaves it as it is
    private static func swap(_ t: String, _ pattern: String, _ with: ([String]) -> String?) -> String {
        guard let r = regex(pattern) else { return t }
        let all = t as NSString
        var out = "", from = 0
        for m in r.matches(in: t, range: NSRange(location: 0, length: all.length)) {
            let groups = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : all.substring(with: m.range(at: $0)) }
            guard let new = with(groups) else { continue }
            out += all.substring(with: NSRange(location: from, length: m.range.location - from)) + new
            from = m.range.location + m.range.length
        }
        return out + all.substring(from: from)
    }
    private static var made: [String: NSRegularExpression] = [:]
    private static func regex(_ p: String) -> NSRegularExpression? {
        if let r = made[p] { return r }
        let r = try? NSRegularExpression(pattern: p, options: [.caseInsensitive])
        if made.count < 100 { made[p] = r }   // the names change, the rest does not
        return r
    }
    private static func first(_ t: String, _ pattern: String) -> [String]? {
        guard let r = regex(pattern), let m = r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: t).map { String(t[$0]) } ?? "" }
    }
    private static func trim(_ w: String) -> String { w.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"'“”‘’«»`()")) }

    // "password: …", "my password for the VPN is …", "pw …" in one line
    private static func passwords(_ line: String) -> String {
        let word = #"(?<![\p{L}\p{N}])(?:pass(?:word|code|phrase|wd)?s?|pwd|pw|pin|secret(?:[ \t]key)?|ה?סיסמ[הא])(?![\p{L}\p{N}])"#
        var out = "", rest = line
        while let r = regex(word), let m = r.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)), let at = Range(m.range, in: rest) {
            out += rest[..<at.upperBound]
            rest = String(rest[at.upperBound...])
            func has(_ s: String, _ set: Set<String>) -> Bool { s.lowercased().split { !$0.isLetter }.contains { set.contains(String($0)) } }
            func hide(_ before: String, _ value: String) {
                out += before + "[removed]"
                rest = String(rest.dropFirst(before.count + value.count))
            }
            let filler = #"((?:[ \t]+[\p{L}'’]{1,15}){0,5}"#
            // the rest of the line: a password may have spaces
            if let f = first(rest, "^" + filler + #"[ \t]*[:=][ \t]*)([^\s\[].*)$"#), !has(f[1], states), !has(f[1], things) { hide(f[1], f[2]); continue }
            if let f = first(rest, "^" + filler + #"[ \t]+(?:is[ \t:=]+|was[ \t:=]+)?)(["“‘«`'][^"“”‘’«»`']+["”’»`'])"#) { hide(f[1], f[2]); continue }
            if let f = first(rest, "^" + filler + #"?[ \t]+(?:is|was|are|היא|(?:changed|set|reset|updated)(?:[ \t]it)?[ \t]to)[ \t:=]+(?:(?:now|actually|just|currently|still|probably|called)[ \t]+)*)([^\s\[]\S*)"#),
               !has(f[1], things), isValue(f[2]) { hide(f[1], f[2]); continue }
            if first(String(out.suffix(60)), #"(?:changed|set|reset|updated)[^.\n]*$"#) != nil, let f = first(rest, #"^([ \t]+to[ \t]+)([^\s\[]\S*)"#), isValue(f[2]) { hide(f[1], f[2]); continue }
            if let f = first(rest, #"^([ \t]*[-–—][ \t]+)([^\s\[]\S*)"#), isValue(f[2]) { hide(f[1], f[2]); continue }
            // otherwise one of the next words that has digits or signs in it
            let near = first(rest, #"^(?:[ \t]*\S+){1,6}"#)?[0] ?? ""
            rest = swap(near, #"[^\s\[\]]{4,}"#) { m in
                let w = trim(m[0]), digits = w.filter(\.isNumber).count
                let plain = w.allSatisfy { $0.isNumber || ".:-/,".contains($0) }
                let looks = plain ? digits == w.count && digits >= 4 : digits > 0 || w.contains { "!@#$%^&*+=~|\\".contains($0) }
                return looks && w.count >= 4 && !isProduct(w) ? m[0].replacingOccurrences(of: w, with: "[removed]") : nil
            } + rest.dropFirst(near.count)
        }
        return out + rest
    }
    private static func isValue(_ s: String) -> Bool {
        let w = trim(s).lowercased()
        return !w.isEmpty && !ordinary.contains(w) && !states.contains(w) && !(w.count < 4 && w.allSatisfy(\.isNumber))
    }

    // "user name: …", "Server = …": the next word, and more words of a name
    private static func labels(_ t: String) -> String {
        let value = #"([^\s\[]\S*(?:[ \t]+\p{Lu}[\p{L}\p{N}_.-]*){0,3})"#
        let hide: ([String]) -> String? = { m in
            // the pattern ignores case, so the words after the first are checked here
            let words = m[2].split(separator: " ").map(String.init)
            guard let w = words.first, isValue(w) else { return nil }
            let more = words.dropFirst().prefix { $0.first?.isUppercase == true && isValue($0) }.count
            return m[1] + (["[removed]"] + words.dropFirst(1 + more)).joined(separator: " ")
        }
        let a = swap(t, #"((?<![\p{L}\p{N}])(?:user(?:[ -]?(?:name|id))?|login(?:[ -]name)?|server|gateway|host(?:[ -]?name)?|domain|company|employer|customer|account)[ \t]*[:=][ \t]*)"# + value, hide)
        return swap(a, #"((?<![\p{L}\p{N}])(?:user[ -]?(?:name|id)|login[ -]name|host[ -]?name|company|employer)[ \t]+(?:is|was)[ \t]+(?:called[ \t]+)?)"# + value, hide)
    }

    private static func isServer(_ start: String, _ last: String) -> Bool {
        let all = (start + last).lowercased(), end = last.lowercased()
        if ["com.google.", "com.apple.", "com.fortinet.", "com.checkpoint."].contains(where: all.hasPrefix) { return false }
        let labels = start.split(separator: ".")
        guard labels.count == 1, let one = labels.first else { return true }
        if ["app", "pkg", "dmg", "zip", "log", "txt", "conf", "plist", "sh", "js", "swift", "html", "png", "jpg", "jpeg", "pdf", "md", "json", "xml", "yaml", "yml", "csv", "command"].contains(end) { return false }
        // "It failed.Then it worked", "Settings.General": no space after the full stop
        return !(one.allSatisfy(\.isLetter) && last.first?.isUppercase == true && last.dropFirst().allSatisfy(\.isLowercase))
    }

    // six digits or more, with or without signs between them; not dates and times
    private static func codes(_ text: String) -> String {
        var t = swap(text, #"(?<!error )(?<!exit )(?<!status )(?<![\p{L}\p{N}])((?:code|token|pin|otp|authcode)[ \t]*(?:(?:is|was)[ \t]*)?[:=-]?[ \t]*)(?=[a-z]*\d)[a-z\d]{4,}(?![\p{L}\p{N}])"#) { $0[1] + "[code]" }
        let dates = regex(#"(?<!\d)(?:\d{4}([-/.])\d{1,2}\1\d{1,2}|\d{1,2}([-/.])\d{1,2}\2\d{2,4})(?!\d)|(?<!\d)\d{1,2}:\d{2}(?::\d{2})?(?!\d)|(?<![\d.])\d{1,2}\.\d{1,2}(?:\.\d{1,5}){0,2}(?![\d.]*\d)"#)?
            .matches(in: t, range: NSRange(t.startIndex..., in: t)).map(\.range) ?? []
        guard let r = regex(#"(?<!\d)(?:\d{6,}|\d(?:[ \t./,_–—-]{0,2}\d){5,7})(?!\d)"#) else { return t }
        for m in r.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() where !dates.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
            t = (t as NSString).replacingCharacters(in: m.range, with: "[code]")
        }
        return t
    }

    // "FortiClient7.4", "macOS27", "31-Dec-2026", "10minutes"
    private static func isProduct(_ w: String) -> Bool {
        let words = w.lowercased().split { !$0.isLetter }
        return !words.isEmpty && words.allSatisfy { products.contains(String($0)) } && w.allSatisfy { $0.isLetter || $0.isNumber || ".-_/:".contains($0) }
    }

    private static func set(_ s: String) -> Set<String> { Set(s.split(whereSeparator: \.isWhitespace).map(String.init)) }

    // what a password is said to be, when it is not said what it is
    private static let states = set("""
        refused wrong expired saved correct incorrect right accepted rejected ok okay fine filled typed entered empty missing gone shown hidden sent invalid valid changed old new still never
        always already now being asked needed required stored set reset lost forgotten blocked locked different same written only unknown visible pasted cut kept removed deleted used working broken
        also just again really very long short good bad sometimes often probably maybe exactly definitely later first last ignored cleared masked remembered requested denied updated
        """)
    private static let products = set("""
        forticlient fortinet checkpoint macos ios iphone ipad macbook mac pro air mini max chrome safari v version beta jan feb mar apr may jun jul aug sep oct nov dec january february march april
        june july august september october november december am pm th st nd rd ms sec secs second seconds min mins minute minutes hour hours day days week weeks month months times mb gb kb px
        """)
    // "the password dialog is frozen" says nothing about the password
    private static let things = set("dialog dialogs field fields window box prompt screen page button login logins change manager message question request item step part")
    // words that say nothing about anybody; a connection may be called "VPN" or "New"
    private static let ordinary = set("""
        vpn forticlient fortinet fortitray forti checkpoint check point gmail google chrome mac macbook macos ios iphone ipad imac windows linux apple safari book pro air mini max studio
        the a an and or not no yes i it its it's he she we you they me my our your his her their this that these those there here is are was were be been do does did done don't doesn't didn't can can't
        cannot could will won't would should has have had in on at by to of for from with without into out off up down over under after before since until when while where why how what which who whose
        as if then than so but because about again all any some each every both one two three four five six seven eight nine ten more most less few many much other another next last first only very
        too also just still never always sometimes nothing everything something nobody everybody somebody today yesterday tomorrow morning evening night day days week weeks month minute minutes hour
        hours second seconds time times new old good bad same different open opens opened close closes closed start starts started stop stops stopped work works worked working fail fails failed error
        errors problem problems slow fast full split tunnel remote ssl ipsec gateway server servers client site sites host user users name names admin guest test tests testing prod production dev
        stage staging demo main backup default connection connections connect connects connected disconnect disconnected reconnect network networks internet wifi wi-fi office home corp corporate local
        lan wan com net org edu gov info co www mail email login logins token code codes dialog window menu settings setting app apps version update updates message feedback log logs file files folder
        please thanks thank see like want need get got gets try tried tries again answer unreachable offline online slow up group team center centre east west north south data access secure security service services
        """)

    // the parts of a name, an address or a server that say whose it is
    static func parts(_ s: String) -> [String] {
        let words = s.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let camel = words.flatMap { w in w.reduce(into: [""]) { all, c in
            if c.isUppercase, all.last?.last?.isLowercase == true { all.append("") }
            all[all.count - 1].append(c)
        } }
        let dashed = s.split { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "_" }.map(String.init)
        let joined = dashed.filter { $0.contains("-") || $0.contains("_") }.flatMap { d in ["", " "].map { d.replacingOccurrences(of: "-", with: $0).replacingOccurrences(of: "_", with: $0) } }
        return [s] + (words + camel + dashed + joined).filter { $0.count >= 3 && Int($0) == nil }
    }

    // names and servers in the settings of FortiClient's connections
    static func names(inProfiles profiles: [String: Any]) -> [String] {
        profiles.flatMap { name, value -> [String] in
            let p = value as? [String: Any] ?? [:]
            return parts(name) + ["Name", "Server", "User", "ProxyUser", "ProxyAddress"].compactMap { p[$0] as? String }.flatMap(parts)
        }
    }

    // and in what Check Point's tool says about its own
    static func names(inTrac text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).flatMap { line -> [String] in
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("Conn "), l.hasSuffix(":") { return parts(String(l.dropFirst(5).dropLast())) }
            for key in ["gw:", "user:", "username:", "site:", "display name:"] where l.lowercased().hasPrefix(key) {
                return parts(l.dropFirst(key.count).trimmingCharacters(in: .whitespaces))
            }
            if l.hasPrefix("*(") || l.hasPrefix("("), let end = l.firstIndex(of: ")") { return parts(l[l.index(after: end)...].trimmingCharacters(in: .whitespaces)) }
            return []
        }
    }
}

struct FeedbackReport {
    enum Impact: String, CaseIterable {
        case blocked, annoying, idea
        var title: String { ["blocked": "Can't work", "annoying": "Annoying", "idea": "Just an idea"][rawValue]! }
    }
    static let appName = "VPN Auto Login"

    let id: String
    let message: String        // cleaned
    let impact: Impact?
    let info: String
    let steps: [String]?       // nil: left out
    let version: String
    let zipName: String

    init(message: String, names: [String], impact: Impact?, facts: FeedbackFacts, steps: [String]?, written: Date, zone: TimeZone = .current,
         id: String = FeedbackReport.newID()) {
        self.id = id
        self.message = FeedbackWords.clean(message, names: names)
        self.impact = impact
        info = facts.lines(written: written, zone: zone).joined(separator: "\n")
        self.steps = steps
        version = facts.app?.text ?? "?"
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        zipName = "VPN-Auto-Login-feedback-\(f.string(from: written)).zip"
    }

    static func newID() -> String { (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }   // the system's secure generator

    var subject: String { "\(FeedbackReport.appName) feedback (\(version), macOS)" }
    var body: String { "\(message)\n\nAttached: \(zipName)\n\n—\n\(info)" }
    var stepsText: String? { steps.map { $0.isEmpty ? "Nothing in the last 7 days." : $0.joined(separator: "\n") } }

    // everything that is sent, as the window shows it
    var preview: String {
        var out = subject + "\n\n" + (message.isEmpty ? "(your message)" : message)
        if let i = impact { out += "\n\nHow bad is it: " + i.title }
        out += "\n\nReport id: \(id)\nAttached: \(zipName)\n\n—\n\(info)"
        if let s = stepsText { out += "\n\n—\nWhat the app did (log.txt):\n" + s }
        return out
    }

    var files: [(name: String, text: String)] {
        [("message.txt", message), ("info.txt", info)] + (stepsText.map { [("log.txt", $0)] } ?? [])
    }
}

// A zip without compression, made in memory: no copy on the disk, and no user or
// computer name in it, which the usual tools may add.
enum FeedbackZip {
    static func make(_ files: [(name: String, text: String)]) -> Data {
        var out = Data(), directory = Data()
        func le(_ v: Int, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) }) }
        for f in files {
            let name = Data(f.name.utf8), data = Data(f.text.utf8), at = out.count
            // version, UTF-8 names, stored, a fixed date (1 January 1980), checksum, sizes
            let head = le(20, 2) + le(0x800, 2) + le(0, 2) + le(0, 2) + le(0x21, 2) + le(Int(crc(data)), 4) + le(data.count, 4) + le(data.count, 4) + le(name.count, 2) + le(0, 2)
            out += le(0x04034b50, 4) + head + name + data
            directory += le(0x02014b50, 4) + le(20, 2) + head + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(at, 4) + name
        }
        return out + directory + le(0x06054b50, 4) + le(0, 4) + le(files.count, 2) + le(files.count, 2) + le(directory.count, 4) + le(out.count, 4) + le(0, 2)
    }

    static func crc(_ data: Data) -> UInt32 {
        ~data.reduce(~UInt32(0)) { c, b in (0..<8).reduce(c ^ UInt32(b)) { x, _ in x & 1 == 1 ? (x >> 1) ^ 0xEDB88320 : x >> 1 } }
    }
}
