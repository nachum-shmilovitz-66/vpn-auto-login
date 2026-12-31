#!/bin/bash
# Unit tests for the watcher scripts. Runs on the Mac, offline, without Chrome,
# FortiClient or the menu bar app: each test extracts the function it checks
# from the real script, so nothing here drives other apps or touches the log.
#
#   ./tests/run-tests.sh        exit 0 = all passed
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()   { pass=$((pass + 1)); printf '  ok    %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  FAIL  %s\n' "$1"; [[ -n "${2:-}" ]] && printf '        %s\n' "$2"; }
eq()   { [[ "$2" == "$3" ]] && ok "$1" || bad "$1" "want [$3] got [$2]"; }
fn()   { sed -n "/^$1() {/,/^}/p" "$2"; }   # a function's source from a script

echo "config file (vpn-auto-login.sh)"
mkdir -p "$T/home"
cat > "$T/home/.vpn-auto-login.conf" <<EOF
GMAIL_ACCOUNT="\$(touch $T/pwn1)\`touch $T/pwn2\`a@b.co"
VPN_IP_PREFIX=10.0;touch $T/pwn3
PATH=/evil
EOF
sed -n '/^GMAIL_ACCOUNT=""/,/^GMAIL_DOMAIN=/p' "$DIR/vpn-auto-login.sh" > "$T/parse.sh"
echo 'printf "%s\n%s\n%s\n" "$GMAIL_ACCOUNT" "$VPN_IP_PREFIX" "$PATH"' >> "$T/parse.sh"
out="$(HOME="$T/home" PATH=/usr/bin:/bin /bin/bash "$T/parse.sh" 2>/dev/null)"
[[ ! -e "$T/pwn1" && ! -e "$T/pwn2" && ! -e "$T/pwn3" ]] && ok "hostile values are never run" || bad "hostile values are never run"
eq "invalid VPN_IP_PREFIX is dropped" "$(sed -n 2p <<< "$out")" ""
eq "unknown keys (PATH) are ignored" "$(sed -n 3p <<< "$out")" "/usr/bin:/bin"
printf 'GMAIL_ACCOUNT="first.last@example.com"\nVPN_IP_PREFIX="10.212."\n' > "$T/home/.vpn-auto-login.conf"
out="$(HOME="$T/home" /bin/bash "$T/parse.sh" 2>/dev/null)"
eq "quoted values are read" "$(head -2 <<< "$out" | tr '\n' ' ')" "first.last@example.com 10.212. "

echo "email check"
eval "$(sed -n '/^valid_email()/p' "$DIR/vpn-auto-login.sh")"
for e in first.last@example.com a+b@x.co.uk; do valid_email "$e" && ok "accepts $e" || bad "accepts $e"; done
for e in "a'b@x.co" 'a\b@x.co' 'a"b@x.co' 'a$(id)@x.co' 'a b@x.co' 'nobody' 'a@x' $'a@x.co\nb'; do
    valid_email "$e" && bad "rejects $(printf %q "$e")" || ok "rejects $(printf %q "$e")"
done

echo "with_timeout"
eval "$(fn with_timeout "$DIR/vpn-auto-login.sh")"
out="$(with_timeout 1 sleep 5)"; rc=$?
eq "kills a hung command after its limit" "$rc:$out" "124:[timed out after 1s]"
eq "passes the output of a quick command" "$(with_timeout 5 echo hi)" "hi"
eq "keeps the exit status" "$(with_timeout 5 bash -c 'exit 3'; echo $?)" "3"
eq "env set before it reaches the command" "$(FOO=bar with_timeout 5 bash -c 'echo $FOO')" "bar"

echo "after OK in the FortiClient dialog (await_tunnel)"
eval "$(fn await_tunnel "$DIR/vpn-auto-login.sh")"
# each step of the script is one look at the dialog: d = open, - = closed; the tunnel comes up at step UP
tunnel() { ( CONNECT_TIMEOUT="$3" UP="$2" looks="$1" n=0
    vpn_up() { (( n >= UP )); }
    dialog_present() { local c="${looks:n:1}"; n=$((n + 1)); [[ "$c" == d ]]; }
    sleep() { :; }
    await_tunnel; echo $? ); }
eq "connected" "$(tunnel ---- 3 30)" "0"
eq "the same dialog still open: rejected" "$(tunnel d 9 30)" "1"
eq "closed, then a new dialog: the next login" "$(tunnel --d 9 30)" "2"
eq "nothing happens: no tunnel" "$(tunnel "" 999999999 1)" "3"

echo "dialogs announced by the menu bar app (next_dialog)"
eval "$(fn next_dialog "$DIR/vpn-auto-login.sh")"
# prints the number of each dialog handled; $2 = what dialog_present answers, one letter per call
said() { ( HANDLED=0 looks="$2" n=0
    dialog_present() { local c="${looks:n:1}"; n=$((n + 1)); [[ "$c" == d ]]; }
    exec 3< <(printf "$1"); while next_dialog; do printf '%s ' "$HANDLED"; done; echo end ); }
