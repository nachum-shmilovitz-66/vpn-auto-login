// Sends a report, now or later. request(for:) is the only place that turns a report into
// what goes over the network, so locking reports needs a change only there.
import Foundation

enum FeedbackService {
    static let url = URL(string: "https://app-feedback.yuval-portfolio.workers.dev/feedback")!
    static let key = "shmilovitz-feedback-v1"   // not a secret: it is in every app and only turns away random posts
    static let address = "shmilovitz.feedback@gmail.com"

    enum Answer: Equatable {
        case sent
        case refused(String)          // final: trying again changes nothing
        case later(offline: Bool)     // offline: no server was reached
    }

    static func request(for r: FeedbackReport) -> Data {
        var fields = ["key": key, "app": FeedbackReport.appName, "id": r.id, "subject": r.subject, "body": r.body,
                      "zipName": r.zipName, "zipBase64": FeedbackZip.make(r.files).base64EncodedString()]
        if let i = r.impact { fields["impact"] = i.rawValue }
        return (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? Data()
    }

    static func answer(status: Int, _ data: Data) -> Answer {
        guard status == 200, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ok = o["ok"] as? NSNumber, CFGetTypeID(ok) == CFBooleanGetTypeID() else { return .later(offline: false) }
        if ok.boolValue { return .sent }
        if (o["retry"] as? Bool) == true { return .later(offline: false) }
        return .refused(String((o["message"] as? String ?? "no reason given").prefix(200)))
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    // `done` comes on the main thread
    static func post(_ body: Data, to url: URL = url, done: @escaping (Answer) -> Void) {
        let c = URLSessionConfiguration.ephemeral   // no cookies, no cache
        c.httpAdditionalHeaders = ["User-Agent": "feedback/1", "Accept-Language": "en"]   // not the Mac's version and languages
        let session = URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
        var r = URLRequest(url: url, timeoutInterval: 60)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        session.dataTask(with: r) { data, response, _ in
            let a = (response as? HTTPURLResponse).map { answer(status: $0.statusCode, data ?? Data()) } ?? .later(offline: true)
            DispatchQueue.main.async { done(a) }
        }.resume()
        session.finishTasksAndInvalidate()
    }

    // the same text in a new mail; the person sends it, or not
    static func mail(_ text: String, subject: String) -> URL? {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = address
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: String(text.prefix(12000)))]
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }
}

struct KeptFeedback: Codable, Equatable {
    var id: String
    var written: Date
    var text: String          // as it was shown, for the list and for email
    var subject: String
    var request: Data
    var tries = 0             // which wait comes next
    var reached = 0           // tries that reached a server
    var next: Date
    var offline = false       // the last try found no connection
    var stopped: String?      // why it is not tried any more
    var firstWords: String { String(text.dropFirst(subject.count).trimmingCharacters(in: .whitespacesAndNewlines).prefix { !$0.isNewline }.prefix(50)) }
}

// Reports that wait for the network, each a file only the user can read. While none waits,
// nothing runs. Main thread only.
final class FeedbackOutbox {
    static let maxReports = 5, maxBytes = 30 * 1024 * 1024, maxAge = 14 * 86400.0, maxReached = 10
    static let waits: [TimeInterval] = [60, 300, 1800, 3 * 3600, 6 * 3600]
    enum Outcome: Equatable { case sent, kept, next, refused(String), full, notKept }   // next: after the one being sent now

    private let folder: URL
    private let log: (String) -> Void
    var now: () -> Date = Date.init
    var random: (ClosedRange<Double>) -> Double = { Double.random(in: $0) }
    var online: () -> Bool = { true }
    var upload: (Data, @escaping (FeedbackService.Answer) -> Void) -> Void = { FeedbackService.post($0, done: $1) }
    var schedule: (TimeInterval, @escaping () -> Void) -> Timer? = { wait, run in
        let t = Timer(timeInterval: wait, repeats: false) { _ in run() }
        t.tolerance = wait / 10
        RunLoop.main.add(t, forMode: .common)
        return t
    }
    var changed: () -> Void = {}

    private(set) var kept: [KeptFeedback] = []
    private(set) var sending: String?
    private var timer: Timer?
    private var lastWake = Date.distantPast

    init(folder: URL, log: @escaping (String) -> Void) {
        self.folder = folder
        self.log = log
    }

    func isOld(_ k: KeptFeedback) -> Bool { now().timeIntervalSince(k.written) > FeedbackOutbox.maxAge }
    private func waits(_ k: KeptFeedback) -> Bool { k.stopped == nil && !isOld(k) }

