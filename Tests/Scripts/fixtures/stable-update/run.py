from pathlib import Path
import base64, functools, hashlib, http.server, os, plistlib, re, shutil, signal, subprocess, threading, time, uuid
from xml.sax.saxutils import escape

root = Path(os.environ["FLECK_FIXTURE_ROOT"]).resolve(strict=True)
driver = Path(__file__).resolve().parent
repo = driver.parents[3]
assert root.name.startswith("surface-transport.")
assert root.parent == Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
assert os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("CI") == "true"
assert os.environ.get("GITHUB_REPOSITORY", "").lower() == "elevatesoft/fleck"
assert os.environ.get("RUNNER_OS") == "macOS" and os.environ.get("RUNNER_ARCH") == "ARM64"
assert root.stat().st_uid == os.getuid() and root.stat().st_mode & 0o777 == 0o700
assert os.getuid() != 0
os.umask(0o077)

def check():
    fs = os.statvfs("/System/Volumes/Data")
    free = fs.f_bavail * fs.f_frsize
    pressure = subprocess.check_output(["/usr/sbin/sysctl", "-n", "kern.memorystatus_vm_pressure_level"], text=True).strip()
    with (root / "resources.log").open("a") as log:
        print(time.time(), free, pressure, file=log)
    assert free >= 5_600_000_000 and pressure == "1", (free, pressure)
def run(*args):
    return subprocess.check_output(args, stderr=subprocess.STDOUT, text=True, timeout=25)

assert run("/usr/bin/git", "-C", repo, "rev-parse", "HEAD").strip() == os.environ["GITHUB_SHA"]
assert not re.search(r"^http\..+\.extraheader$", run("/usr/bin/git", "-C", repo, "config", "--local",
                                                    "--name-only", "--list"), re.MULTILINE | re.IGNORECASE)
assert run("/usr/sbin/sysctl", "-n", "hw.model").strip().startswith("VirtualMac"), "expected a macOS VM"
assert run("/usr/bin/uname", "-m").strip() == "arm64"
product_store = Path.home() / "Library/Application Support/Fleck"
assert not product_store.exists() and not product_store.is_symlink(), "existing Fleck data on runner"
if subprocess.run(["/bin/launchctl", "print", f"gui/{os.getuid()}"],
                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10).returncode:
    raise RuntimeError("The hosted runner has no GUI launchd session; install and relaunch are unverified")
check()
[framework] = list((repo / ".build/artifacts").glob(
    "**/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
))
framework = framework.resolve(strict=True)
info = plistlib.loads((framework / "Resources/Info.plist").read_bytes())
assert info["CFBundleShortVersionString"] == "2.10.0"
subprocess.run(["xcrun", "clang", "-c", driver/"policy-probe.c", "-o", root/"policy-probe.o"],
               check=True, timeout=30)
sources = repo / "Sources/FleckApp"
subprocess.run([
    "xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macosx14.0",
    "-D", "FLECK_APPLE_DICTATION_ONLY", "-F", framework.parent, "-framework", "Sparkle",
    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
    driver/"Fixture.swift", root/"policy-probe.o",
    *(sources/path for path in (
        "BuildIdentity.swift", "AppUpdateController.swift", "BundledReleaseNotes.swift",
        "SparkleManualUpdateChecker.swift",
    )), "-o", root/"Fixture",
], check=True, timeout=120)
subprocess.run(["xcrun", "swiftc", driver/"Signing.swift", "-o", root/"sign"], check=True, timeout=30)

def codesign(app):
    run("/usr/bin/codesign", "--force", "--deep", "--sign", "-", app)
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
requests = []
class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        requests.append(self.path)
        super().do_GET()
    def log_message(self, *_):
        pass
web = root / "http"
web.mkdir()
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Handler, directory=str(web)))
url = "http://127.0.0.1:" + str(server.server_port)
active_apps = []
def fixture_pids(app):
    info = run("/bin/ps", "-axo", "pid=,comm=")
    executable = str(app / "Contents/MacOS/Fixture")
    return [int(match.group(1)) for line in info.splitlines() if (match := re.fullmatch(r"\s*(\d+)\s+" + re.escape(executable), line))]