eq "each dialog is handled once" "$(said 'dialog 1\ndialog 1\ndialog 1\ndialog 2\ndialog 2\n' dddd)" "1 2 end"
eq "a dialog that closed meanwhile is skipped" "$(said 'dialog 1\ndialog 2\n' -d)" "2 end"
eq "looked at again when the check failed once" "$(said 'dialog 1\ndialog 1\n' -d)" "1 end"
eq "other text is ignored" "$(said 'x\ndialog a[$(touch /dev/null)]\ndialog\ndialog 08\n' dddd)" "8 end"
mkdir -p "$T/w"; ( sleep 1 ) | HOME="$T/w" LOG="$T/w/log" FAL_DIALOGS=stdin /bin/bash "$DIR/vpn-auto-login.sh" --watch 2>/dev/null
eq "the script ends with the app" "$?" "0"

echo "connected means FortiClient's own connection (vpn_up)"
eval "$(fn vpn_up "$DIR/vpn-auto-login.sh")"
up() { ( VPN_IP_PREFIX="" BASELINE=""
    eval "scutil() { printf '%s\n' '* ($1)  A1 VPN (com.fortinet.forticlient.macos.vpn)' '* (Connected)  B2 VPN (com.checkpoint.CheckPoint-VPN.app)'; }"
    utun_addrs() { echo "utun9 192.0.2.7"; }
    vpn_up && echo yes || echo no ); }
eq "Check Point connecting meanwhile does not count" "$(up Disconnected)" "no"
eq "FortiClient connected" "$(up Connected)" "yes"

echo "notify text stays data"
eval "$(sed -n '/^notify()/p' "$DIR/vpn-auto-login.sh")"
grep -q "item 1 of argv" <<< "$(declare -f notify)" && ok "notify passes the text as an argument" || bad "notify passes the text as an argument"

echo "Gmail feed parsing (lib/gmail-parse.js)"
if command -v node >/dev/null; then
    feed='<feed><title>Gmail - Inbox for a@b.co</title>
