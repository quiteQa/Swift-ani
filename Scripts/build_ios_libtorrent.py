#!/usr/bin/env python3
"""Build the iOS device XCFramework consumed by AniMedia.

Requires CMake, Ninja, Boost headers, an iPhoneOS SDK, Clang/LLVM tools,
and the iOS-arm64 Libssl/Libcrypto framework directories from MPVKit 1.1.1.
On macOS, use the toolchain bin directory reported by xcrun --find clang.
On xtool, use the Swift toolchain bin directory and the installed iPhoneOS SDK.
"""

import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shlex
import shutil
import subprocess
import tarfile
import tempfile
from urllib.request import urlretrieve


VERSION = "2.1.2"
RELEASE = f"libtorrent-rasterbar-{VERSION}"
URL = f"https://github.com/arvidn/libtorrent/releases/download/v{VERSION}/{RELEASE}.tar.gz"
SHA256 = "3362546d9cd71b9e49ee6cac7d3f1f914ce9cdb217c86b63d5b22cbed0334dbc"
TARGET = "arm64-apple-ios17.0"
ROOT = Path(__file__).resolve().parents[1]
MEDIA = ROOT / "Packages" / "AniMedia"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("sdk", "toolchain-bin", "boost-include", "ssl-framework", "crypto-framework"):
        parser.add_argument(f"--{name}", required=True, type=Path)
    parser.add_argument("--cmake", default="cmake")
    parser.add_argument("--ninja", default=shutil.which("ninja"), required=not shutil.which("ninja"))
    parser.add_argument("--work-dir", type=Path, default=ROOT / ".build" / "ios-libtorrent")
    parser.add_argument("--source-archive", type=Path)
    parser.add_argument("--jobs", type=int, default=4)
    args = parser.parse_args()
    work = args.work_dir.resolve()
    work.mkdir(parents=True, exist_ok=True)
    archive = args.source_archive or work / "source.tar.gz"
    if not archive.exists():
        if args.source_archive:
            parser.error(f"Archive is missing: {archive}")
        urlretrieve(URL, archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != SHA256:
        parser.error(f"Invalid libtorrent release checksum: {archive}")
    source = work / RELEASE
    if not source.exists():
        with tarfile.open(archive) as release:
            release.extractall(work, filter="data")
    tools = args.toolchain_bin.resolve()
    sdk = args.sdk.resolve()
    build = work / "build"
    openssl = args.crypto_framework.resolve()
    ssl = args.ssl_framework.resolve()
    ar = tools / "llvm-ar"
    ranlib = tools / "llvm-ranlib"
    # Xcode supplies cctools ar and ranlib where the LLVM tools are unavailable.
    if not ar.is_file():
        ar, ranlib = tools / "ar", tools / "ranlib"
    definitions = {
        "CMAKE_SYSTEM_NAME": "iOS",
        "CMAKE_OSX_SYSROOT": sdk,
        "CMAKE_OSX_ARCHITECTURES": "arm64",
        "CMAKE_OSX_DEPLOYMENT_TARGET": "17.0",
        "CMAKE_C_COMPILER": tools / "clang",
        "CMAKE_CXX_COMPILER": tools / "clang++",
        "CMAKE_C_COMPILER_TARGET": TARGET,
        "CMAKE_CXX_COMPILER_TARGET": TARGET,
        "CMAKE_AR": ar,
        "CMAKE_RANLIB": ranlib,
        "CMAKE_TRY_COMPILE_TARGET_TYPE": "STATIC_LIBRARY",
        "CMAKE_MAKE_PROGRAM": args.ninja,
        "CMAKE_CXX_FLAGS": "-DTORRENT_HAVE_MMAP=0",
        "CMAKE_EXPORT_COMPILE_COMMANDS": "ON",
        "CMAKE_BUILD_TYPE": "Release",
        "Boost_NO_BOOST_CMAKE": "ON",
        "Boost_INCLUDE_DIR": args.boost_include.resolve(),
        "OPENSSL_INCLUDE_DIR": openssl / "Headers",
        "OPENSSL_CRYPTO_LIBRARY": openssl / "Libcrypto",
        "OPENSSL_SSL_LIBRARY": ssl / "Libssl",
        "BUILD_SHARED_LIBS": "OFF",
        "build_tests": "OFF",
        "webtorrent": "OFF",
        "deprecated-functions": "OFF",
    }
    subprocess.run([args.cmake, "-S", source, "-B", build, "-G", "Ninja",
                    *(f"-D{key}={value}" for key, value in definitions.items())], check=True)
    subprocess.run([args.cmake, "--build", build, "--target", "torrent-rasterbar",
                    "--parallel", str(args.jobs)], check=True)

    commands = json.loads((build / "compile_commands.json").read_text())
    # Compile the bridge with the same libtorrent ABI and feature definitions as the archive.
    command = next(item["command"] for item in commands if item["file"].endswith("/src/session.cpp"))
    flags = []
    arguments = iter(shlex.split(command))
    for argument in arguments:
        if argument in ("-I", "-isystem"):
            flags.extend((argument, next(arguments)))
        elif argument.startswith(("-D", "-I", "-std=")):
            flags.append(argument)
    bridge = MEDIA / "NativeBridge"
    artifacts = MEDIA / "NativeArtifacts"
    artifacts.mkdir(parents=True, exist_ok=True)
    destination = artifacts / "AniTorrentNative.xcframework"
    with tempfile.TemporaryDirectory(dir=artifacts) as directory:
        staging = Path(directory) / destination.name
        slice_dir = staging / "ios-arm64"
        headers = slice_dir / "Headers"
        headers.mkdir(parents=True)
        object_file = Path(directory) / "AniTorrentNative.o"
        subprocess.run([tools / "clang++", f"--target={TARGET}", "-isysroot", sdk,
                        "-std=c++17", "-O2", *flags, "-c", bridge / "AniTorrentNative.cpp",
                        "-o", object_file], cwd=build, check=True)
        library = slice_dir / "libAniTorrentNative.a"
        shutil.copy2(build / "libtorrent-rasterbar.a", library)
        subprocess.run([ar, "rcs", library, object_file], check=True)
        shutil.copy2(bridge / "AniTorrentNative.h", headers)
        (headers / "module.modulemap").write_text(
            'module AniTorrentNative { header "AniTorrentNative.h" export * }\n'
        )
        with (staging / "Info.plist").open("wb") as plist:
            plistlib.dump({
                "CFBundlePackageType": "XFWK",
                "XCFrameworkFormatVersion": "1.0",
                "AvailableLibraries": [{
                    "LibraryIdentifier": "ios-arm64",
                    "LibraryPath": library.name,
                    "HeadersPath": headers.name,
                    "SupportedArchitectures": ["arm64"],
                    "SupportedPlatform": "ios",
                }],
            }, plist)
        if destination.exists():
            shutil.rmtree(destination)
        staging.rename(destination)
    print(destination)


if __name__ == "__main__":
    main()
