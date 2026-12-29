"""Validate the iPhone package before attaching it to the alpha release."""
import plistlib
import struct
import sys
import zipfile

def require(ok, message):
    if not ok:
        raise SystemExit(message)

prefix = "Payload/GarlicSaveMgr.app/"
with zipfile.ZipFile(sys.argv[1]) as archive:
    require(archive.testzip() is None, "Corrupt IPA")
    names = archive.namelist()
    require(len(names) == len(set(names)), "Duplicate entries")
    require(all(name.startswith(prefix) or name == "Payload/" for name in names), "Unexpected files")
    require(not any("embedded.mobileprovision" in name or "_CodeSignature" in name for name in names),
            "Unexpected signing profile")
    info = plistlib.loads(archive.read(prefix + "Info.plist"))
    require(info["CFBundleDisplayName"] == "SaveMgr Alpha", "Missing alpha label")
    require(info["CFBundleExecutable"] == "GarlicSaveMgr", "Unexpected executable")
    require(info["CFBundleSupportedPlatforms"] == ["iPhoneOS"], "Wrong platform")
    require(info["NSLocalNetworkUsageDescription"], "Missing local network prompt")
    require(info["CFBundleIdentifier"] == "com.garlicsaves.savemgr.ios", "Unexpected bundle identifier")
    require(info["MinimumOSVersion"] == "16.0", "Unexpected minimum iOS version")
    require(info["UIDeviceFamily"] == [1, 2], "Unexpected device family")
    binary = archive.read(prefix + "GarlicSaveMgr")
    magic, cpu, _, kind, count, *_ = struct.unpack_from("<8I", binary)
    require((magic, cpu, kind) == (0xfeedfacf, 0x100000c, 2), "Not an arm64 Mach-O executable")
    offset = 32
    platforms = []
    for _ in range(count):
        command, length = struct.unpack_from("<II", binary, offset)
        require(length >= 8 and offset + length <= len(binary), "Invalid Mach-O command")
        if command == 0x32:
            platforms.append(struct.unpack_from("<I", binary, offset + 8)[0])
        offset += length
    require(platforms == [2], "Expected an iPhone device build")
    require(prefix + "Assets.car" in names, "Missing assets")
    require(archive.read(prefix + "AppIcon60x60@2x.png").startswith(b"\x89PNG\r\n\x1a\n"), "Missing icon")
print("Verified unsigned iPhone arm64 alpha package.")