<entry><title>AuthCode: 111111</title><issued>2026-12-20T07:00:00Z</issued></entry>
<entry><title>AuthCode: 222222</title><issued>2026-12-20T07:05:00Z</issued></entry>
<entry><title>Lunch at 12</title><issued>2026-12-20T07:06:00Z</issued></entry>
<entry><title>authcode:333333</title><issued>2026-12-20T06:00:00Z</issued></entry></feed>'
    parse() { node -e '
        global.window = { __fcFeed: process.argv[1], __fcSince: process.argv[2], __fcAfter: process.argv[3] };
        console.log(eval(require("fs").readFileSync(process.argv[4], "utf8")));' "$1" "$2" "$3" "$DIR/lib/gmail-parse.js"; }
    eq "newest code since the dialog" "$(parse "$feed" 2026-12-20T06:30:00Z "")" "222222|2026-12-20T07:05:00Z"
    eq "never the code used last, nor older ones" "$(parse "$feed" 2026-12-20T06:30:00Z 2026-12-20T07:05:00Z)" "none"
    eq "a newer code after the one used" "$(parse "$feed" 2026-12-20T06:30:00Z 2026-12-20T07:00:00Z)" "222222|2026-12-20T07:05:00Z"
    eq "nothing new = none" "$(parse "$feed" 2026-12-20T08:00:00Z "")" "none"
    low='<feed><entry><title>authcode:333333</title><issued>2026-12-20T06:00:00Z</issued></entry></feed>'
    eq "case-insensitive subject" "$(parse "$low" 2026-12-20T05:00:00Z "")" "333333|2026-12-20T06:00:00Z"
    eq "feed still loading" "$(parse pending "" "")" "pending"
    eq "errors pass through" "$(parse 'ERR:no login' "" "")" "ERR:no login"
    node -e "new Function(require('fs').readFileSync('$DIR/lib/gmail-start.js','utf8'))" 2>/dev/null \
        && ok "gmail-start.js parses" || bad "gmail-start.js parses"
else
    echo "  skip  node not installed"
fi

echo "JavaScript string escaping (jsStr in lib/gmail-code.applescript)"
{ sed -n '/^on jsStr(t)/,/^end jsStr/p' "$DIR/lib/gmail-code.applescript"
  printf 'on run argv\n\treturn jsStr(item 1 of argv)\nend run\n'; } > "$T/js.applescript"
for s in "x'+alert(1)+'" "x\\';alert(1)//" "a\\\\'b" "x</script>"; do
    lit="$(osascript "$T/js.applescript" "$s")"
    if command -v node >/dev/null; then
        got="$(node -e 'try{process.stdout.write(eval(process.argv[1]))}catch(e){process.stdout.write("SYNTAX ERROR")}' "$lit")"
        eq "literal of $(printf %q "$s") stays one string" "$got" "$s"
    fi
done

echo "problem report masks (lib/collect-report.sh)"
eval "$(fn mask "$DIR/lib/collect-report.sh")"
eval "$(fn mask_net "$DIR/lib/collect-report.sh")"
eq "email local part" "$(mask <<< 'from first.last@example.com')" "from f***t@example.com"
eq "one-letter email" "$(mask <<< 'to a@example.com')" "to *@example.com"
eq "logged code" "$(mask <<< 'got code 12****')" "got code ******"
eq "AuthCode with space" "$(mask <<< 'AuthCode : 123456')" "AuthCode : ******"
eq "VPN user name" "$(mask <<< 'Username: jdoe, Server: x')" "Username: <masked>, Server: x"
eq "IPv4 keeps two parts" "$(mask_net <<< 'inet 10.212.134.7 gw 192.168.1.1')" "inet 10.212.x.x gw 192.168.x.x"
eq "host name dropped" "$(mask_net <<< "host $(hostname -s)")" "host <host>"

echo "release page link (releasePage in app/VPNAutoLogin.swift)"
if command -v swiftc >/dev/null; then
    { echo 'import Foundation'
      sed -n '/private static func releasePage(/,/^    }$/p' "$DIR/app/VPNAutoLogin.swift" | sed 's/private static func/func/'
      echo 'let list = URL(string: "https://github.com/o/r/releases")!'
      echo 'let old = URL(string: "https://github.com/o/old/releases")!'
      echo 'for a in CommandLine.arguments.dropFirst() { print(releasePage(a, list: list, old: old).absoluteString) }'
    } > "$T/main.swift"
    list="https://github.com/o/r/releases"
    if swiftc -swift-version 5 -o "$T/page" "$T/main.swift" 2>"$T/page.err"; then
        eq "own release page is kept" "$("$T/page" "$list/tag/v1.2.3")" "$list/tag/v1.2.3"
        eq "the repository's old name too" "$("$T/page" "https://github.com/o/old/releases/tag/v1")" "https://github.com/o/old/releases/tag/v1"
        for u in "http://github.com/o/r/releases/tag/v1" "https://evil.example/o/r/releases/tag/v1" \
                 "https://github.com.evil.example/o/r/releases/tag/v1" "https://github.com@evil.example/o/r/releases/tag/v1" \
                 "https://github.com/x/y/releases/tag/v1" "$list/tag/../../../../x/y" "file:///o/r/releases/tag/v1" ""; do
            eq "falls back to the list: ${u:-(empty)}" "$("$T/page" "$u")" "$list"
        done
    else
        bad "releasePage compiles" "$(head -3 "$T/page.err")"
    fi
else
    echo "  skip  swiftc not installed"
fi

echo "Check Point rules (app/CheckPointPolicy.swift)"
if command -v swiftc >/dev/null; then
    mkdir -p "$T/cp"; cp "$DIR/app/CheckPointPolicy.swift" "$DIR/app/OfficeNetwork.swift" "$DIR/app/FortiLog.swift" "$DIR/app/SettingsRules.swift" "$T/cp/"
    cat > "$T/cp/main.swift" <<'SWIFT'
import Foundation
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
var p = CheckPointPolicy()
func go(_ s: CheckPointPolicy.Seen, _ t: Double, pw: Bool = true, offer: Bool = true, here: Bool = true) -> CheckPointPolicy.Action {
    p.step(s, now: t0.addingTimeInterval(t), hasPassword: pw, mayOffer: offer, userPresent: here)
}
func stepOff(_ t: Double) -> CheckPointPolicy.Action {
    p.step(.ready, now: t0.addingTimeInterval(t), hasPassword: true, mayOffer: true, userPresent: true, place: .office)
}
func check(_ name: String, _ got: [CheckPointPolicy.Action], _ want: [CheckPointPolicy.Action]) {
    print((got == want ? "ok" : "bad") + "|" + name)
}
check("fills once per dialog", [go(.none, 0), go(.ready, 2), go(.ready, 4), go(.busy, 6), go(.ready, 8)], [.nothing, .fill, .nothing, .nothing, .nothing])
check("same dialog still open after 90 s pauses, once", [go(.ready, 95), go(.ready, 97)], [.pause, .nothing])
check("paused: a new dialog is not filled, but asks once", [go(.none, 100), go(.ready, 9000), go(.ready, 9002)], [.nothing, .askPaused, .nothing])
p.paused = true
check("paused and declined: silent", [go(.none, 9004), go(.ready, 9006, offer: false)], [.nothing, .nothing])
p.reset()
check("resume fills the open dialog", [go(.ready, 9008)], [.fill])
check("dialog back soon after a try pauses", [go(.none, 9010), go(.ready, 9040), go(.ready, 9042)], [.nothing, .pause, .nothing])
p = CheckPointPolicy()
check("a login hours later is filled", [go(.ready, 0), go(.none, 10), go(.ready, 7200)], [.fill, .nothing, .fill])
p = CheckPointPolicy(paused: false, lastTry: t0)
check("a restart is not one more try", [go(.ready, 30)], [.pause])
p = CheckPointPolicy(paused: false, lastTry: t0)
check("a clock set back is not one more try", [go(.ready, -30)], [.pause])
p = CheckPointPolicy()
check("no answer from Check Point does not reset the dialog", [go(.ready, 0), go(.unknown, 2), go(.ready, 4)], [.fill, .nothing, .nothing])
p = CheckPointPolicy()
check("user typing: hands off until the next dialog", [go(.typing, 0), go(.ready, 2), go(.none, 4), go(.ready, 6)], [.nothing, .nothing, .nothing, .fill])
p = CheckPointPolicy()
check("user typing: no offer either", [go(.typing, 0, pw: false), go(.ready, 2, pw: false)], [.nothing, .nothing])
p = CheckPointPolicy()
check("locked screen: waits", [go(.ready, 0, here: false), go(.ready, 2)], [.nothing, .fill])
p = CheckPointPolicy()
check("offers to save once per dialog", [go(.ready, 0, pw: false), go(.ready, 2, pw: false), go(.none, 4, pw: false), go(.ready, 6, pw: false)], [.offerSave, .nothing, .nothing, .offerSave])
p = CheckPointPolicy()
check("declined: no offer", [go(.ready, 0, pw: false, offer: false)], [.nothing])
p = CheckPointPolicy()
check("at the office: says so once, never fills", [stepOff(0), stepOff(2), stepOff(200)], [.sayOff, .nothing, .nothing])
check("office mark removed with the dialog open: fills", [go(.ready, 202)], [.fill])
p = CheckPointPolicy(paused: true)
check("at the office: a paused login does not ask", [stepOff(0), stepOff(2)], [.sayOff, .nothing])
p = CheckPointPolicy()
_ = go(.ready, 0); p.notSent()
check("not sent: same dialog not tried twice, next one is", [go(.ready, 200), go(.none, 202), go(.ready, 204)], [.nothing, .nothing, .fill])
func same(_ name: String, _ got: String?, _ want: String?) { print((got == want ? "ok" : "bad") + "|" + name) }
same("office: company domain", OfficeNetwork.id(interface: "en0", domain: "Corp.Example.com.", routerMAC: "AA:BB:CC:00:11:22"), "domain:corp.example.com")
same("office: no domain, the router", OfficeNetwork.id(interface: "en7", domain: nil, routerMAC: "AA:BB:CC:00:11:22"), "router:aa:bb:cc:00:11:22")
same("office: a home router's domain identifies nothing", OfficeNetwork.id(interface: "en0", domain: "home", routerMAC: "aa:bb:cc:00:11:22"), "router:aa:bb:cc:00:11:22")
same("office: VPN tunnels are ignored", OfficeNetwork.id(interface: "utun4", domain: "corp.example.com", routerMAC: nil), nil)
same("office: nothing to recognize", OfficeNetwork.id(interface: "en0", domain: "", routerMAC: "00:00:00:00:00:00"), nil)
func place(_ name: String, _ got: Place, _ want: Place) { same("office: " + name, got.rawValue, want.rawValue) }
place("the company's servers are known here", OfficeNetwork.decide(["router:a"], off: [], on: [], company: true, answers: [.yes]), .office)
place("office cable, guest Wi-Fi", OfficeNetwork.decide(["router:a", "router:b"], off: [], on: [], company: true, answers: [.no, .yes]), .office)
place("home", OfficeNetwork.decide(["router:a"], off: [], on: [], company: true, answers: [.no]), .outside)
place("home, one connection silent", OfficeNetwork.decide(["router:a", "router:b"], off: [], on: [], company: true, answers: [.silent, .no]), .outside)
place("no answer at all", OfficeNetwork.decide(["router:a"], off: [], on: [], company: true, answers: [.silent]), .unsure)
place("the user said office", OfficeNetwork.decide(["router:a"], off: ["router:a"], on: [], company: true, answers: [.no]), .office)
place("the user said not the office", OfficeNetwork.decide(["router:a"], off: [], on: ["router:a"], company: true, answers: [.yes]), .outside)
place("a choice for another network", OfficeNetwork.decide(["router:a"], off: ["router:b"], on: [], company: true, answers: [.no]), .outside)
place("a Mac without a company domain never asks", OfficeNetwork.decide(["router:a"], off: [], on: [], company: false, answers: [.silent]), .outside)
func srv(_ host: String) -> [UInt8] { [0, 0, 0, 100, 1, 133] + host.split(separator: ".").flatMap { [UInt8($0.utf8.count)] + Array($0.utf8) } + [0] }
for (what, company, network, mine, where_, shows) in [
    ("found by itself", true, true, false, Place.office, OfficeShown.text("This is the office.", mine: false)), ("at home", true, true, false, .outside, .text("This is not the office.", mine: false)),
    ("the user's own answer can be forgotten", true, true, true, .office, .text("You said that this is the office.", mine: true)), ("not known yet", true, true, false, nil, .text("Checking…", mine: false)),
    ("no network", true, false, false, .outside, .text("No Wi-Fi or cable network to recognize.", mine: false)),
    ("other Macs keep the checkbox", false, true, true, .office, .checkbox(true)), ("other Macs, not ticked", false, true, false, nil, .checkbox(false))] as [(String, Bool, Bool, Bool, Place?, OfficeShown)] {
    same("office in Settings: \(what)", "\(OfficeNetwork.shown(company: company, network: network, mine: mine, place: where_))", "\(shows)")
}
same("office: a company server", "\(OfficeNetwork.isCompanyServer(srv("DC01.corp.example.com"), domain: "corp.example.com"))", "true")
same("office: a provider's catch-all server", "\(OfficeNetwork.isCompanyServer(srv("search.provider.net"), domain: "corp.example.com"))", "false")
same("office: a cut-off record", "\(OfficeNetwork.isCompanyServer([0, 0, 0, 1, 1, 133, 40, 65], domain: "corp.example.com"))", "false")
p = CheckPointPolicy()
func unsure(_ t: Double) -> CheckPointPolicy.Action { p.step(.ready, now: t0.addingTimeInterval(t), hasPassword: true, mayOffer: true, userPresent: true, place: .unsure) }
check("unsure: asks once, fills nothing", [unsure(0), unsure(2), unsure(200)], [.askPlace, .nothing, .nothing])
p.placeAnswered()
check("unsure, then not the office: fills", [go(.ready, 202)], [.fill])
p.wentThrough()
check("a new dialog soon after a good login: fills", [go(.none, 210), go(.ready, 220)], [.nothing, .fill])
p = CheckPointPolicy(); _ = go(.none, 0); p.leaveAlone()
check("dialog right after Disconnect: left alone, the next one is not", [go(.ready, 1), go(.ready, 200), go(.none, 201), go(.ready, 202)], [.nothing, .nothing, .nothing, .fill])
let info = "\nTrac connections:\n\nConn Old VPN: \n\tgw: 192.0.2.1\n\tstatus: Idle\n\tactive site: false\nConn Work VPN: \n\tgw: 192.0.2.2\n\tstatus: Connected\n\tactive site: true\n\tgateway list: \n\t*(Connected)\tGW-1\n\t (Idle)\tGW-2\n"
let sites = CheckPointSite.parse(info)
same("trac info: names", sites.map { $0.name }.joined(separator: ","), "Old VPN,Work VPN")
same("trac info: the connected one", CheckPointSite.main(sites).map { "\($0.name) \($0.connected)" }, "Work VPN true")
same("trac info: idle, the active one", CheckPointSite.main(CheckPointSite.parse(info.replacingOccurrences(of: "status: Connected", with: "status: Idle"))).map { "\($0.name) \($0.connected)" }, "Work VPN false")
p = CheckPointPolicy(); _ = go(.ready, 0); _ = go(.none, 20)
same("a cancelled login is not a failed one", "\(p.cancelled(now: t0.addingTimeInterval(28)))", "true")
check("the dialog after a cancelled login: fills", [go(.ready, 28)], [.fill])
_ = go(.none, 40); same("cancelled twice in a row: still fine", "\(p.cancelled(now: t0.addingTimeInterval(50)))", "true")
_ = go(.ready, 50); _ = go(.none, 60)
same("cancelled a third time: the usual rule", "\(p.cancelled(now: t0.addingTimeInterval(70)))", "false")
check("and then it pauses and asks", [go(.ready, 70)], [.pause])
let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy-MM-dd HH:mm:ss"
func at(_ s: String) -> Date { df.date(from: s)! }
let cut = "[24 Dec 18:16:02] Starting new connection (0x2)\n[24 Dec 18:16:24] Disconnect initiated by user\n[24 Dec 18:16:24] User cancelled the connection\n[24 Dec 18:16:30] Client state is idle\n"
func yes(_ name: String, _ got: Bool, _ want: Bool) { same(name, "\(got)", "\(want)") }
yes("Check Point's log: cancelled", CheckPointHistory.cancelled(cut, since: at("2026-12-24 18:16:02")), true)
yes("Check Point's log: an older cancel does not count", CheckPointHistory.cancelled(cut, since: at("2026-12-24 18:16:25")), false)
yes("Check Point's log: a year-old cancel does not count", CheckPointHistory.cancelled(cut, since: at("2027-12-24 18:20:00")), false)
let denied = "IKE connection failed, error code=-1000. Reason: Access denied - wrong user name or password \n"
let tried = at("2026-12-24 18:16:30")
yes("Check Point's log: refused at once, a wrong password", CheckPointHistory.refusedLate("[24 Dec 18:16:33] " + denied, since: tried), false)
yes("Check Point's log: refused after a minute, no approval", CheckPointHistory.refusedLate("[24 Dec 18:17:26] " + denied, since: tried), true)
yes("Check Point's log: an earlier refusal does not count", CheckPointHistory.refusedLate("[24 Dec 18:15:00] " + denied, since: tried), false)
yes("Check Point's log: no refusal", CheckPointHistory.refusedLate("[24 Dec 18:17:26] User cancelled the connection\n", since: tried), false)
yes("Check Point's log: refused is never cancelled", CheckPointHistory.cancelled(cut + "[24 Dec 18:16:31] IKE connection failed, error code=-1000. Reason: Access denied - wrong user name or password \n", since: at("2026-12-24 18:16:02")), false)
yes("Check Point's log: over New Year", CheckPointHistory.cancelled("[1 Jan 00:00:10] User cancelled the connection", since: at("2026-12-31 23:59:50")), true)
yes("Check Point's log: a logoff is not the user's disconnect", CheckPointHistory.userEnded("[24 Dec 18:11:28] logoff event, state connected, disconnecting user\n", since: at("2026-12-24 14:00:00")), false)
yes("Check Point's log: disconnected by the user", CheckPointHistory.userEnded(cut, since: at("2026-12-24 14:00:00")), true)
same("Check Point's log: trac's own lines are no news", CheckPointHistory.lastEvent(cut), "[24 Dec 18:16:24] User cancelled the connection")
// 28 Dec: a renewal nobody approved, then the app's own reconnect, without a dialog
let renew = "[28 Dec 21:14:42] Authentication is about to expire, trying to reauthenticate (0x2)\n[28 Dec 21:14:51] Starting re-authentication (0x2)\n"
let lapsed = "[28 Dec 21:16:02] Client state is connected\n[28 Dec 21:16:02] State is connected. Failed to reauthenticate. Disconnecting (0x2).\n"
let again = "[28 Dec 21:16:17] User pressed connect\n[28 Dec 21:16:18] Starting new connection (0x2)\n[28 Dec 21:16:18] Policy changed, restarting connection (0x2)\n[28 Dec 21:16:18] Starting new connection (0x2)\n"
let nobody = "[28 Dec 21:17:28] IKE connection failed, error code=-1000. Reason: Negotiation with site failed.\n[28 Dec 21:17:29] Failed to connect (0x2)\n"
let t2 = at("2026-12-28 21:14:51"), t3 = at("2026-12-28 21:16:17")
func login(_ name: String, _ text: String, _ since: Date, _ want: CheckPointHistory.Login) { same("Check Point login: " + name, "\(CheckPointHistory.login(text, since: since))", "\(want)") }
login("nothing yet", "", t2, .init())
login("a renewal waits, though the VPN is still connected", renew, t2, .init(state: .waiting, requests: 1, renewal: true))
login("a renewal that was approved", renew + "[28 Dec 21:15:07] State is connected. Reauthentication succeeded (0x2)\n", t2, .init(state: .succeeded, requests: 1, renewal: true))
login("a renewal nobody approved", renew + lapsed, t2, .init(state: .failed, requests: 1, renewal: true))
login("a reconnect asks once, though it is logged twice", renew + lapsed + again, t3, .init(state: .waiting, requests: 1))
login("a reconnect nobody approved", renew + lapsed + again + nobody, t3, .init(state: .failed, requests: 1))
login("an earlier failure does not count", renew + lapsed, t3, .init())
login("connected", again + "[28 Dec 21:16:30] Connection was successfully established (0x2)\n", t3, .init(state: .succeeded, requests: 1))
login("cancelled", again + "[28 Dec 21:16:40] User cancelled the connection\n", t3, .init(state: .cancelled, requests: 1))
login("refused", again + "[28 Dec 21:16:20] " + denied + "[28 Dec 21:16:20] Failed to connect (0x2)\n", t3, .init(state: .failed, requests: 1, denied: true))
login("Check Point asks again by itself", renew + "[28 Dec 21:16:01] State is connected. Failed to reauthenticate. Trying to reauthenticate again (0x2) in 0 seconds\n[28 Dec 21:16:01] Starting re-authentication (0x2)\n", t2, .init(state: .waiting, requests: 2, renewal: true))
p = CheckPointPolicy(); _ = go(.ready, 0); _ = go(.none, 5); p.renewalMissed()
check("after a missed renewal: one more fill, then it asks", [go(.ready, 86), go(.none, 90), go(.ready, 160)], [.fill, .nothing, .pause])
var k = CheckPointKeep()
k.connected(); k.giveUp(); k.down(now: t0); yes("reconnect: not after a refused password", k.isDue(now: t0 + 60) || k.willTry, false)
k = CheckPointKeep()
k.down(now: t0); yes("reconnect: never connected, stays off", k.isDue(now: t0 + 60), false)
k.connected(); k.down(now: t0)
yes("reconnect: not at once", k.isDue(now: t0 + 5), false)
yes("reconnect: 10 s after a drop", k.isDue(now: t0 + 10), true)
k.trying(); k.down(now: t0 + 20)
yes("reconnect: one try per drop", k.isDue(now: t0 + 600), false)
k.connected(); k.down(now: t0 + 700); yes("reconnect: again after the next drop", k.isDue(now: t0 + 710), true)
k.changing(); yes("reconnect: not while Check Point reconnects by itself", k.isDue(now: t0 + 720), false)
k.connected(); k.userDisconnects(); k.down(now: t0 + 800); yes("reconnect: not after Disconnect", k.isDue(now: t0 + 900), false)
k = CheckPointKeep(wanted: true); k.down(now: t0); yes("reconnect: remembered over a restart", k.isDue(now: t0 + 10), true)
let head = "20261224 18:16:42.298 TZ=+0200 [FortiTray:INFO] VpnManager.swift:1192 VPN connecting\n"
let tail = "20261224 18:18:06.053 TZ=+0200 [FortiTray:DEBG] VpnManager.swift:1021 On VPN disconnected\n"
let t1 = at("2026-12-24 18:16:39")
func ended(_ name: String, _ text: String, _ want: FortiLog.End?) { same("FortiClient's log: " + name, "\(String(describing: FortiLog.end(text, since: t1)))", "\(String(describing: want))") }
ended("still waiting for the code", head, nil)
ended("cancelled", head + "20261224 18:18:05.997 TZ=+0200 [FortiTray:INFO] VpnManager.swift:3379 Notification: Login canceled\n" + tail, .cancelled)
ended("refused", head + "20261224 18:18:05.917 TZ=+0200 [FortiTray:INFO] VpnManager.swift:1151 VPN disconnected because of error: Login failed. Permission denied.\n" + tail, .failed("Login failed. Permission denied."))
ended("a new login after a failed one", head + tail + head.replacingOccurrences(of: "18:16:42", with: "18:19:05"), nil)
ended("the end of an earlier login", tail.replacingOccurrences(of: "18:18:06", with: "18:16:40"), nil)
func order(_ last: String?) -> String { FortiProfiles.order(["Test 4", "Test 3", "test 1", "Test 2"], last: last).joined(separator: ",") }
same("FortiClient's menu: the last connection first", order("Test 3"), "Test 3,test 1,Test 2,Test 4")
same("FortiClient's menu: no last connection", order(nil), "test 1,Test 2,Test 3,Test 4")
same("FortiClient's menu: a deleted last connection", order("Gone"), "test 1,Test 2,Test 3,Test 4")
same("Settings opens on FortiClient while the address is missing", SettingsRules.firstTab(["General", "FortiClient"], last: "General", needsEmail: true), "FortiClient")
same("Settings opens on the last tab", SettingsRules.firstTab(["General", "FortiClient", "Check Point"], last: "Check Point", needsEmail: false), "Check Point")
same("Settings: a tab that is gone", SettingsRules.firstTab(["General", "FortiClient"], last: "Check Point", needsEmail: false), "General")
var restart = ScriptRestart()
same("no changed setting, no restart", String(restart.now(loginRunning: false)), "false")
restart.settingChanged()
same("a changed setting waits for the login", String(restart.now(loginRunning: true)), "false")
same("and restarts after it", String(restart.now(loginRunning: false)), "true")
restart.started()
same("once", String(restart.now(loginRunning: false)), "false")
for (what, running, failed, option, shown) in [("while all is well", true, false, false, "false"), ("when code filling stopped", false, false, false, "true"),
                                               ("after a failed login", true, true, false, "true"), ("with Option held", true, false, true, "true")] {
    same("Restart Code Filling \(what)", String(ScriptRestart.offered(running: running, loginFailed: failed, optionHeld: option)), shown)
}
same("trac info: nothing usable", CheckPointSite.main(CheckPointSite.parse("Service is not running"))?.name, nil)
SWIFT
    if swiftc -swift-version 5 -o "$T/cp/run" "$T/cp/"*.swift 2>"$T/cp/err"; then
        while IFS='|' read -r r name; do [[ "$r" == ok ]] && ok "$name" || bad "$name"; done < <("$T/cp/run")
    else
        bad "CheckPointPolicy compiles" "$(head -3 "$T/cp/err")"
    fi
else
    echo "  skip  swiftc not installed"
fi
echo "Settings window (app/SettingsWindow.swift), changes without a Save button"
if command -v swiftc >/dev/null; then
    if swiftc -swift-version 5 -parse-as-library -o "$T/settings" "$DIR/tests/settings-window.swift" "$DIR/app/SettingsWindow.swift" "$DIR/app/SettingsRules.swift" 2>"$T/settings.err"; then
        while IFS='|' read -r r name; do [[ "$r" == ok ]] && ok "$name" || bad "$name"; done < <("$T/settings" 2>/dev/null || echo "bad|the test ended early")
    else
        bad "Settings window compiles" "$(grep error "$T/settings.err" | head -3)"
    fi
else
    echo "  skip  swiftc not installed"
fi
echo "Menu bar icon (app/MenuBarIcon.swift)"
if command -v swiftc >/dev/null; then
    mkdir -p "$T/icon"; cp "$DIR/app/MenuBarIcon.swift" "$T/icon/"
    cat > "$T/icon/main.swift" <<'SWIFT'
import AppKit
_ = NSApplication.shared
typealias VPN = MenuBarIcon.VPN
func check(_ name: String, _ good: Bool) { print((good ? "ok" : "bad") + "|" + name) }
let off = VPN(app: "FortiClient", connectedTo: nil), on = VPN(app: "Check Point", connectedTo: "Office VPN")
check("nothing connected", !MenuBarIcon.connected([off, VPN(app: "Check Point", connectedTo: nil)]) && !MenuBarIcon.connected([]))
check("one connected is enough", MenuBarIcon.connected([off, on]))
check("connecting is not connected", !MenuBarIcon.connected([VPN(app: "Check Point", connectedTo: nil, doing: "connecting…")]))
check("tooltip: which VPN is connected", MenuBarIcon.toolTip([off, on], note: nil) == "FortiClient: not connected\nCheck Point: connected to Office VPN")
check("tooltip: connecting, and a note", MenuBarIcon.toolTip([VPN(app: "FortiClient", connectedTo: nil, doing: "connecting…")], note: "Stopped") == "FortiClient: connecting…\nStopped")
check("tooltip: no VPN app", MenuBarIcon.toolTip([], note: nil) == "VPN Auto Login")
// how much of the picture is drawn
func drawn(_ im: NSImage?) -> Double {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    im?.draw(in: NSRect(x: 0, y: 0, width: 40, height: 40))
    var n = 0.0
    for x in 0..<40 { for y in 0..<40 { n += Double(r.colorAt(x: x, y: y)?.alphaComponent ?? 0) } }
    return n / 1600
}
let idle = MenuBarIcon.image(connected: false), connected = MenuBarIcon.image(connected: true)
for (what, icon) in [("not connected", idle), ("connected", connected)] {
    let box = icon.flatMap { MenuBarIcon.shape(of: $0) } ?? .zero
    check("as big as FortiClient's icon, \(what)", icon?.size == NSSize(width: 17, height: 17) && abs(box.width - 14) <= 0.5 && abs(box.height - 17) <= 0.5 && abs(box.midX - 8.5) <= 0.5)
}
check("a picture with nothing drawn has no shape", MenuBarIcon.shape(of: NSImage(size: NSSize(width: 4, height: 4), flipped: false) { _ in true }) == nil)
check("never a color of its own: macOS picks black or white", idle?.isTemplate == true && connected?.isTemplate == true)
check("connected is clearly fuller than not connected", drawn(idle) > 0.05 && drawn(connected) > drawn(idle) * 1.5)
check("the state is not shown by the picture alone", idle?.accessibilityDescription != connected?.accessibilityDescription)
SWIFT
    if swiftc -swift-version 5 -o "$T/icon/run" "$T/icon/"*.swift 2>"$T/icon/err"; then
        while IFS='|' read -r r name; do [[ "$r" == ok ]] && ok "$name" || bad "$name"; done < <("$T/icon/run" || echo "bad|the test ended early")
    else
        bad "Menu bar icon compiles" "$(grep error "$T/icon/err" | head -3)"
    fi
else
    echo "  skip  swiftc not installed"
fi
echo "Send Feedback (app/Feedback*.swift), with made-up secrets in every source and a server on this Mac"
if command -v swiftc >/dev/null && command -v python3 >/dev/null; then
    if swiftc -swift-version 5 -parse-as-library -o "$T/feedback" "$DIR/tests/feedback.swift" "$DIR"/app/Feedback*.swift 2>"$T/feedback.err"; then
        mkfifo "$T/port"; python3 "$DIR/tests/feedback-server.py" "$T/requests" > "$T/port" 2>/dev/null & server=$!
        read -r port < "$T/port"
        while IFS='|' read -r r name; do [[ "$r" == ok ]] && ok "$name" || bad "$name"; done < <("$T/feedback" "$port" 2>/dev/null || echo "bad|the test ended early")
        kill "$server" 2>/dev/null; wait "$server" 2>/dev/null
        eq "the request's headers say nothing about this Mac" "$(grep -aE '^[A-Z][A-Za-z-]+: ' "$T/requests" | grep -avE '^(Host|Content-Length|Content-Type|Accept|Accept-Encoding|Connection): ' | sort -u | tr -d '\r' | tr '\n' ',')" "Accept-Language: en,User-Agent: feedback/1,"
    else
        bad "Send Feedback compiles" "$(grep error "$T/feedback.err" | head -3)"
    fi
else
    echo "  skip  swiftc or python3 not installed"
fi
eq "feedback code never touches the Keychain, a picture of the screen or another program" "$(cat "$DIR"/app/Feedback*.swift | sed 's|//.*||' | grep -cE 'Keychain\.|SecItem|CGWindow|CGDisplay|Process\(\)|NSPasteboard')" "0"
eq "the app only asks whether a password is saved, for a report" "$(sed -n '/func feedbackFacts/,/^    }/p;/func feedbackNames/,/^    }/p' "$DIR/app/VPNAutoLogin.swift" | grep -oE 'Keychain\.[a-z]+' | sort -u | tr '\n' ' ')" "Keychain.exists "
eq "Send Feedback stands above Report a Problem" "$(grep -oE 'withTitle: "(Send Feedback|Report a Problem)' "$DIR/app/VPNAutoLogin.swift" | head -1)" 'withTitle: "Send Feedback'
# the password must never reach a command line, a file, the log or a notification
eq "Check Point code starts no program and writes no file" \
    "$(grep -cE 'Process\(\)|osascript|write\(to|FileHandle|NSPasteboard' "$DIR/app/CheckPoint.swift")" "0"
eq "the part that runs Check Point's tool never touches the password" \
    "$(grep -cE 'Keychain\.|SecItem|password: ' "$DIR/app/CheckPointTool.swift")" "0"

eq "both checks for the token dialog accept only Fortinet's programs" "$(grep -c 'com\.fortinet\.' "$DIR/lib/token-dialog.applescript" | sed 's/[1-9].*/yes/')$(sed -n '/func lookForTokenDialog/,/^    }/p' "$DIR/app/VPNAutoLogin.swift" | grep -c 'hasPrefix("com.fortinet.")')" "yes1"
guarded() { sed -n "/func $1/,/^    }/p" "$DIR/app/$2" | grep -c "guard $3"; }
eq "a VPN app turned off in Settings is left alone" "$(guarded 'lookForTokenDialog()' VPNAutoLogin.swift fortiChosen)$(guarded 'checkAutoReconnect()' VPNAutoLogin.swift fortiChosen)$(guarded 'menuNeedsUpdate(' VPNAutoLogin.swift fortiChosen)$(guarded 'tick(userPresent' CheckPoint.swift chosen)" "1111"
eq "the menu item is called Restart Code Filling everywhere" "$(cat "$DIR"/app/*.swift "$DIR"/lib/* "$DIR"/docs/*.md "$DIR/installer/macos/readme.html" | grep -c "Restart Watcher")" "0"
eq "no popup stops the rest of the app (runModal)" "$(grep -hE 'runModal\(' "$DIR"/app/*.swift | grep -vcE '^ *//')" "0"

echo "scripts compile"
for f in "$DIR"/lib/*.applescript; do
    osacompile -o "$T/c.scpt" "$f" 2>/dev/null && ok "$(basename "$f")" || bad "$(basename "$f")"
done
for f in "$DIR/vpn-auto-login.sh" "$DIR"/lib/*.sh "$DIR"/make-*.sh "$DIR"/installer/macos/preinstall "$DIR"/installer/macos/postinstall; do
    bash -n "$f" && ok "$(basename "$f")" || bad "$(basename "$f")"
done

echo
echo "passed: $pass  failed: $fail"
(( fail == 0 ))
