#!/usr/bin/env python3
"""Phone-width screenshots of public food pages for Meta Ad A.

usage: shoot.py OUT_DIR SLUG:WxH:SCROLL_Y[:NAME] ...
Drives chromedriver directly (W3C WebDriver + CDP), headless.
"""
import base64, json, subprocess, sys, time, urllib.request

BASE = "https://www.m3hungry.com/en/foods/"
PORT = 9517
DPR = 2.5


def call(method, path, body=None):
    req = urllib.request.Request(
        f"http://127.0.0.1:{PORT}{path}",
        data=json.dumps(body).encode() if body is not None else None,
        method=method,
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=120) as r:
        return json.loads(r.read())["value"]


def main():
    out, jobs = sys.argv[1], sys.argv[2:]
    drv = subprocess.Popen(["chromedriver", f"--port={PORT}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(1.5)
    sid = None
    try:
        sid = call("POST", "/session", {"capabilities": {"alwaysMatch": {"goog:chromeOptions": {
            "args": ["--headless=new", "--no-sandbox", "--hide-scrollbars", "--lang=en-GB", "--window-size=432,900"]}}}})["sessionId"]
        s = f"/session/{sid}"
        js = lambda script, args=[]: call("POST", s + "/execute/sync", {"script": script, "args": args})
        cdp = lambda cmd, params: call("POST", s + "/goog/cdp/execute", {"cmd": cmd, "params": params})
        metrics = lambda w, h: cdp("Emulation.setDeviceMetricsOverride", {"width": w, "height": h, "deviceScaleFactor": DPR, "mobile": True})

        metrics(432, 768)
        call("POST", s + "/url", {"url": BASE})
        time.sleep(2)
        # Decline cookies once; the consent cookie then holds for the session.
        js("const b=document.querySelector('form[action=\"/cookie-consent/decline\"] button'); if(b) b.click();")
        time.sleep(2.5)

        for job in jobs:
            parts = job.split(":")
            slug, size, y = parts[0], parts[1], int(parts[2])
            name = parts[3] if len(parts) > 3 else f"{slug.lower()}_{size}"
            w, h = (int(v) for v in size.split("x"))
            metrics(w, h)
            call("POST", s + "/url", {"url": BASE + slug})
            time.sleep(3.5)
            info = js(
                "document.querySelectorAll('a.fixed.bottom-20').forEach(e=>e.style.display='none');"
                "if(arguments[1]) document.querySelectorAll('body *').forEach(e=>{const c=getComputedStyle(e); if(c.position==='fixed' && e.getBoundingClientRect().bottom>=innerHeight-2) e.style.display='none';});"
                "document.body.scrollTo(0,arguments[0]); window.scrollTo(0,arguments[0]);"
                "return {cookie: !!document.querySelector('form[action=\"/cookie-consent/decline\"]'),"
                " sh: document.body.scrollHeight,"
                " heads: [...document.querySelectorAll('h1,h2')].map(e=>[e.innerText.trim().slice(0,40),"
                " Math.round(e.getBoundingClientRect().top + document.body.scrollTop)])};",
                [y, h in (540, 560)],
            )
            time.sleep(1.2)
            png = base64.b64decode(call("GET", s + "/screenshot"))
            path = f"{out}/{name}.png"
            open(path, "wb").write(png)
            print(path, json.dumps(info))
    finally:
        if sid:
            try:
                call("DELETE", f"/session/{sid}")
            except Exception:
                pass
        drv.terminate()


main()
