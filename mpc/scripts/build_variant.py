"""Repack minimal no-YTPlus IPA: YTAdBlockLite + VolumeBoostYT + Mobile Discord RPC only."""

import os
import subprocess
import sys
import zipfile

WORKSPACE = os.environ.get("GITHUB_WORKSPACE", os.getcwd())
OUT_NAME = "YouTubePlus_MaxTube_MobileRPC_safe.ipa"


def run_repack():
    cmd = [
        sys.executable,
        os.path.join(WORKSPACE, "mpc/scripts/repack_with_loader.py"),
        "--base", "base_clean.ipa",
        "--donor", "donor.ipa",
        "--loader", "MPTweakLoader.dylib",
        "--replace-dylib", f"YTLiteMobileRPC.dylib={WORKSPACE}/YTLiteMobileRPC_new.dylib",
        "--replace-dylib", f"VolumeBoostYT.dylib={WORKSPACE}/VolumeBoostYT_new.dylib",
        "--replace-dylib", f"YTAdBlockLite.dylib={WORKSPACE}/YTAdBlockLite.dylib",
        "--output", OUT_NAME,
        "--display-name", os.environ.get("DISPLAY_NAME", "YouTube"),
        "--bundle-id", os.environ.get("BUNDLE_ID", "com.google.ios.youtube"),
    ]
    for keep in ("YTLiteMobileRPC.dylib", "VolumeBoostYT.dylib", "YTAdBlockLite.dylib"):
        cmd += ["--keep-only-dylib", keep]

    subprocess.run(cmd, check=True)
    subprocess.run([sys.executable, "mpc/scripts/check_ipa_header.py", OUT_NAME], check=True)
    subprocess.run(["unzip", "-tq", OUT_NAME], check=True, stdout=subprocess.DEVNULL)

    with zipfile.ZipFile(OUT_NAME) as z:
        names = set(z.namelist())
        for need in [
            "Payload/YouTube.app/Frameworks/MPTweakLoader.dylib",
            "Payload/YouTube.app/Frameworks/YTLiteMobileRPC.dylib",
            "Payload/YouTube.app/Frameworks/VolumeBoostYT.dylib",
            "Payload/YouTube.app/Frameworks/YTAdBlockLite.dylib",
            "Payload/YouTube.app/Frameworks/discord_partner_sdk.framework/discord_partner_sdk",
        ]:
            assert need in names, f"missing {need}"

        fw_prefix = "Payload/YouTube.app/Frameworks/"
        root_dylibs = sorted(
            n for n in names
            if n.startswith(fw_prefix) and n.endswith(".dylib")
            and "/" not in n[len(fw_prefix):]
        )
        allowed = sorted([
            fw_prefix + "MPTweakLoader.dylib",
            fw_prefix + "VolumeBoostYT.dylib",
            fw_prefix + "YTLiteMobileRPC.dylib",
            fw_prefix + "YTAdBlockLite.dylib",
            fw_prefix + "libswiftCompatibilitySpan.dylib",
        ])
        assert root_dylibs == allowed, f"unexpected Frameworks dylibs: {root_dylibs}"
        assert fw_prefix + "YTLite.dylib" not in names, "YTLite (YTPlus) must NOT be present"
        print("Verified 3-feature minimal dylibs (no YTPlus):", root_dylibs)


if __name__ == "__main__":
    run_repack()
