"""Build the self-contained Windows zip from Mac or Windows developer tools."""

import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import urllib.request
from zipfile import ZIP_DEFLATED, ZipFile


ROOT = Path(__file__).resolve().parent.parent
TOOLS = ROOT / ".tools"
REF = "9710bb1c6d48e364edd792e7ec22816250a8d5ab"
SOURCE_SHA256 = "80203c45d4326b7fa17903fa6838abb510529ccffc361633526efd5ead5dda59"
BACKEND = TOOLS / "windows-backend"
DIST = ROOT / "dist"
PACKAGE = "AI-Usage-Windows-x64.zip"


def executable(local, command):
    return str(local) if local.is_file() else (shutil.which(command) or command)


def backend_source():
    source = BACKEND / REF
    if source.is_dir():
        return source
    BACKEND.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=BACKEND) as scratch:
        archive = Path(scratch) / "source.tar.gz"
        with urllib.request.urlopen(f"https://codeload.github.com/nesszer/Win-CodexBar/tar.gz/{REF}", timeout=60) as response:
            with archive.open("wb") as output:
                shutil.copyfileobj(response, output)
        with archive.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != SOURCE_SHA256:
                raise SystemExit("Windows usage helper source checksum mismatch.")
        with tarfile.open(archive) as tar:
            tar.extractall(scratch, filter="data")
        (Path(scratch) / f"Win-CodexBar-{REF}").rename(source)
    return source


def expose_quota_provenance(source):
    # Preserve the flags needed to distinguish real zero from an unmeasured window.
    core = source / "rust/src/core"
    changes = {
        "rate_window.rs": [
            ("#[serde(default, skip_serializing)]\n    pub is_placeholder:",
             "#[serde(default)]\n    pub is_placeholder:"),
            ('#[serde(default = "rate_window_usage_known_default", skip_serializing)]',
             '#[serde(default = "rate_window_usage_known_default")]'),
        ],
        "usage_snapshot.rs": [
            ('#[serde(default = "named_rate_window_usage_known_default", skip_serializing)]',
             '#[serde(default = "named_rate_window_usage_known_default")]'),
        ],
    }
    for name, edits in changes.items():
        path = core / name
        original = contents = path.read_text(encoding="utf-8")
        for old, new in edits:
            if contents.count(old) == 1:
                contents = contents.replace(old, new)
            elif contents.count(new) != 1:
                raise SystemExit(f"Usage helper rate-window schema changed in {name}.")
        if contents != original:
            path.write_text(contents, encoding="utf-8")


def build_backend(args, env):
    source = backend_source()
    expose_quota_provenance(source)
    local_cargo = TOOLS / "windows-cargo"
    if args.cargo == str(local_cargo / "bin/cargo"):
        env["CARGO_HOME"] = str(local_cargo)
        env["RUSTUP_HOME"] = str(TOOLS / "windows-rustup")
    env["CARGO_TARGET_DIR"] = str(BACKEND / "target")
    if os.name == "nt":
        target = "x86_64-pc-windows-msvc"
        env["CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_RUSTFLAGS"] = "-C target-feature=+crt-static"
    else:
        target = "x86_64-pc-windows-gnullvm"
        mingw = Path(args.mingw).resolve() / "bin"
        compiler = mingw / "x86_64-w64-mingw32-clang"
        if not compiler.is_file():
            raise SystemExit("Pass the llvm-mingw UCRT directory with --mingw.")
        env["PATH"] = str(mingw) + os.pathsep + env.get("PATH", "")
        env["CARGO_TARGET_X86_64_PC_WINDOWS_GNULLVM_LINKER"] = str(compiler)
        env["CC_x86_64_pc_windows_gnullvm"] = str(compiler)
        env["AR_x86_64_pc_windows_gnullvm"] = str(mingw / "llvm-ar")
    env["CARGO_PROFILE_RELEASE_LTO"] = "false"
    env["CARGO_PROFILE_RELEASE_CODEGEN_UNITS"] = "8"
    subprocess.run([args.cargo, "build", "--locked", "--release", "--target", target, "-p", "codexbar", "--bin", "codexbar"],
                   cwd=source, env=env, check=True)
    helper = BACKEND / "target" / target / "release/codexbar.exe"
    return source, helper, target


