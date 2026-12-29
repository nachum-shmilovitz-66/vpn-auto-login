// When the saved Check Point password may be used. No UI and no Keychain here:
// tests/run-tests.sh compiles this file and runs the rules on their own.
//
// A wrong password sent again and again locks the account, and every try sends an
// approval request to the user's phone. So: one try per dialog, and when the dialog
// comes back soon after a try, stop until the user says so (Connect
// in the menu, Try Saved Password, or saving a password).

import Foundation

struct CheckPointPolicy {
    enum Seen: Equatable {
        case unknown      // Check Point did not answer; decide nothing
        case none         // no login dialog
        case busy         // the dialog, not ready: no user name, or connecting
        case typing       // the dialog with something in the password field
        case ready        // the dialog, waiting for a password
    }
    enum Action: Equatable { case nothing, offerSave, fill, pause, askPaused, sayOff, askPlace }

    static let comesBack: TimeInterval = 300   // a new dialog this soon after a try = the try failed
    static let staysOpen: TimeInterval = 90    // the same dialog still waiting = the try failed

    var paused = false
    var lastTry: Date?
    private var triedThis = false
    private var offeredThis = false
    private var saidOff = false
    private var cancels: [Date] = []
    private var handsOff = false   // the user typed a password in this dialog: it is theirs

    init(paused: Bool = false, lastTry: Date? = nil) {
        self.paused = paused
        self.lastTry = lastTry
    }

    mutating func step(_ seen: Seen, now: Date, hasPassword: Bool, mayOffer: Bool, userPresent: Bool,
                       place: Place = .outside) -> Action {
        switch seen {
        case .unknown, .busy: return .nothing
        case .none:
            triedThis = false
            offeredThis = false
            handsOff = false
            saidOff = false
            return .nothing
        case .typing:
            if !triedThis { handsOff = true }   // after a try it is our own text
            return .nothing
        case .ready: break
        }
        guard !handsOff, userPresent else { return .nothing }
        if place == .office {
            guard !saidOff, !triedThis else { return .nothing }
            saidOff = true
            return .sayOff
        }
        if place == .unsure, hasPassword, !paused, !triedThis {   // once per dialog; the answer is kept per network
            guard !offeredThis else { return .nothing }
            offeredThis = true
            return .askPlace
        }
        if paused {   // never silent about it: ask, once per dialog
            guard mayOffer, !offeredThis else { return .nothing }
            offeredThis = true
            return hasPassword ? .askPaused : .offerSave
        }
        // a clock set back must not look like "long ago"
        let since = lastTry.map { abs(now.timeIntervalSince($0)) }
        if triedThis {
            guard let s = since, s > CheckPointPolicy.staysOpen else { return .nothing }
            paused = true
            offeredThis = true   // the pause itself asks
            return .pause
        }
        guard hasPassword else {
            guard mayOffer, !offeredThis else { return .nothing }
            offeredThis = true
            return .offerSave
        }
        if let s = since, s < CheckPointPolicy.comesBack {
            paused = true
            offeredThis = true
            return .pause
        }
        triedThis = true
        lastTry = now
        return .fill
    }

    // nothing was sent to the server, so this does not count as a try;
    // the same dialog is still not tried twice
    mutating func notSent() { lastTry = nil }

    // a renewal nobody approved: the password was not refused, so the one reconnect
    // that follows may use it again. Only for a renewal, or it could go on forever
    mutating func renewalMissed() { lastTry = nil }

    // the login went through, so a dialog soon after it is a new login
    mutating func wentThrough() { lastTry = nil; cancels = [] }

    // the user cancelled the login before it was approved: a new dialog is a new login.
    // false after two in a row; then the usual rule applies again and the app asks
    mutating func cancelled(now: Date) -> Bool {
        cancels = cancels.filter { abs(now.timeIntervalSince($0)) < CheckPointPolicy.comesBack }
        guard cancels.count < 2 else { return false }
        cancels.append(now)
        lastTry = nil
        return true
    }

    // the user disconnected from the menu: a dialog that follows is not answered
    mutating func leaveAlone() { handsOff = true }

    // the user told whether this is the office
    mutating func placeAnswered() { offeredThis = false }

    // the user saved a password or picked Connect
    mutating func reset() { self = CheckPointPolicy() }
}

// Keeps the VPN as the user last chose: connected, or not. One try per drop, because
// every try sends an approval request to the user's phone.
struct CheckPointKeep {
    static let wait: TimeInterval = 10   // Check Point may reconnect by itself

    private(set) var wanted: Bool
    private var due: Date?
    private var tried = false

    init(wanted: Bool = false) { self.wanted = wanted }

    mutating func connected() { wanted = true; tried = false; due = nil }
    mutating func changing() { due = nil }
    mutating func userConnects() { wanted = true; tried = true; due = nil }
    mutating func userDisconnects() { wanted = false; due = nil }
    mutating func down(now: Date) { if wanted, !tried, due == nil { due = now.addingTimeInterval(CheckPointKeep.wait) } }