    // at app start. Files are checked: a damaged one must not stop the app.
    func start() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "new" { try? FileManager.default.removeItem(at: f) }   // from a crash
        kept = files.filter { $0.pathExtension == "json" }.compactMap { f in
            guard var k = (try? Data(contentsOf: f)).flatMap({ try? JSONDecoder().decode(KeptFeedback.self, from: $0) }),
                  FeedbackOutbox.isID(k.id), f.lastPathComponent == k.id + ".json" else { return nil }
            k.tries = min(max(k.tries, 0), 1000)
            k.reached = min(max(k.reached, 0), FeedbackOutbox.maxReached)
            return k
        }.sorted { $0.written < $1.written }
        // nobody opened the window to see it, or its date can't be true
        for k in kept where now().timeIntervalSince(k.written) > 2 * FeedbackOutbox.maxAge || k.written > now().addingTimeInterval(86400) { delete(k.id) }
        for i in kept.indices where waits(kept[i]) { kept[i].next = now() }
        plan()
    }

    // stored first, then sent: a crash or a lost answer loses nothing, and the id keeps it single
    func send(_ r: FeedbackReport, done: @escaping (Outcome) -> Void) {
        let k = KeptFeedback(id: r.id, written: now(), text: r.preview, subject: r.subject, request: FeedbackService.request(for: r), next: now())
        guard kept.count < FeedbackOutbox.maxReports, kept.reduce(k.request.count, { $0 + $1.request.count }) <= FeedbackOutbox.maxBytes else { return done(.full) }
        kept.append(k)
        let stored = store(k)
        if sending != nil, stored { changed(); return done(.next) }
        attempt(k.id) { [weak self] a in
            switch a {
            case .sent: done(.sent)
            case .refused(let why): self?.delete(k.id); done(.refused(why))   // the form is still open and says why
            case .later where !stored: self?.delete(k.id); done(.notKept)
            case .later: self?.log("feedback: kept, will be sent later"); done(.kept)
            }
        }
    }

    func sendNow(_ id: String) {
        guard let i = kept.firstIndex(where: { $0.id == id }), !isOld(kept[i]) else { return }
        kept[i].stopped = nil
        attempt(id) { _ in }
    }

    func delete(_ id: String) {
        guard FeedbackOutbox.isID(id) else { return }
        kept.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: file(id))
        plan()
        changed()
    }

    // the window has shown them
    func deleteOld() { kept.filter(isOld).forEach { delete($0.id); log("feedback: a waiting report got too old") } }

    // the network is back: soon, not at once, and not again and again on a shaky one
    func networkCameUp() {
        guard kept.contains(where: { waits($0) && $0.offline }), now().timeIntervalSince(lastWake) >= 600 else { return }
        lastWake = now()
        let at = now().addingTimeInterval(random(5...60))
        for i in kept.indices where waits(kept[i]) && kept[i].offline { kept[i].next = min(kept[i].next, at) }
        plan()
    }

    private func plan() {
        timer?.invalidate()
        timer = nil
        guard sending == nil, let next = kept.filter(waits).map({ $0.next }).min() else { return }
        timer = schedule(max(1, next.timeIntervalSince(now()))) { [weak self] in self?.due() }
    }

    private func due() {
        timer = nil
        guard sending == nil, let k = kept.filter({ waits($0) && $0.next <= now() }).min(by: { $0.next < $1.next }) else { return plan() }
        guard online() else {
            put(off: k.id, offline: true)
            return plan()
        }
        attempt(k.id) { _ in }
    }

    private func put(off id: String, offline: Bool, reached: Bool = false) {
        guard let i = kept.firstIndex(where: { $0.id == id }) else { return }
        let wait = FeedbackOutbox.waits[min(kept[i].tries, FeedbackOutbox.waits.count - 1)]
        kept[i].tries += 1
        kept[i].offline = offline
        if reached { kept[i].reached += 1 }
        kept[i].next = now().addingTimeInterval(wait * random(0.8...1.2))
        if kept[i].reached >= FeedbackOutbox.maxReached { kept[i].stopped = "The feedback service did not take it." }
        store(kept[i])
    }

    private func attempt(_ id: String, done: @escaping (FeedbackService.Answer) -> Void) {
        // one at a time; this one is next when the other has ended
        guard sending == nil, let k = kept.first(where: { $0.id == id }) else { changed(); return done(.later(offline: false)) }
        timer?.invalidate()
        timer = nil
        sending = id
        changed()
        upload(k.request) { [weak self] a in
            guard let self = self else { return }
            self.sending = nil
            switch a {
            case .sent:
                self.log("feedback: sent")
                self.delete(id)
            case .refused(let why):
                self.log("feedback: refused by the service")
                if let i = self.kept.firstIndex(where: { $0.id == id }) { self.kept[i].stopped = why; self.store(self.kept[i]) }
            case .later(let offline): self.put(off: id, offline: offline, reached: !offline)
            }
            done(a)
            self.plan()
            self.changed()
        }
    }

    // MARK: files

    static func isID(_ s: String) -> Bool { s.count == 32 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
    private func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".json") }

    @discardableResult private func store(_ k: KeptFeedback) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var dir = folder, no = URLResourceValues()
        no.isExcludedFromBackup = true
        try? dir.setResourceValues(no)
        guard let data = try? JSONEncoder().encode(k) else { return false }
        let new = folder.appendingPathComponent(k.id + ".new")
        try? fm.removeItem(at: new)
        guard fm.createFile(atPath: new.path, contents: data, attributes: [.posixPermissions: 0o600]), rename(new.path, file(k.id).path) == 0 else {
            try? fm.removeItem(at: new)
            log("feedback: could not be stored")
            return false
        }
        return true
    }
}