def include_notices(folder, source, target, args, env):
    notices = folder / "Licenses"
    notices.mkdir()
    for name in ("LICENSE", "NOTICE"):
        shutil.copyfile(source / name, notices / f"Win-CodexBar-{name}.txt")
    dependencies = subprocess.check_output(
        [args.cargo, "tree", "--locked", "-p", "codexbar", "--target", target, "--edges", "normal,build",
         "--prefix", "none", "--format", "{p} | {l}"],
        cwd=source, env=env, text=True)
    (notices / "Rust-dependencies.txt").write_text(dependencies, encoding="utf-8")
    registry = Path(env.get("CARGO_HOME", Path.home() / ".cargo")) / "registry/src"
    for dependency in sorted(set(dependencies.splitlines())):
        match = re.match(r"^([\w-]+) v([\w.+-]+) ", dependency)
        if not match:
            continue
        crate = "-".join(match.groups())
        for candidate in registry.glob(f"*/{crate}/*"):
            if candidate.is_file() and candidate.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE")):
                shutil.copyfile(candidate, notices / f"{crate}-{candidate.name}.txt")

    nuget = Path(env.get("NUGET_PACKAGES", Path.home() / ".nuget/packages"))
    for pattern in ("microsoft.netcore.app.runtime.win-x64", "microsoft.windowsdesktop.app.runtime.win-x64"):
        versions = sorted((nuget / pattern).glob("10.0.*"), key=lambda p: tuple(int(v) for v in p.name.split(".")))
        if not versions:
            continue
        for candidate in versions[-1].iterdir():
            if candidate.is_file() and candidate.name.upper().startswith(("LICENSE", "THIRD-PARTY-NOTICES")):
                shutil.copyfile(candidate, notices / f"{pattern}-{candidate.name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dotnet", default=executable(TOOLS / "dotnet/dotnet", "dotnet"))
    parser.add_argument("--cargo", default=executable(TOOLS / "windows-cargo/bin/cargo", "cargo"))
    parser.add_argument("--mingw", default=TOOLS / "llvm-mingw-20261202")
    args = parser.parse_args()
    env = os.environ.copy()
    env["DOTNET_CLI_TELEMETRY_OPTOUT"] = "1"
    source, helper, target = build_backend(args, env)
    DIST.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=DIST) as scratch:
        folder = Path(scratch) / "AI Usage"
        subprocess.run([args.dotnet, "publish", str(ROOT / "Windows/App"), "-c", "Release", "-r", "win-x64",
                        "--self-contained", "true", "-p:PublishSingleFile=true",
                        "-p:IncludeNativeLibrariesForSelfExtract=true", "-p:DebugType=None", "--output", str(folder)],
                       cwd=ROOT, env=env, check=True)
        if not (folder / "AI Usage.exe").is_file():
            raise SystemExit("The Windows application was not published.")
        (folder / "CodexBar").mkdir()
        shutil.copyfile(helper, folder / "CodexBar/codexbar-cli.exe")
        shutil.copyfile(ROOT / "Windows/Start Here.txt", folder / "Start Here.txt")
        include_notices(folder, source, target, args, env)
        image = Path(scratch) / PACKAGE
        with ZipFile(image, "w", ZIP_DEFLATED, compresslevel=6) as archive:
            for file in sorted(folder.rglob("*")):
                if file.is_file():
                    archive.write(file, file.relative_to(scratch))
        with ZipFile(image) as archive:
            if archive.testzip() is not None:
                raise SystemExit("Generated Windows ZIP failed its integrity check.")
        image.replace(DIST / PACKAGE)
    with (DIST / PACKAGE).open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    (DIST / f"{PACKAGE}.sha256").write_text(f"{digest}  {PACKAGE}\n", encoding="utf-8")
    print(f"Built dist/{PACKAGE}")


if __name__ == "__main__":
    main()