    var willTry: Bool { wanted && !tried }
    // the password was refused: no try without the user
    mutating func giveUp() { tried = true; due = nil }

    func isDue(now: Date) -> Bool { due.map { now >= $0 } ?? false }
    mutating func trying() { tried = true; due = nil }
}

// Check Point's own log tells a cancelled login from a refused one
enum CheckPointHistory {
    // cancelled before it was approved, and not refused
    static func cancelled(_ text: String, since: Date) -> Bool {
        let new = lines(text, since: since)
        return new.contains { $0.contains("User cancelled the connection") } && !new.contains { $0.contains("Access denied") }
    }

    // How the login that began at `since` is going. A renewal, about every 12 hours, keeps
    // the old connection up until it fails, so "connected" says nothing about it.
    struct Login: Equatable {
        enum State { case unknown, waiting, succeeded, failed, cancelled }
        var state = State.unknown
        var requests = 0      // how often Check Point asked for an approval on the phone
        var renewal = false
        var denied = false    // "wrong user name or password"
    }

    static func login(_ text: String, since: Date) -> Login {
        var l = Login(), asked: TimeInterval?
        for line in lines(text, since: since) {
            func has(_ s: String) -> Bool { line.contains(s) }
            if has("Starting re-authentication") || has("Starting new connection") {
                // a new connection logs this twice within a second
                let t = time(line, since: since) ?? 0
                if l.state != .waiting || asked.map({ t - $0 > 5 }) ?? true { l.requests += 1 }
                asked = t
                l.state = .waiting
                l.renewal = has("Starting re-authentication")
                l.denied = false
            } else if has("Access denied") { l.denied = true
            } else if has("Reauthentication succeeded") || has("Connection was successfully established") { l.state = .succeeded
            } else if has("Failed to reauthenticate. Disconnecting") || has("Failed to connect") { l.state = .failed
            } else if has("User cancelled the connection") { l.state = .cancelled }
        }
        return l
    }

    // Check Point says "wrong user name or password" too when nobody approved on the phone.
    // A wrong password is refused at once; one refused this long after the try was
    // probably right, and the approval was missed.
    static let approvalMissed: TimeInterval = 20

    static func refusedLate(_ text: String, since: Date) -> Bool {
        guard let line = lines(text, since: since).last(where: { $0.contains("Access denied") }),
              let t = time(line, since: since) else { return false }
        return t - since.timeIntervalSince1970 >= approvalMissed
    }

    // ended by the user, in Check Point's own window or menu
    static func userEnded(_ text: String, since: Date) -> Bool {
        lines(text, since: since).contains { $0.contains("Disconnect initiated by user") || $0.contains("User cancelled the connection") }
    }

    // `trac info` itself adds "Client state is …" lines, which are no news
    static func lastEvent(_ text: String) -> String? {
        text.split(separator: "\n").last { $0.hasPrefix("[") && !$0.contains("Client state is") }.map(String.init)
    }

    private static func lines(_ text: String, since: Date) -> [Substring] {
        text.split(separator: "\n").filter { time($0, since: since) != nil }
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy dd MMM HH:mm:ss"
        return f
    }()

    // [24 Dec 18:16:24] User cancelled the connection
    // The time of a line, nil when it is older than `since`
    private static func time(_ line: Substring, since: Date) -> TimeInterval? {
        guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { return nil }
        let day = line[line.index(after: line.startIndex)..<close]
        let from = since.timeIntervalSince1970.rounded(.down)
        let year = Calendar(identifier: .gregorian).component(.year, from: since)
        // the log has no year, and a connection may last over New Year; lines from
        // earlier this year come out as "too far ahead" when read as next year's
        return [year, year + 1].compactMap { clock.date(from: "\($0) \(day)")?.timeIntervalSince1970 }
            .first { $0 >= from && $0 < from + 30 * 86400 }
    }
}

// What `trac info`, Check Point's own command line tool, says about its connections
struct CheckPointSite: Equatable {
    var name: String, status = "", active = false
    var connected: Bool { status == "Connected" }
    var changing: Bool { status.lowercased().contains("connecting") }   // Connecting, Reconnecting, Disconnecting

    static func parse(_ text: String) -> [CheckPointSite] {
        var sites: [CheckPointSite] = []
        for line in text.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("Conn "), l.hasSuffix(":") {
                sites.append(CheckPointSite(name: String(l.dropFirst(5).dropLast())))
            } else if !sites.isEmpty, l.hasPrefix("status: ") {
                sites[sites.count - 1].status = String(l.dropFirst(8))
            } else if !sites.isEmpty, l == "active site: true" {
                sites[sites.count - 1].active = true
            }
        }
        return sites
    }

    // the one the menu is about
    static func main(_ sites: [CheckPointSite]) -> CheckPointSite? {
        sites.first { $0.connected } ?? sites.first { $0.changing } ?? sites.first { $0.active } ?? sites.first
    }
}
