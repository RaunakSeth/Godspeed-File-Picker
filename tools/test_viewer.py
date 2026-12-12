"""Run the viewer bridge with O3D's pinned model-viewer and an animated GLB."""
import argparse
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import shutil
import statistics
import tempfile
import threading
import time

from playwright.sync_api import sync_playwright

from model_fixtures import animated_glb

ROOT = Path(__file__).resolve().parents[1]


class QuietHandler(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


def run(bundle, chrome):
    with tempfile.TemporaryDirectory() as temp, sync_playwright() as playwright:
        files = Path(temp)
        for name, animated in [("animated", True), ("static", False)]:
            animated_glb(files / f"{name}.glb", animated)
            (files / f"{name}.html").write_text(f"""
<!doctype html>
<style>model-viewer {{ width: 640px; height: 480px }}</style>
<script type="module" src="model-viewer.min.js"></script>
<model-viewer src="{name}.glb" camera-controls animation-crossfade-duration="0"></model-viewer>
<script>
window.events = [];
window.GodspeedViewer = {{postMessage: body => events.push(JSON.parse(body))}};
</script>
<script src="viewer.js"></script>
""")
        shutil.copyfile(bundle, files / "model-viewer.min.js")
        shutil.copyfile(ROOT / "assets/viewer.js", files / "viewer.js")
        server = ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietHandler, directory=temp))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        browser = playwright.chromium.launch(
            executable_path=chrome, args=["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"],
        )
        try:
            page = browser.new_page()
            errors = []
            page.on("pageerror", lambda error: errors.append(str(error)))
            url = f"http://127.0.0.1:{server.server_port}"
            timings = []
            for _ in range(5):
                start = time.perf_counter()
                page.goto(f"{url}/animated.html")
                page.wait_for_function("events.some(event => event.type === 'loaded')")
                timings.append((time.perf_counter() - start) * 1000)
            meta = page.evaluate("events.find(event => event.type === 'loaded')")
            assert meta["clips"] == ["Slide", "Lift"], meta
            assert meta["meshes"] == 1 and meta["triangles"] == 1 and meta["wireframe"], meta
            assert meta["materials"] >= 1 and meta["dimensions"] == [1, 1, 0], meta
            assert page.evaluate("document.querySelector('model-viewer').duration") == 1
            page.evaluate("godspeedViewer.select('Lift')")
            page.wait_for_function("events.at(-1).duration === 2")
            page.evaluate("godspeedViewer.seek(0.7)")
            page.wait_for_function("Math.abs(events.at(-1).time - 0.7) < 0.01")
            page.evaluate("godspeedViewer.toggle()")
            page.wait_for_function("events.at(-1).playing && events.at(-1).time > 0.75")
            page.evaluate("godspeedViewer.toggle()")
            page.wait_for_function("events.at(-1).playing === false")
            page.evaluate("godspeedViewer.wireframe(true)")
            wireframe = """() => {
                const v = document.querySelector('model-viewer');
                const scene = v[Object.getOwnPropertySymbols(v).find(k => k.description === 'scene')];
                return scene.model.getObjectByProperty('isMesh', true).material.wireframe;
            }"""
            assert page.evaluate(wireframe) is True
            page.evaluate("godspeedViewer.wireframe(false)")
            assert page.evaluate(wireframe) is False
            page.evaluate("godspeedViewer.lighting(1.4, 0.3, true)")
            assert page.evaluate("document.querySelector('model-viewer').environmentImage") == "legacy"
            page.evaluate("godspeedViewer.reset()")
            page.goto(f"{url}/static.html")
            page.wait_for_function("events.some(event => event.type === 'loaded' && !event.clips.length)")
            assert not errors, errors
            print(f"Animated viewer load median {statistics.median(timings):.0f} ms (5 headless Chromium runs)")
        finally:
            browser.close()
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("bundle", type=Path, help="O3D's assets/model-viewer.min.js")
    cli.add_argument("--chrome", help="Path to a system Chromium executable")
    args = cli.parse_args()
    run(args.bundle, args.chrome)
