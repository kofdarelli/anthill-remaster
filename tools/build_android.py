"""Makes the Android app ../build/android/Anthill.apk (beside the project folder; arm64-v8a, for the Galaxy Z Fold 6),
signed with this PC's debug key.
    python tools/build_android.py
The game's data, the original's pictures and the HD pictures go inside the app (game/addons/outside_files, the same
folders tools/build_release.py puts beside Anthill.exe). It does not install the app or talk to any phone.
Needs what is already on this PC: the Godot 4.7.2 editor and Android templates (9 Heroes' build/tools), the Android SDK
(build-tools), a JDK 17 (~/.jdks) and the debug key (~/.android/debug.keystore, androiddebugkey / android).
The editor is copied to build/tools/godot here with its own settings beside it (the file ._sc_), so the SDK and JDK
paths are written there and no other Godot settings change; the export's ADB server gets its own port (5098)."""
import os, re, shutil, subprocess, sys, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC_GODOT = Path(os.environ.get("GODOT_DIR", r"C:\Users\PC\Downloads\9heroes\project\build\tools\godot"))
TOOLS = ROOT / "build/tools/godot"
GODOT = TOOLS / "Godot_v4.7.2-stable_win64_console.exe"
TEMPLATE = Path(r"C:\Users\PC\Downloads\9heroes\android\build\tools\templates\android_release.apk")
OUT = ROOT.parent / "build/android"  # beside the project folder (anthill/build/android)
APK = OUT / "Anthill.apk"
HOME = Path.home()
SDK = Path(os.environ.get("ANDROID_HOME") or Path(os.environ["LOCALAPPDATA"]) / "Android/Sdk")
KEY = HOME / ".android/debug.keystore"


def jdk():
    for p in sorted((HOME / ".jdks").glob("*17*")):
        if (p / "bin/java.exe").exists():
            return p
    sys.exit("no JDK 17 in ~/.jdks")


for f in (SRC_GODOT / "Godot_v4.7.2-stable_win64.exe", TEMPLATE, KEY):
    if not f.exists():
        sys.exit(f"missing: {f}")
TOOLS.mkdir(parents=True, exist_ok=True)
for n in ("Godot_v4.7.2-stable_win64.exe", "Godot_v4.7.2-stable_win64_console.exe"):
    if not (TOOLS / n).exists() or (TOOLS / n).stat().st_size != (SRC_GODOT / n).stat().st_size:
        shutil.copy2(SRC_GODOT / n, TOOLS / n)
(TOOLS / "._sc_").touch()
st = TOOLS / "editor_data/editor_settings-4.7.tres"
st.parent.mkdir(exist_ok=True)
t = st.read_text(encoding="utf8") if st.exists() else '[gd_resource type="EditorSettings" format=3]\n\n[resource]\n'
for k, v in {"export/android/java_sdk_path": jdk().as_posix(), "export/android/android_sdk_path": SDK.as_posix()}.items():
    t = re.sub(rf"^{re.escape(k)} = .*\n", "", t, flags=re.M)
    t = t.replace("[resource]\n", f'[resource]\n{k} = "{v}"\n', 1)
st.write_text(t, encoding="utf8")

env = dict(os.environ, ANDROID_ADB_SERVER_PORT="5098",
           GODOT_ANDROID_KEYSTORE_RELEASE_PATH=KEY.as_posix(), GODOT_ANDROID_KEYSTORE_RELEASE_USER="androiddebugkey",
           GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD="android")


subprocess.run(["bash", str(ROOT / "tools/native/build.sh"), "android"], check=True)  # the native library first


def godot(*a):
    r = subprocess.run([GODOT, "--headless", "--path", ROOT / "game", *map(str, a)], capture_output=True, text=True,
                       encoding="utf8", errors="replace", env=env)
    return r.stdout + r.stderr


godot("--import")  # the class cache and the plugin, as a fresh editor would have them
OUT.mkdir(parents=True, exist_ok=True)
APK.unlink(missing_ok=True)
log = godot("--export-release", "Android", APK)
(OUT / "export.log").write_text(log, encoding="utf8")
bad = [l for l in log.splitlines() if re.search("ERROR|not valid|failed", l) and "at exit" not in l
       and "still in use" not in l and "leaked" not in l]
if bad or not APK.exists():
    sys.exit("export failed:\n" + "\n".join(bad[:15] or log.splitlines()[-15:]))
print(next((l for l in log.splitlines() if l.startswith("outside files")), "outside files: ?"))
bt = sorted((SDK / "build-tools").iterdir(), key=lambda p: [int(x) for x in re.findall(r"\d+", p.name)])[-1]
r = subprocess.run([jdk() / "bin/java.exe", "-jar", bt / "lib/apksigner.jar", "verify", "-v", "--print-certs", APK],
                   capture_output=True, text=True)
print("\n".join(l for l in r.stdout.splitlines() if re.match(r"Verifies|Verified using v[123]|Signer #1 certificate DN", l)) or r.stderr)
r2 = subprocess.run([bt / "zipalign.exe", "-c", "-P", "16", "4", APK], capture_output=True, text=True)
print("aligned" if r2.returncode == 0 else "NOT ALIGNED")
badging = subprocess.run([bt / "aapt2.exe", "dump", "badging", APK], capture_output=True, text=True, encoding="utf8").stdout
print("\n".join(l for l in badging.splitlines() if re.match("package|minSdk|sdkVersion|targetSdk|native-code|application-label:", l)))
z = zipfile.ZipFile(APK)
n = [i.filename for i in z.infolist()]
print(sum(x.startswith("assets/data/") for x in n), "data files,", sum(x.startswith("assets/assets_original/") for x in n),
      "original files,", sum(x.startswith("assets/assets_hd/") for x in n), "HD pictures inside")
print(f"{APK}: {APK.stat().st_size / 1e6:.0f} MB")
sys.exit(r.returncode or r2.returncode)
