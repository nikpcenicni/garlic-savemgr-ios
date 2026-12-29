#!/bin/bash
# Launches a debug build in the iPhone simulator and checks that it loads a library
# from a mock console over the local network. Requires macOS with Xcode 16 or newer.
set -euo pipefail
cd "$(dirname "$0")"
xcodebuild -quiet -project GarlicSaveMgr.xcodeproj -scheme GarlicSaveMgr -configuration Debug \
    -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build/simulator CODE_SIGNING_ALLOWED=NO build

address=$(ipconfig getifaddr en0 || ipconfig getifaddr en1)
log=build/requests.log
: > "$log"
python3 - "$address" > "$log" 2>/dev/null <<'PY' &
import http.server, sys
replies = {
    "/api/users": b'{"users":[{"id":"p1","name":"Player"}]}',
    "/api/saves": b'{"saves":[{"uid":"p1","type":"ps5","title_id":"PPSA00001","title_name":"Mock game",'
                  b'"save_name":"slot1","usb":false,"backup":false}]}',
}
class Console(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = replies.get(self.path, b'{"error":"Not mocked"}')
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        print(self.path, flush=True)
http.server.HTTPServer((sys.argv[1], 8082), Console).serve_forever()
PY
server=$!
device=
booted=
cleanup() {
    kill "$server" 2>/dev/null || true
    if [ -n "$booted" ]; then xcrun simctl shutdown "$device" || true; fi
}
trap cleanup EXIT

read -r device state < <(xcrun simctl list devices available -j | python3 -c '
import json, sys
groups = json.load(sys.stdin)["devices"]
phones = [d for name, group in groups.items() if "iOS" in name for d in group if d["name"].startswith("iPhone")]
phone = next((d for d in phones if d["state"] == "Booted"), phones[-1])
print(phone["udid"], phone["state"])')
if [ "$state" != Booted ]; then booted=1; fi
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" build/simulator/Build/Products/Debug-iphonesimulator/GarlicSaveMgr.app
pid=$(xcrun simctl launch "$device" com.garlicsaves.savemgr.ios -connect "$address" | awk '{print $2}')
for _ in $(seq 30); do
    if grep -q /api/saves "$log"; then break; fi
    sleep 1
done
sleep 3
xcrun simctl io "$device" screenshot build/launch.png
kill -0 "$pid"
grep -q /api/saves "$log" || { echo "The app never requested the library."; cat "$log"; exit 1; }
echo "The app launched and loaded the library from $address."