def halt(app):
    for pid in fixture_pids(app):
        try:
            os.kill(pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
    until = time.monotonic() + 5
    while fixture_pids(app):
        assert time.monotonic() < until, "synthetic fixture did not terminate"
        time.sleep(.1)
secret = root / "transient-signing-input"
def wait_for(path, text):
    end = time.monotonic() + 60
    while text not in path.read_text():
        events = path.read_text()
        assert time.monotonic() < end and "result " not in events, (text, events)
        check()
        time.sleep(.25)
def open_fixture(app, home, temp):
    return run("/usr/bin/open", "-g", "-n", "-a", app,
               "--env", f"HOME={home}", "--env", f"CFFIXED_USER_HOME={home}", "--env", f"TMPDIR={temp}")
def write_plist(app, info):
    (app/"Contents/Info.plist").write_bytes(plistlib.dumps(info))
cases = {}
server_thread = None
try:
    check()
    key = run(root/"sign", "create", secret).strip()
    for scenario in ("decline", "accept", "bad-zip"):
        check()
        fixture = root / scenario
        temp = fixture / "temp"
        home = temp / "settings-home-fixture"
        home.mkdir(parents=True)
        log = fixture / "events.log"
        log.touch(exist_ok=False)
        target_root = (web/scenario/"releases/download/v1.0.1")
        target_root.mkdir(parents=True)
        desc = f"Fleck Surface Fixture {scenario}"
        host = fixture / "host" / (desc+".app")
        executable = host/"Contents/MacOS/Fixture"
        executable.parent.mkdir(parents=True)
        shutil.copy2(root/"Fixture", executable)
        frameworks = host/"Contents/Frameworks"
        frameworks.mkdir()
        subprocess.run(["/usr/bin/ditto", framework, frameworks/"Sparkle.framework"], check=True, timeout=25)
        bundle = f"com.example.fleck-surface-fixture.{uuid.uuid4().hex}.{scenario}"
        feed = f"{url}/{scenario}/appcast.xml"
        current = dict(
            CFBundleIdentifier=bundle, CFBundleExecutable="Fixture", CFBundleName=desc, CFBundleDisplayName=desc,
            CFBundlePackageType="APPL", CFBundleShortVersionString="1.0.0", CFBundleVersion="1.0.0",
            NSPrincipalClass="NSApplication", LSMinimumSystemVersion="14.0",
            LSUIElement=True, NSAppTransportSecurity={"NSAllowsLocalNetworking": True},
            FixtureRoot=str(fixture),
            FleckVersion="1.0.0", FleckBuildNumber="1", FleckBuildID=str(uuid.uuid4()),
            FleckBuildDate="2026-11-30T16:30:00Z", FleckSourceCommit="a"*40, FleckSourceTree="b"*40,
            FleckBuildFlavor="public-stable", FleckBuildConfiguration="Release",
            FleckCandidateStatus="Public stable release", FleckDevelopmentAccess=False,
            FleckAppleDictationOnly=True, SUFeedURL=feed, SUPublicEDKey=key, SURequireSignedFeed=True,
            SUVerifyUpdateBeforeExtraction=True, SUSignedFeedFailureExpirationInterval=0,
            SUEnableAutomaticChecks=False, SUAutomaticallyUpdate=False, SUAllowsAutomaticUpdates=False,
            SUEnableSystemProfiling=False, SUEnableJavaScript=False, SUShowReleaseNotes=False,
            SUNormalizeInstalledApplicationName=False,
        )
        write_plist(host, current)
        codesign(host)
        payload = fixture / "payload" / host.name
        payload.parent.mkdir()
        subprocess.run(["/usr/bin/ditto", host, payload], check=True, timeout=25)
        update_id = str(uuid.uuid4())
        write_plist(payload, current | dict(CFBundleShortVersionString="1.0.1", CFBundleVersion="1.0.1",
                                         FleckVersion="1.0.1", FleckBuildNumber="2", FleckBuildID=update_id))
        codesign(payload)
        archive = target_root/"Fleck.1.0.1.Build.2-arm64.zip"
        run("/usr/bin/ditto", "-c", "-k", "--norsrc", "--keepParent", payload, archive)
        sig = run(root/"sign", "sign", secret, archive).strip()
        if scenario == "bad-zip":
            sig = base64.b64encode(bytes(64)).decode()
        text = (
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" '
            'xmlns:fleck="https://github.com/elevatesoft/Fleck"><channel><title>Synthetic fixture</title><item>'
            '<title>Fixture 1.0.1</title><sparkle:version>1.0.1</sparkle:version>'
            '<sparkle:shortVersionString>1.0.1</sparkle:shortVersionString>'
            '<sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>'
            '<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements><sparkle:channel>stable</sparkle:channel>'
            '<fleck:productVersion>1.0.1</fleck:productVersion>'
            f'<fleck:bundleIdentifier>{bundle}</fleck:bundleIdentifier>'
            f'<fleck:buildID>{update_id}</fleck:buildID><fleck:buildFlavor>public-stable</fleck:buildFlavor>'
            f'<fleck:summaryTitle>{escape("Synthetic & offline")}</fleck:summaryTitle>'
            '<fleck:summary1>Check the new adapter on loopback.</fleck:summary1>'
            f'<enclosure url="{url}/{scenario}/releases/download/v1.0.1/{archive.name}" '
            f'length="{archive.stat().st_size}" type="application/octet-stream" sparkle:edSignature="{sig}"/>'
            '</item></channel></rss>\n'
        )
        xml = web/scenario/"appcast.xml"
        xml.write_text(text)
        xml_sig = run(root/"sign", "sign", secret, xml).strip()
        with xml.open("a") as handle:
            handle.write(f"<!-- sparkle-signatures:\nedSignature: {xml_sig}\nlength: {len(text.encode())}\n-->")
        expected = hashlib.sha256((payload/"Contents/Info.plist").read_bytes()).digest()
        cases[scenario] = fixture, host, home, temp, log, expected
    secret.unlink()
    server_thread = threading.Thread(target=server.serve_forever, daemon=True)
    server_thread.start()
    for scenario, (fixture, host, home, temp, log, expected) in cases.items():
        check()
        active_apps.append(host)
        begin = len(requests)
        open_fixture(host, home, temp)
        wait_for(log, "idle")
        assert "kernel guard confirmed" in log.read_text()
        time.sleep(.5)
        assert begin == len(requests), "network at startup"
        (fixture/"check").touch()
        wait_for(log, "offered 1.0.1 summary=Synthetic & offline")
        assert any(path.endswith("/appcast.xml") for path in requests[begin:])
        assert not any(path.endswith(".zip") for path in requests[begin:]), "archive before consent"
        if scenario != "decline":
            (fixture/"accept").touch()
        (fixture/"decide").touch()
        if scenario == "decline":
            wait_for(log, "result cancelled")
            assert not any(path.endswith(".zip") for path in requests[begin:])
        elif scenario == "bad-zip":
            wait_for(log, "result verificationFailure")
            assert any(path.endswith(".zip") for path in requests[begin:])
        else:
            wait_for(log, "ready")
            assert any(path.endswith(".zip") for path in requests[begin:])
            assert "downloading" in log.read_text() and "verifying" in log.read_text()
            assert plistlib.loads((host/"Contents/Info.plist").read_bytes())["FleckVersion"] == "1.0.0"
            (fixture/"relaunch").touch()
            wait_for(log, "upgraded process kernel guard confirmed")
            wait_for(log, "relaunched upgraded synthetic app with a visible window")
            assert hashlib.sha256((host/"Contents/Info.plist").read_bytes()).digest() == expected
            run("/usr/bin/codesign", "--verify", "--deep", "--strict", host)
        current_version = plistlib.loads((host/"Contents/Info.plist").read_bytes())["FleckVersion"]
        assert current_version == ("1.0.1" if scenario == "accept" else "1.0.0")
        halt(host)
        print(scenario, log.read_text().splitlines(), requests[begin:], flush=True)
    check()
finally:
    secret.unlink(missing_ok=True)
    for host in active_apps:
        halt(host)
    if server_thread is not None:
        server.shutdown()
    server.server_close()
