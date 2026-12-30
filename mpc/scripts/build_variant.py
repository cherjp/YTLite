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


def resolve_ytplus_binary(use_cracked):
    if not use_cracked:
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
        for keep in ("YTLite.dylib", "YTLiteMobileRPC.dylib", "VolumeBoostYT.dylib"):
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
