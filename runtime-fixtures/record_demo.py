import math, os, re, subprocess, time, json, struct, xml.etree.ElementTree as ET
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
    shell("uiautomator", "dump", "/data/local/tmp/window.xml", check=False)
    return shell("cat", "/data/local/tmp/window.xml", check=False)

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
            if any(x.lower() in label.lower() for x in labels) and not label.lower().startswith("preview the file"):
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
def start_record(name):
    return subprocess.Popen(["adb","shell","screenrecord","--bit-rate","6000000","--time-limit","150","/sdcard/"+name+".mp4"])

def end_record(rec,name):
    shell("pkill","-INT","screenrecord",check=False)
    try:rec.wait(timeout=20)
    except subprocess.TimeoutExpired:rec.terminate()
    adb("pull","/sdcard/"+name+".mp4",str(OUT/(name+".mp4")),check=False)

def wait_import(timeout):
    until=time.monotonic()+timeout
    while time.monotonic()<until:
        xml=dump()
        if "Godspeed-Rocket.glb" in shell("run-as",PACKAGE,"ls","app_flutter",check=False) and PACKAGE in shell("dumpsys","activity","activities",check=False):
            return True
        time.sleep(2)
    return False

def seed_glb():
    # Standalone GLB test fixture, used only if file picker cannot complete.
    # Use flat normals and two contrasting materials for the body and fins.
    blobs=[]; views=[]; access=[]; primitives=[]
    def add_accessor(data,fmt,typ,target,bounds=False):
        off=sum(len(b) for b in blobs)
        raw=struct.pack("<"+fmt*len(data),*data)
        blobs.append(raw+b"\x00"*((-len(raw))%4))
        views.append({"buffer":0,"byteOffset":off,"byteLength":len(raw),"target":target})
        a={"bufferView":len(views)-1,"componentType":5126,"count":len(data)//3,"type":typ}
        if bounds:
            a.update(min=[min(data[i::3]) for i in range(3)],max=[max(data[i::3]) for i in range(3)])
        access.append(a)
        return len(access)-1
    for group, material in [(faces[:len(faces)-24],0),(faces[-24:],1)]:
        pos=[]; norms=[]
        for face in group:
            for j in range(1,len(face)-1):
                a,b,c=[verts[i-1] for i in (face[0],face[j],face[j+1])]
                u=[b[i]-a[i] for i in range(3)];v=[c[i]-a[i] for i in range(3)]
                n=[u[1]*v[2]-u[2]*v[1],u[2]*v[0]-u[0]*v[2],u[0]*v[1]-u[1]*v[0]]
                length=math.sqrt(sum(x*x for x in n)) or 1
                for point in (a,b,c):
                    pos.extend(point);norms.extend([x/length for x in n])
        primitives.append({"attributes":{"POSITION":add_accessor(pos,"f","VEC3",34962,True),"NORMAL":add_accessor(norms,"f","VEC3",34962)},"material":material})
    binary=b"".join(blobs)
    gltf={"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":primitives}],"buffers":[{"byteLength":len(binary)}],"bufferViews":views,"accessors":access,"materials":[{"doubleSided":True,"pbrMetallicRoughness":{"baseColorFactor":[0.12,0.35,0.85,1],"metallicFactor":0.1,"roughnessFactor":0.4}},{"doubleSided":True,"pbrMetallicRoughness":{"baseColorFactor":[1,0.29,0.08,1],"metallicFactor":0.05,"roughnessFactor":0.5}}]}
    j=json.dumps(gltf,separators=(",",":")).encode();j+=b" "*((-len(j))%4)
    glb=struct.pack("<4sII",b"glTF",2,28+len(j)+len(binary))+struct.pack("<I4s",len(j),b"JSON")+j+struct.pack("<I4s",len(binary),b"BIN\x00")+binary
    shell("am","force-stop",PACKAGE)
    shell("run-as",PACKAGE,"mkdir","-p","app_flutter","shared_prefs")
    def write(path, data):
        subprocess.run(["adb","shell","-T","run-as "+PACKAGE+" sh -c 'cat > "+path+"'"], input=data, check=True)
        actual=shell("run-as",PACKAGE,"wc","-c",path).split()[0]
        assert int(actual)==len(data),(path,actual,len(data))
    write("app_flutter/Godspeed-Rocket.glb",glb)
    root=ET.Element("map");el=ET.SubElement(root,"string",{"name":"flutter.pickedModels"})
    el.text=json.dumps([{"name":"Godspeed-Rocket.glb","path":"/data/user/0/"+PACKAGE+"/app_flutter/Godspeed-Rocket.glb"}])
    write("shared_prefs/FlutterSharedPreferences.xml",ET.tostring(root,encoding="utf-8",xml_declaration=True))
    print("Seeded valid GLB:",shell("run-as",PACKAGE,"ls","-l","app_flutter"),flush=True)
    shell("am","start","-n",PACKAGE+"/.MainActivity")

rec=start_record("godspeed-import-attempt")
imported=False
try:
    time.sleep(2)
    tap(*button)
    time.sleep(4)
    screen("02-picker")
    # Navigate to Downloads, not Recent, and avoid creating extra files in shared storage.
    tap(70,112)
    time.sleep(2)
    find_and_tap(["Downloads"],7)
    time.sleep(2)
    screen("03-downloads")
    if find_and_tap(["Godspeed-Rocket.obj"],8):
        imported=wait_import(30)
    if not imported:
        print("Picker first attempt unsuccessful; tapping visible row again",flush=True)
        if find_and_tap(["Godspeed-Rocket.obj"],6):
            imported=wait_import(20)
    screen("04-import-result")
finally:
    end_record(rec,"godspeed-import-attempt")
if not imported:
    print("Actual import not verified. Seeding separate demo GLB fixture.",flush=True)
    seed_glb()
    if not wait_import(60):
        screen("05-seed-failed")
        raise RuntimeError("Seeded model was not displayed in original app")
    (OUT/"demo-mode.txt").write_text("Original APK, model fixture seeded directly; picker/Assimp conversion not verified.")
else:
    (OUT/"demo-mode.txt").write_text("Original APK, OBJ imported through UI and converted to GLB.")
screen("05-imported")
time.sleep(10)
rec=start_record("godspeed-original-demo")
try:
    time.sleep(5)
    if not find_and_tap(["Godspeed-Rocket.glb"],6):
        tap(510,260)
    time.sleep(12)
    screen("06-fullscreen")
    shell("input","swipe","230","520","500","640","800",check=False)
    time.sleep(7)
    screen("07-rotated")
    shell("input","keyevent","4")
    time.sleep(3)
    screen("08-return")
finally:
    end_record(rec,"godspeed-original-demo")
    (OUT/"logcat.txt").write_bytes(adb("logcat","-d",check=False).stdout)
