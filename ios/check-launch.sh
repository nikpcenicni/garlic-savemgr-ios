#!/bin/bash
# Launches a debug build in the iPhone simulator and checks that it loads a library and
# opens a save from a mock console over the local network. Requires macOS with Xcode 16 or newer.
set -euo pipefail
cd "$(dirname "$0")"
xcodebuild -quiet -project GarlicSaveMgr.xcodeproj -scheme GarlicSaveMgr -configuration Debug \
    -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build/simulator CODE_SIGNING_ALLOWED=NO build

address=$(ipconfig getifaddr en0 || ipconfig getifaddr en1)
log=build/requests.log
: > "$log"
python3 - "$address" >> "$log" 2>/dev/null <<'PY' &
import http.server, json, struct, sys, zlib

def sfo(**texts):
    keys = values = index = b""
    for key, text in texts.items():
        value = text.encode() + b"\0"
        index += struct.pack("<HHIII", len(keys), 0x0204, len(value), len(value), len(values))
        keys += key.encode() + b"\0"
        values += value
    start = 20 + len(index)
    return struct.pack("<4sIIII", b"\0PSF", 0x101, start, start + len(keys), len(texts)) + index + keys + values

def png(width, height):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\0" + b"".join(bytes((x * 255 // width, y * 255 // height, 160)) for x in range(width))
                    for y in range(height))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))

def save(title_id, title, name, **extra):
    return {"uid": "p1", "type": "ps5", "title_id": title_id, "title_name": title, "save_name": name, **extra}

param, icon = sfo(MAINTITLE="Mock game", SUBTITLE="Slot 1", DETAIL="Chapter 4 - 12 hours"), png(320, 180)
files = [("sce_sys/param.sfo", len(param)), ("sce_sys/icon0.png", len(icon)), ("progress.dat", 4096)]
replies = {
    "/api/users": b'{"users":[{"id":"p1","name":"Player"}]}',
    "/api/saves": json.dumps({"saves": [
        save("PPSA00001", "Mock game", "slot1"), save("PPSA00001", "Mock game", "slot2"),
        save("PPSA00001", "Mock game", "slot1", usb=True), save("PPSA00002", "Another game", "autosave"),
    ]}).encode(),
    "/api/status": b'{"mounted":false}',
    "/api/mount?idx=0": json.dumps({"title_id": "PPSA00001", "save_name": "slot1", "files": [
        {"name": name, "dir": False, "size": size} for name, size in files]}).encode(),
    "/api/download_file?name=sce_sys%2Fparam.sfo": param,
    "/api/icon": icon,
}
types = {param: "application/octet-stream", icon: "image/png"}
class Console(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = replies.get(self.path, b'{"error":"Not mocked"}')
        self.send_response(200)
        self.send_header("Content-Type", types.get(body, "application/json"))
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

# launch <request to wait for> <screenshot> [app arguments]
launch() {
    local request=$1 screenshot=$2 pid
    shift 2
    : > "$log"
    pid=$(xcrun simctl launch --terminate-running-process "$device" com.garlicsaves.savemgr.ios \
        -connect "$address" "$@" | awk '{print $2}')
    for _ in $(seq 30); do
        if grep -q "$request" "$log"; then break; fi
        sleep 1
    done
    sleep 3
    xcrun simctl io "$device" screenshot "build/$screenshot"
    kill -0 "$pid"
    grep -q "$request" "$log" || { echo "The app never requested $request."; cat "$log"; exit 1; }
}
launch /api/saves launch.png
launch /api/icon details.png -browse YES
echo "The app launched, loaded the library and opened a save from $address."
