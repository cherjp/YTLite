"""Repack and verify the official-YTPlus test IPA (phase 1 minimal or phase 2 full).

Environment:
  DISPLAY_NAME, BUNDLE_ID
  INCLUDE_ALL_TWEAKS: "true" restores every donor tweak except Gonerino/YTUHD,
                      keeping the official YTPlus binary.
                      "false" keeps only YTPlus + VolumeBoostYT + MobileRPC.
"""

import os
import subprocess
import sys
import zipfile

WORKSPACE = os.environ.get("GITHUB_WORKSPACE", os.getcwd())
OUT_NAME = "YouTubePlus_MaxTube_MobileRPC_safe.ipa"


def run_repack():
    include_all = os.environ.get("INCLUDE_ALL_TWEAKS", "false").lower() == "true"
    cmd = [
        sys.executable,
        os.path.join(WORKSPACE, "mpc/scripts/repack_with_loader.py"),
        "--base", "base_clean.ipa",
        "--donor", "donor.ipa",
        "--loader", "MPTweakLoader.dylib",
        "--replace-dylib", f"YTLite.dylib={WORKSPACE}/YTLite_official.dylib",
        "--replace-dylib", f"YTLiteMobileRPC.dylib={WORKSPACE}/YTLiteMobileRPC_new.dylib",
        "--replace-dylib", f"VolumeBoostYT.dylib={WORKSPACE}/VolumeBoostYT_new.dylib",
        "--replace-bundle", f"YTLite.bundle={WORKSPACE}/YTLite_bundle",
        "--output", OUT_NAME,
        "--display-name", os.environ.get("DISPLAY_NAME", "YouTube"),
        "--bundle-id", os.environ.get("BUNDLE_ID", "com.google.ios.youtube"),
    ]
    if include_all:
        cmd += ["--remove-dylib", "Gonerino.dylib", "--remove-dylib", "YTUHD.dylib"]
    else:
        for keep in ("YTLite.dylib", "YTLiteMobileRPC.dylib", "VolumeBoostYT.dylib"):
            cmd += ["--keep-only-dylib", keep]

    subprocess.run(cmd, check=True)
    subprocess.run([sys.executable, "mpc/scripts/check_ipa_header.py", OUT_NAME], check=True)
    subprocess.run(["unzip", "-tq", OUT_NAME], check=True, stdout=subprocess.DEVNULL)
    verify_bundle(include_all)


def verify_bundle(include_all):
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
            for banned in ("Gonerino.dylib", "YTUHD.dylib"):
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
            print("Minimal official-YTPlus build dylibs:", root_dylibs)

        # Confirm the bundled YTLite binary is byte-identical to the official deb's binary.
        with open(os.path.join(WORKSPACE, "YTLite_official.dylib"), "rb") as f:
            assert z.read(fw_prefix + "YTLite.dylib") == f.read(), "YTLite.dylib mismatch"

        import plistlib
        info = plistlib.loads(z.read("Payload/YouTube.app/Info.plist"))
        schemes = [s for t in info.get("CFBundleURLTypes", []) for s in t.get("CFBundleURLSchemes", [])]
        assert "discord-1586924003447144540" in schemes, schemes
        assert "discord" in info.get("LSApplicationQueriesSchemes", [])
        print("Verified official YTPlus dylib, bundle contents and Discord URL schemes.")


if __name__ == "__main__":
    if "--verify-only" in sys.argv:
        verify_bundle(os.environ.get("INCLUDE_ALL_TWEAKS", "false").lower() == "true")
    else:
        run_repack()
