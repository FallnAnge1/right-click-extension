"""Install a verified local build, retaining the previous bundle until registration succeeds."""
from pathlib import Path
import ctypes
import os
import plistlib
import subprocess
import tempfile
import time

base = Path(__file__).resolve().parent
built = base / "build/右键拓展.app"
installed = Path("/Applications/右键拓展.app")
plugin = Path("Contents/PlugIns/DesktopMenu.appex")
identifier = "local.fallenangel.DesktopTools.Menu"


def run(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout


def registration():
    return run("pluginkit", "-m", "-A", "-D", "-v", "-i", identifier)


def swap(left, right):
    # RENAME_SWAP keeps the app path valid for the whole upgrade.
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renamex_np(os.fsencode(left), os.fsencode(right), 2) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error))


def register(enabled):
    run("pluginkit", "-a", installed / plugin)
    # Launch Services may still be processing the bundle swap.
    for attempt in range(4):
        try:
            run("open", "-g", installed)
            break
        except subprocess.CalledProcessError as error:
            if attempt == 3:
                raise RuntimeError(error.stderr.strip()) from error
            time.sleep(0.5)
    with (installed / "Contents/Info.plist").open("rb") as stream:
        version = plistlib.load(stream)["CFBundleShortVersionString"]
    for _ in range(30):
        state = registration()
        if f"{identifier}({version})" in state and state.count(str(installed / plugin)) == 1:
            if enabled and not state.startswith("+"):
                run("pluginkit", "-e", "use", "-i", identifier)
            elif not enabled and state.startswith("+"):
                run("pluginkit", "-e", "ignore", "-i", identifier)
            else:
                return
        time.sleep(0.2)
    raise RuntimeError("无法确认访达扩展状态")


def install():
    run("codesign", "--verify", "--deep", "--strict", built)
    with (built / "Contents/Info.plist").open("rb") as stream:
        version = plistlib.load(stream)["CFBundleShortVersionString"]
    output = base.parent / "outputs"
    output.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as staging:
        archive = Path(staging) / "package.zip"
        run("ditto", "-c", "-k", "--keepParent", built, archive)
        run("swift", base / "SignUpdate.swift", archive)
        run("unzip", "-tq", archive)
        upgrade = installed.exists()
        enabled = registration().startswith("+")
        if upgrade:
            with (installed / "Contents/Info.plist").open("rb") as stream:
                if plistlib.load(stream)["CFBundleIdentifier"] != "local.fallenangel.DesktopTools":
                    raise RuntimeError("安装位置已有其他应用")
            if subprocess.run(["pgrep", "-x", "DesktopTools"], capture_output=True).returncode == 0:
                run("osascript", "-e", 'tell application id "local.fallenangel.DesktopTools" to quit')
                for _ in range(20):
                    if subprocess.run(["pgrep", "-x", "DesktopTools"], capture_output=True).returncode != 0:
                        break
                    time.sleep(0.15)
                else:
                    raise RuntimeError("请等文件传输完成后再更新")
        try:
            if enabled:
                run("pluginkit", "-e", "ignore", "-i", identifier)
            if upgrade:
                swap(built, installed)
            else:
                built.rename(installed)
            try:
                register(enabled)
                run("codesign", "--verify", "--deep", "--strict", installed)
                archive.replace(output / f"右键拓展-{version}-Apple芯片.zip")
            except Exception:
                if upgrade:
                    subprocess.run(["osascript", "-e", 'tell application id "local.fallenangel.DesktopTools" to quit'])
                    swap(built, installed)
                    register(enabled)
                else:
                    installed.rename(built)
                raise
        finally:
            if enabled:
                run("pluginkit", "-e", "use", "-i", identifier)
        if upgrade:
            built.rename(Path(staging) / "previous.bundle")
        print(registration())


if __name__ == "__main__":
    install()
