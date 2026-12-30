"""Repack and verify the YTPlus test IPA (phase 1 minimal or phase 2 full).

Environment:
  DISPLAY_NAME, BUNDLE_ID
  INCLUDE_ALL_TWEAKS: "true" restores every donor tweak except Gonerino/YTUHD.
                      "false" keeps only YTPlus + VolumeBoostYT + MobileRPC.
  USE_CRACKED_YTPLUS: "true" uses the cracked YTPlus binary asset and the donor's
                      existing YTLite.bundle. "false" uses official YTPlus 6.0.3
                      dylib and bundle.
"""

import hashlib
import os
import subprocess
import sys
import urllib.request
import zipfile

WORKSPACE = os.environ.get("GITHUB_WORKSPACE", os.getcwd())
OUT_NAME = "YouTubePlus_MaxTube_MobileRPC_safe.ipa"
CRACKED_ASSET_URL = "https://github.com/cherjp/YTLite/releases/download/cracked-ytplus-asset/YTLite_Cracked.dylib"
CRACKED_EXPECTED_SIZE = 39239632


def patch_official_license_check(src_path, dst_path):
    """Patch official YTPlus 6.0.3 access-state flag reads to report licensed.

    1. Ret out the 5-second warning block (0xd1fd8) so no nag alert is shown.
    2. Replace all 7 readers of the shared access flag byte (global at 0x23a94b0,
       loaded via `ldrb wN, [x8, #0x4b0]`) with `mov wN, #1`.
    3. Replace the reader of its companion error flag (0x23a94b1) with `mov wN, #0`.
    Only these exact 4-byte instruction slots change (32 bytes total).
    """
    import struct

    orig = open(src_path, "rb").read()
    data = bytearray(orig)
    slots = []  # (offset, new_4_bytes, kind)

    # 1. Warning block prologue -> ret
    warn_off = 0xD1FD8
    assert data[warn_off:warn_off + 4] == bytes.fromhex("ff4302d1")
    slots.append((warn_off, bytes.fromhex("c0035fd6"), "ret"))

    # 2 & 3. Find ldrb loads of [xR, #0x4b0] / [xR, #0x4b1] preceded by adrp xR, #0x23a9000
    text_words = struct.unpack("<%dI" % (0x17C0000 // 4), orig[:0x17C0000])
    for idx in range(len(text_words) - 6):
        w = text_words[idx]
        if (w & 0x9F000000) != 0x90000000:
            continue
        imm = ((w >> 5) & 0x7FFFF) * 4 + ((w >> 29) & 3)
        if imm & (1 << 20):
            imm -= (1 << 21)
        pg = (idx * 4 & ~0xFFF) + (imm << 12)
        if pg != 0x23A9000:
            continue
        rd = w & 31
        for k in range(1, 6):
            w2 = text_words[idx + k]
            if (w2 & 0xFFC00000) == 0x39400000 and ((w2 >> 5) & 31) == rd:
                off_imm = (w2 >> 10) & 0xFFF
                pos = (idx + k) * 4
                reg = w2 & 31
                if off_imm == 0x4B0:
                    slots.append((pos, struct.pack("<I", 0x52800020 | reg), "on"))
                elif off_imm == 0x4B1:
                    slots.append((pos, struct.pack("<I", 0x52800000 | reg), "off"))
                break

    count_4b0 = sum(1 for _, _, kind in slots if kind == "on")
    count_4b1 = sum(1 for _, _, kind in slots if kind == "off")
    assert count_4b0 == 7 and count_4b1 == 1, f"unexpected patch site counts: {count_4b0}, {count_4b1}"

    allowed = set()
    for pos, new_bytes, _ in slots:
        data[pos:pos + 4] = new_bytes
        allowed.update(range(pos, pos + 4))

    diffs = {i for i in range(len(orig)) if orig[i] != data[i]}
    assert diffs.issubset(allowed), "patch modified bytes outside expected instruction slots"
    with open(dst_path, "wb") as f:
        f.write(data)
    print(f"Applied access-flag patch to {dst_path}: {len(diffs)} bytes changed across {len(slots)} instruction slots")
    return dst_path


def resolve_ytplus_binary(use_cracked):
    if not use_cracked:
        # Keep the smooth official binary untouched; activation is done at runtime
        # by the separate YTAccessPatch.dylib.
        return os.path.join(WORKSPACE, "YTLite_official.dylib"), True

    dest = os.path.join(WORKSPACE, "YTLite_cracked.dylib")
    req = urllib.request.Request(CRACKED_ASSET_URL, headers={"User-Agent": "curl/8"})
    with urllib.request.urlopen(req, timeout=300) as resp, open(dest, "wb") as out:
        out.write(resp.read())
    size = os.path.getsize(dest)
    assert size == CRACKED_EXPECTED_SIZE, f"cracked YTLite size mismatch: {size}"
    md5 = hashlib.md5(open(dest, "rb").read()).hexdigest().upper()
    print(f"Downloaded cracked YTLite.dylib: {size} bytes, md5={md5}")
    assert md5.startswith("5CDFDD8B"), f"unexpected cracked binary md5: {md5}"
    return dest, False


def run_repack():
    include_all = os.environ.get("INCLUDE_ALL_TWEAKS", "false").lower() == "true"
    use_cracked = os.environ.get("USE_CRACKED_YTPLUS", "true").lower() == "true"
    yt_dlib, use_official_bundle = resolve_ytplus_binary(use_cracked)

    cmd = [
        sys.executable,
        os.path.join(WORKSPACE, "mpc/scripts/repack_with_loader.py"),
        "--base", "base_clean.ipa",
        "--donor", "donor.ipa",
        "--loader", "MPTweakLoader.dylib",
        "--replace-dylib", f"YTLite.dylib={yt_dlib}",
        "--replace-dylib", f"YTLiteMobileRPC.dylib={WORKSPACE}/YTLiteMobileRPC_new.dylib",
        "--replace-dylib", f"VolumeBoostYT.dylib={WORKSPACE}/VolumeBoostYT_new.dylib",
        "--replace-dylib", f"YTAccessPatch.dylib={WORKSPACE}/YTAccessPatch.dylib",
        "--output", OUT_NAME,
        "--display-name", os.environ.get("DISPLAY_NAME", "YouTube"),
        "--bundle-id", os.environ.get("BUNDLE_ID", "com.google.ios.youtube"),
    ]
    if use_official_bundle:
        cmd += ["--replace-bundle", f"YTLite.bundle={WORKSPACE}/YTLite_bundle"]
    if include_all:
        excludes = ["Gonerino.dylib", "YTUHD.dylib"]
        for extra in os.environ.get("EXTRA_EXCLUDE_DYLIBS", "").split(","):
            extra = extra.strip()
            if extra and extra not in excludes:
                excludes.append(extra if extra.endswith(".dylib") else extra + ".dylib")
        for ex in excludes:
            cmd += ["--remove-dylib", ex]
    else:
        for keep in ("YTLite.dylib", "YTLiteMobileRPC.dylib", "VolumeBoostYT.dylib", "YTAccessPatch.dylib"):
            cmd += ["--keep-only-dylib", keep]

    subprocess.run(cmd, check=True)
    subprocess.run([sys.executable, "mpc/scripts/check_ipa_header.py", OUT_NAME], check=True)
    subprocess.run(["unzip", "-tq", OUT_NAME], check=True, stdout=subprocess.DEVNULL)
    verify_bundle(include_all, yt_dlib)


def verify_bundle(include_all, yt_dlib):
    with zipfile.ZipFile(OUT_NAME) as z:
        names = set(z.namelist())
        for need in [
            "Payload/YouTube.app/Frameworks/MPTweakLoader.dylib",
            "Payload/YouTube.app/Frameworks/YTLite.dylib",
            "Payload/YouTube.app/Frameworks/YTLiteMobileRPC.dylib",
            "Payload/YouTube.app/Frameworks/VolumeBoostYT.dylib",
            "Payload/YouTube.app/Frameworks/YTAccessPatch.dylib",
            "Payload/YouTube.app/Frameworks/discord_partner_sdk.framework/discord_partner_sdk",
            "Payload/YouTube.app/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
        ]:
            assert need in names, f"missing {need}"

        fw_prefix = "Payload/YouTube.app/Frameworks/"
        root_dylibs = sorted(
            n for n in names
            if n.startswith(fw_prefix) and n.endswith(".dylib")
            and "/" not in n[len(fw_prefix):]
        )
        if include_all:
            banned_list = ["Gonerino.dylib", "YTUHD.dylib"]
            for extra in os.environ.get("EXTRA_EXCLUDE_DYLIBS", "").split(","):
                extra = extra.strip()
                if extra:
                    nm = extra if extra.endswith(".dylib") else extra + ".dylib"
                    if nm not in banned_list:
                        banned_list.append(nm)
            for banned in banned_list:
                assert fw_prefix + banned not in root_dylibs, f"{banned} should be excluded"
            print(f"Full-tweak build (minus Gonerino/YTUHD): {len(root_dylibs)} root dylibs:", root_dylibs)
        else:
            allowed = sorted([
                fw_prefix + "MPTweakLoader.dylib",
                fw_prefix + "VolumeBoostYT.dylib",
                fw_prefix + "YTLite.dylib",
                fw_prefix + "YTLiteMobileRPC.dylib",
                fw_prefix + "YTAccessPatch.dylib",
                fw_prefix + "libswiftCompatibilitySpan.dylib",
            ])
            assert root_dylibs == allowed, f"unexpected Frameworks dylibs: {root_dylibs}"
            print("Minimal YTPlus build dylibs:", root_dylibs)

        with open(yt_dlib, "rb") as f:
            assert z.read(fw_prefix + "YTLite.dylib") == f.read(), "YTLite.dylib mismatch"

        import plistlib
        info = plistlib.loads(z.read("Payload/YouTube.app/Info.plist"))
        schemes = [s for t in info.get("CFBundleURLTypes", []) for s in t.get("CFBundleURLSchemes", [])]
        assert "discord-1586924003447144540" in schemes, schemes
        assert "discord" in info.get("LSApplicationQueriesSchemes", [])
        print("Verified selected YTPlus dylib, bundle contents and Discord URL schemes.")


if __name__ == "__main__":
    if "--verify-only" in sys.argv:
        use_cracked = os.environ.get("USE_CRACKED_YTPLUS", "true").lower() == "true"
        yt_path = os.path.join(WORKSPACE, "YTLite_cracked.dylib" if use_cracked else "YTLite_official.dylib")
        verify_bundle(os.environ.get("INCLUDE_ALL_TWEAKS", "false").lower() == "true", yt_path)
    else:
        run_repack()
