import math, os, re, subprocess, time, xml.etree.ElementTree as ET
from pathlib import Path

OUT = Path("evidence")
OUT.mkdir(exist_ok=True)
PACKAGE = "com.example.manas3dmodelapp"

def adb(*args, check=True):
    return subprocess.run(["adb", *args], check=check, capture_output=True)

def shell(*args, check=True):
    return adb("shell", *args, check=check).stdout.decode(errors="replace")

def tap(x, y, wait=1.5):
    shell("input", "tap", str(x), str(y))
    time.sleep(wait)

def dump():
    shell("uiautomator", "dump", "/sdcard/window.xml", check=False)
    return shell("cat", "/sdcard/window.xml", check=False)

def screen(name):
    (OUT / f"{name}.png").write_bytes(adb("exec-out", "screencap", "-p").stdout)
    (OUT / f"{name}.xml").write_text(dump())

def find_and_tap(labels, timeout=12):
    until = time.monotonic()+timeout
    while time.monotonic()<until:
        xml = dump()
        try:
            tree=ET.fromstring(xml)
        except ET.ParseError:
            time.sleep(1); continue
        for node in tree.iter("node"):
            label = (node.get("text","")+" "+node.get("content-desc","")).strip()
            if any(x.lower() in label.lower() for x in labels):
                coords = list(map(int,re.findall(r"\d+",node.get("bounds",""))))
                if len(coords)==4 and coords[2]>coords[0] and coords[3]>coords[1]:
                    print("Tap:",label,coords,flush=True)
                    tap((coords[0]+coords[2])//2,(coords[1]+coords[3])//2)
                    return True
        time.sleep(1)
    return False

# An original model generated for this demo (a smooth rocket body, fins and nozzle).
verts=[]; faces=[]
def ring(y,r,n=48):
    start=len(verts)
    for i in range(n):
        a=2*math.pi*i/n
        verts.append((r*math.cos(a),y,r*math.sin(a)))
    return list(range(start+1,start+n+1))
def join(a,b):
    for i in range(len(a)):
        j=(i+1)%len(a)
        faces.append((a[i],a[j],b[j],b[i]))
rings=[ring(y,r) for y,r in [(-1.65,.28),(-1.40,.58),(-1.25,.48),(-1.10,.51),(0.9,.51),(1.1,.48),(1.35,.38),(1.60,.24),(1.95,.02)]]
for a,b in zip(rings,rings[1:]):join(a,b)
faces.append(tuple(reversed(rings[0]))); faces.append(tuple(rings[-1]))
for i in range(4):
    a=math.pi/2*i
    rad=(math.cos(a),math.sin(a)); tan=(-rad[1],rad[0])
    start=len(verts)+1
    for offset in [-.045,.045]:
        for r,y in [(.48,-.25),(1.10,-1.00),(1.22,-1.5),(.48,-1.28)]:
            verts.append((r*rad[0]+offset*tan[0],y,r*rad[1]+offset*tan[1]))
    for f in [(0,1,2,3),(7,6,5,4),(0,4,5,1),(1,5,6,2),(2,6,7,3),(3,7,4,0)]:
        faces.append(tuple(start+j for j in f))
model=Path("Godspeed-Rocket.obj")
model.write_text("# Original demonstration mesh\no Rocket\n"+"".join("v %.6f %.6f %.6f\n"%v for v in verts)+"".join("f "+" ".join(map(str,f))+"\n" for f in faces))
print(shell("getprop","ro.product.cpu.abilist"))
print(shell("getprop","ro.dalvik.vm.native.bridge"))
shell("wm","size","720x1280")
shell("wm","density","320")
shell("settings","put","system","screen_off_timeout","600000")
shell("input","keyevent","82",check=False)
shell("mkdir","-p","/sdcard/Download")
adb("push",str(model),"/sdcard/Download/Godspeed-Rocket.obj")
shell("am","broadcast","-a","android.intent.action.MEDIA_SCANNER_SCAN_FILE","-d","file:///sdcard/Download/Godspeed-Rocket.obj",check=False)
# The --abi option is necessary because the original package also has an unrelated x86 library.
print(adb("install","--abi","arm64-v8a","-g","-r","original.apk").stdout.decode())
shell("am","start","-n",PACKAGE+"/.MainActivity")
# Translated ARM Flutter debug startup takes longer than a native phone.
button=None
for attempt in range(60):
    time.sleep(2)
    xml=dump()
    if "Your Assets" not in xml:
        continue
    try:
        nodes=ET.fromstring(xml).iter("node")
        for n in nodes:
            if n.get("class")=="android.widget.Button":
                v=list(map(int,re.findall(r"\d+",n.get("bounds",""))))
                if len(v)==4 and v[2]>v[0] and v[3]>v[1]:
                    button=((v[0]+v[2])//2,(v[1]+v[3])//2)
                    break
    except ET.ParseError:
        pass
    if button:break
if not button:
    screen("00-startup-timeout")
    raise RuntimeError("Flutter home screen did not become ready")
screen("01-home")
if PACKAGE not in shell("dumpsys","activity","activities"):
    raise RuntimeError("App did not launch")
rec=subprocess.Popen(["adb","shell","screenrecord","--bit-rate","6000000","--time-limit","150","/sdcard/godspeed-demo.mp4"])
try:
    time.sleep(2)
    tap(*button)
    time.sleep(5)
    screen("02-picker")
    if not find_and_tap(["Godspeed-Rocket.obj"],5):
        find_and_tap(["Show roots","Open navigation drawer","Navigate up"],4)
        if not find_and_tap(["Downloads","Download"],6):
            screen("03-picker-navigation")
        if not find_and_tap(["Godspeed-Rocket.obj"],10):
            screen("04-picker-failed")
            raise RuntimeError("Could not select the demo OBJ through the actual file picker")
    # Give the translated native converter time to complete.
    for attempt in range(30):
        time.sleep(2)
        if "Godspeed-Rocket" in dump() or "Godspeed-Rocket.glb" in shell("run-as",PACKAGE,"ls","app_flutter",check=False):
            break
    time.sleep(4)
    screen("05-imported")
    xml=dump()
    print("Post import:",xml[:6000])
    # The picked item is rendered inside the first card.
    if "Conversion failed" in xml:
        raise RuntimeError("Original app reported conversion failure")
    if not ("Godspeed-Rocket" in xml or shell("run-as",PACKAGE,"ls","app_flutter",check=False).find("Godspeed-Rocket.glb")>=0):
        raise RuntimeError("No imported GLB detected")
    print("Imported GLB confirmed:",shell("run-as",PACKAGE,"ls","app_flutter",check=False))
    # The file list card shows the model; tap its non-WebView label area to open fullscreen.
    if not find_and_tap(["Godspeed-Rocket.glb","Godspeed-Rocket"],4):
        tap(510,260)
    time.sleep(11)
    screen("06-fullscreen")
    shell("input","swipe","230","520","500","640","800",check=False)
    time.sleep(7)
    screen("07-rotated")
finally:
    shell("pkill","-INT","screenrecord",check=False)
    try:rec.wait(timeout=20)
    except subprocess.TimeoutExpired:rec.terminate()
    adb("pull","/sdcard/godspeed-demo.mp4",str(OUT/"godspeed-original-demo.mp4"),check=False)
    (OUT/"logcat.txt").write_bytes(adb("logcat","-d",check=False).stdout)
